// sdma_concurrency.hip — SDMA 拷贝引擎与 shader 并发实验（2b，gfx1030）
//
// 问题：Mooncake hip_transport / MORI-FUSED 的机制前提是"通信引擎 ≠ 计算引擎"
// （拷贝走 SDMA，shader 继续 FMA）。gfx1030 有 4 个 SDMA 引擎 + 用户态队列
// （sdma_user_queue_probe P1-P3 已证），本实验量化**真并发度**：
//
//   t_kernel      shader 带宽内核独跑
//   t_sdma        M×32MB COPY_LINEAR 批量独跑（用户态队列 + 门铃）
//   t_serial      内核先、SDMA 后（串行总和）
//   t_parallel    内核与 SDMA 批量同时投放，测 max(两完成时刻)
//   overlap = 1 - t_parallel/(t_kernel+t_sdma)   ← 机制前提的量化
//
// 搬迁自 sdma5_copy_experiment 的已验证机制（逐字crib）：
//   队列创建/KFD 顺序（HIP 先、KFD 后）/COPY_LINEAR 28B 包/首包丢弃暖机/
//   wptr+__sync+doorbell 协议/rptr 轮询/NT-load 校验/独占 GPU 纪律
// 计时注意：rptr 推进=包已执行（含首包丢弃陷阱 → 暖机必须）；
//   kernel 侧用 hipEvent（compute stream），SDMA 侧用 steady_clock+poll。
#include <hsakmt/hsakmt.h>
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <chrono>
#include <vector>
#include <unistd.h>

#define HIP_CHECK(x, msg) do { hipError_t e_=(x); if(e_!=hipSuccess){ \
  printf("HIP ERROR %s @%d (%s)\n", hipGetErrorString(e_), __LINE__, msg); return 2;} } while(0)

static void putU32(unsigned char* p, uint32_t v) { for (int i=0;i<4;++i) p[i]=(v>>(8*i))&0xff; }
static int buildCopyPacket(unsigned char* pkt, uint64_t src, uint64_t dst, uint32_t bytes) {
  putU32(pkt + 0, 1 | (0 << 8));
  putU32(pkt + 4, bytes - 1);
  putU32(pkt + 8, 0);
  putU32(pkt + 12, (uint32_t)src);
  putU32(pkt + 16, (uint32_t)(src >> 32));
  putU32(pkt + 20, (uint32_t)dst);
  putU32(pkt + 24, (uint32_t)(dst >> 32));
  return 28;
}

// shader 带宽内核：N iter 的全数组 FMA（读写各一遍/iter）
constexpr size_t kWFloats = (64ull << 20) / 4;  // 256MB
constexpr int K_ITERS = 24;
__global__ void bwKernel(float* p, size_t n, int iters) {
  size_t stride = (size_t)gridDim.x * blockDim.x;
  float acc = 1.0f;
  for (int it = 0; it < iters; ++it)
    for (size_t i = blockIdx.x * (size_t)blockDim.x + threadIdx.x; i < n; i += stride) {
      acc = acc * 1.0000001f + p[i];
      p[i] = acc;
    }
}

constexpr int K_COPIES = 8;                 // 8 × 32MB = 256MB SDMA 批量
constexpr uint32_t COPY_BYTES = 32u << 20;

static bool pollRptr(volatile HSAuint64* rptr, uint64_t target, int timeoutMs) {
  for (int t = 0; t < timeoutMs * 2; ++t) {
    if (*rptr >= target) return true;
    usleep(500);
  }
  return false;
}

int main() {
  HIP_CHECK(hipSetDevice(0), "setDevice");
  const size_t copy_region = (size_t)K_COPIES * COPY_BYTES;

  float *kBuf, *sSrc, *sDst, *sSrc2, *sDst2, *warmS, *warmD;
  HIP_CHECK(hipMalloc(&kBuf, kWFloats * 4), "kbuf");
  HIP_CHECK(hipMalloc(&sSrc, copy_region), "ssrc");
  HIP_CHECK(hipMalloc(&sDst, copy_region), "sdst");
  HIP_CHECK(hipMalloc(&sSrc2, copy_region), "ssrc2");
  HIP_CHECK(hipMalloc(&sDst2, copy_region), "sdst2");
  HIP_CHECK(hipMalloc(&warmS, 64), "warmS");
  HIP_CHECK(hipMalloc(&warmD, 64), "warmD");
  HIP_CHECK(hipMemset(kBuf, 0, kWFloats * 4), "kbuf0");

  // ---- HIP 先初始化，KFD 后开（顺序纪律）----
  if (hsaKmtOpenKFD() != HSAKMT_STATUS_SUCCESS) { printf("openKFD FAIL\n"); return 1; }
  HsaSystemProperties sys;
  hsaKmtAcquireSystemProperties(&sys);
  HsaNodeProperties np;
  HSAuint32 gpuNode = (HSAuint32)-1;
  for (HSAuint32 n = 0; n < sys.NumNodes; ++n)
    if (hsaKmtGetNodeProperties(n, &np) == HSAKMT_STATUS_SUCCESS && np.KFDGpuID != 0) gpuNode = n;
  const HSAuint32 kQueueSize = 256 * 1024;
  void* queueBuf = nullptr;
  HsaMemFlags mf = {};
  mf.ui32.NonPaged = 1; mf.ui32.HostAccess = 1; mf.ui32.PageSize = HSA_PAGE_SIZE_4KB;
  mf.ui32.NoNUMABind = 1; mf.ui32.ExecuteAccess = 1; mf.ui32.Uncached = 1;
  if (hsaKmtAllocMemory(gpuNode, kQueueSize, mf, &queueBuf) != HSAKMT_STATUS_SUCCESS) { printf("alloc FAIL\n"); return 1; }
  hsaKmtMapMemoryToGPU(queueBuf, kQueueSize, NULL);
  HsaQueueResource q = {};
  if (hsaKmtCreateQueueExt(gpuNode, HSA_QUEUE_SDMA_BY_ENG_ID, 100, HSA_QUEUE_PRIORITY_MAXIMUM,
                           0, queueBuf, kQueueSize, NULL, &q) != HSAKMT_STATUS_SUCCESS) {
    printf("createQueueExt FAIL\n"); return 1;
  }
  volatile HSAuint64* rptr = q.Queue_read_ptr_aql;
  volatile HSAuint64* wptr = q.Queue_write_ptr_aql;
  volatile HSAuint64* doorbell = q.Queue_DoorBell_aql;
  unsigned char* ring = (unsigned char*)queueBuf;

  int g_off = 28;  // ring 写偏移：全程序单调递进（rptr 目标不可回退）
  auto submitSdmaBatch = [&](float* src, float* dst) -> int {
    // M 个 COPY_LINEAR 连发 + 一次门铃（单批量，测批量带宽）
    int pos = g_off;
    for (int c = 0; c < K_COPIES; ++c) {
      unsigned char pkt[28];
      int len = buildCopyPacket(pkt, (uint64_t)((char*)src + c * COPY_BYTES),
                                (uint64_t)((char*)dst + c * COPY_BYTES), COPY_BYTES);
      memcpy(ring + pos, pkt, len);
      pos += len;
    }
    *wptr = (HSAuint64)pos;
    __sync_synchronize();
    *doorbell = (HSAuint64)pos;
    g_off = pos;
    return pos;
  };

  // ---- 暖机：首包丢弃陷阱（64B 真实 COPY）----
  {
    HIP_CHECK(hipMemset(warmS, 0x5a, 64), "warm fill");
    unsigned char pkt[28];
    int len = buildCopyPacket(pkt, (uint64_t)warmS, (uint64_t)warmD, 64);
    memcpy(ring, pkt, len);
    *wptr = 28; __sync_synchronize(); *doorbell = 28;
    if (!pollRptr(rptr, 28, 3000)) { printf("warmup rptr FAIL\n"); return 1; }
  }
  int off = 28;

  hipEvent_t ev0, ev1;
  HIP_CHECK(hipEventCreate(&ev0), "ev0");
  HIP_CHECK(hipEventCreate(&ev1), "ev1");
  auto wall = [] { return std::chrono::steady_clock::now(); };
  auto msOf = [](auto a, auto b) {
    return std::chrono::duration<double, std::milli>(b - a).count();
  };

  // ---- 基线 1：kernel 独跑 ----
  double t_kernel = 1e30;
  for (int r = 0; r < 3; ++r) {
    HIP_CHECK(hipDeviceSynchronize(), "sync");
    HIP_CHECK(hipEventRecord(ev0), "rec0");
    bwKernel<<<1024, 256>>>(kBuf, kWFloats, K_ITERS);
    HIP_CHECK(hipGetLastError(), "bwKernel launch");
    HIP_CHECK(hipEventRecord(ev1), "rec1");
    HIP_CHECK(hipEventSynchronize(ev1), "sync ev1");
    float fms; HIP_CHECK(hipEventElapsedTime(&fms, ev0, ev1), "elapsed");
    if (fms < t_kernel) t_kernel = fms;
  }
  std::printf("t_kernel  solo : %8.2f ms (%.0f GB/s eff)\n", t_kernel,
              (double)kWFloats * 4 * 2 * K_ITERS / (t_kernel * 1e-3) / 1e9);

  // ---- 基线 2：SDMA 批量独跑（rptr 轮询）----
  auto sdma_once = [&]() -> double {
    HIP_CHECK(hipDeviceSynchronize(), "pre sync");
    auto t0 = wall();
    int end = submitSdmaBatch(sSrc, sDst);
    if (!pollRptr(rptr, end, 10000)) { printf("sdma poll FAIL\n"); return -1; }
    return msOf(t0, wall());
  };
  double t_sdma = 1e30;
  for (int r = 0; r < 3; ++r) {
    double t = sdma_once();
    if (t < 0) return 1;
    if (t < t_sdma) t_sdma = t;
  }
  std::printf("t_sdma    solo : %8.2f ms (%.0f GB/s)\n", t_sdma,
              (double)copy_region / (t_sdma * 1e-3) / 1e9);

  // ---- 串行：kernel → SDMA ----
  double t_serial = 1e30;
  for (int r = 0; r < 3; ++r) {
    HIP_CHECK(hipDeviceSynchronize(), "sync");
    auto t0 = wall();
    bwKernel<<<1024, 256>>>(kBuf, kWFloats, K_ITERS);
    HIP_CHECK(hipGetLastError(), "bwKernel launch");
    HIP_CHECK(hipDeviceSynchronize(), "kernel sync");
    int end = submitSdmaBatch(sSrc, sDst);
    if (!pollRptr(rptr, end, 10000)) { printf("sdma poll FAIL\n"); return 1; }
    double t = msOf(t0, wall());
    if (t < t_serial) t_serial = t;
  }
  std::printf("t_serial       : %8.2f ms (= %.2f + %.2f)\n", t_serial, t_kernel, t_sdma);

  // ---- 并行：kernel（compute stream）与 SDMA 批量同发 ----
  double t_par = 1e30;
  for (int r = 0; r < 5; ++r) {
    HIP_CHECK(hipDeviceSynchronize(), "sync");
    auto t0 = wall();
    HIP_CHECK(hipEventRecord(ev0), "rec par");
    bwKernel<<<1024, 256>>>(kBuf, kWFloats, K_ITERS);
    HIP_CHECK(hipGetLastError(), "bwKernel launch");
    HIP_CHECK(hipEventRecord(ev1), "rec par1");
    int end = submitSdmaBatch(sSrc, sDst);   // 与 kernel 同时在飞
    double sd_done = -1;
    // 轮询两者：先完成者记时刻，取 max
    bool kdone = false, sdone = false;
    double tk = -1, ts = -1;
    for (;;) {
      if (!kdone && hipEventQuery(ev1) == hipSuccess) { tk = msOf(t0, wall()); kdone = true; }
      if (!sdone && *rptr >= (uint64_t)end) { ts = msOf(t0, wall()); sdone = true; }
      if (kdone && sdone) break;
      if (msOf(t0, wall()) > 20000) { printf("timeout\n"); return 1; }
      usleep(100);
    }
    double t = tk > ts ? tk : ts;
    if (t < t_par) t_par = t;
    (void)sd_done;
  }
  std::printf("t_parallel     : %8.2f ms\n", t_par);

  const double hidden = (t_serial - t_par) / t_sdma;  // 拷贝被 kernel 隐藏的比例
  const double speedup = t_serial / t_par;
  std::printf("\nsummary: copy-hidden fraction = (t_serial-t_par)/t_sdma = %.0f%%\n",
              hidden * 100.0);
  std::printf("         t_par %.2f vs max(t_k %.2f, t_c %.2f)=%.2f  serial/par speedup = %.2fx\n",
              t_par, t_kernel, t_sdma,
              t_kernel > t_sdma ? t_kernel : t_sdma, speedup);
  std::printf("verdict: %s\n",
              hidden > 0.8 ? "CONCURRENT — SDMA 拷贝几乎完全隐藏于 shader（机制前提成立）"
                           : (hidden > 0.3 ? "PARTIAL overlap"
                                           : "NO overlap — 串行化（机制前提不成立）"));

  hsaKmtDestroyQueue(q.QueueId);
  hsaKmtUnmapMemoryToGPU(queueBuf);
  hsaKmtFreeMemory(queueBuf, kQueueSize);
  hsaKmtCloseKFD();
  return 0;
}
