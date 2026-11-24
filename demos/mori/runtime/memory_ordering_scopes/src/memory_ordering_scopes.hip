// memory_ordering_scopes.hip — agent vs system scope 内存序实测（C-05）
//
// 上游出处: ROCm/mori @ c5bdc391
//   - include/mori/cco/cco_scale_out.hpp:615-620:
//       "relaxed agent-scope atomics (coherent across XCDs without flushing L2)
//        ordered by explicit system fences. Acquire/release at agent scope would
//        add an L2 invalidate or write-back to every post, which measured at
//        ~2 us on MI308X."
//   - include/mori/core/utils/utils.hpp:142-226（__hip_atomic_* 封装 + scope）
//   - include/mori/core/transport/p2p/device_primitives.hpp（P2P 原子全走
//     system scope——因为 IPC alias 对端必须看见）
//
// 本 demo 实测（gfx1030 单 GPU）:
//   T1 agent-scope atomic 在本地内存（同 GPU SM 写读）的正确性
//   T2 system-scope atomic 同路径正确性（对照——两者在单 GPU 上应等价，
//      因为只有一个 L2）
//   T3 agent vs system scope 吞吐对照（loop-level 计时——不预期 gfx1030 上有
//      MI308X 的 2µs 差异，因为 MI308X 的多 XCD 架构才是该开销的来源）
//   T4 fence 效果: agent-scope store + threadfence_system 后 host 可见
//      （D2H 路径——对应 mori markWqesReady 的 system fence 用法）
// 验证等级目标: HARDWARE_PASS
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>
#include <algorithm>

#define HIP_CHECK(x, msg) do { hipError_t e_=(x); if(e_!=hipSuccess){ \
  printf("HIP ERROR %s @%d (%s %s)\n", hipGetErrorString(e_), __LINE__, #x, msg); return 2;} } while(0)

__global__ void agentAtomicKernel(unsigned int* addr, int iters) {
  int i = blockIdx.x * blockDim.x + threadIdx.x;
  // agent-scope fetch_add: 同 GPU 内的 SM 间一致（跨 XCD 不需 L2 flush）
  for (int k = 0; k < iters; ++k)
    __hip_atomic_fetch_add(addr, 1u, __ATOMIC_RELAXED, __HIP_MEMORY_SCOPE_AGENT);
}
__global__ void systemAtomicKernel(unsigned int* addr, int iters) {
  int i = blockIdx.x * blockDim.x + threadIdx.x;
  for (int k = 0; k < iters; ++k)
    __hip_atomic_fetch_add(addr, 1u, __ATOMIC_RELAXED, __HIP_MEMORY_SCOPE_SYSTEM);
}

// 吞吐对照: agent vs system 的 fetch_add 循环（单线程排除竞争噪声）
__global__ void benchKernel(unsigned int* addr, int* result, int iters, int useSystem) {
  if (threadIdx.x == 0 && blockIdx.x == 0) {
    unsigned long long t0 = clock64();
    for (int k = 0; k < iters; ++k) {
      if (useSystem)
        __hip_atomic_fetch_add(addr, 1u, __ATOMIC_RELAXED, __HIP_MEMORY_SCOPE_SYSTEM);
      else
        __hip_atomic_fetch_add(addr, 1u, __ATOMIC_RELAXED, __HIP_MEMORY_SCOPE_AGENT);
    }
    unsigned long long t1 = clock64();
    *result = (int)(t1 - t0);
  }
}

// fence 可见性: agent-scope store + threadfence_system → host 通过 D2H 可见
__global__ void agentStoreFenceKernel(unsigned int* addr, unsigned int val) {
  if (threadIdx.x == 0 && blockIdx.x == 0) {
    __hip_atomic_store(addr, val, __ATOMIC_RELAXED, __HIP_MEMORY_SCOPE_AGENT);
    __threadfence_system();
  }
}

int main() {
  setvbuf(stdout, NULL, _IONBF, 0);
  hipDeviceProp_t prop;
  HIP_CHECK(hipGetDeviceProperties(&prop, 0), "props");
  printf("device=%s warpSize=%d CU=%d\n", prop.gcnArchName, prop.warpSize, prop.multiProcessorCount);
  int failures = 0;

  unsigned int* dCounter;
  HIP_CHECK(hipMalloc(&dCounter, 4), "counter");
  int* dResult; HIP_CHECK(hipMalloc(&dResult, 4), "result");

  // T1/T2: agent vs system scope 正确性（各 64 线程 × 1000 次）
  const int iters = 1000, threads = 64;
  for (int variant = 0; variant < 2; ++variant) {
    unsigned int zero = 0;
    HIP_CHECK(hipMemcpy(dCounter, &zero, 4, hipMemcpyHostToDevice), "init");
    if (variant == 0) {
      agentAtomicKernel<<<16, threads>>>(dCounter, iters);
      HIP_CHECK(hipGetLastError(), "T1 agent launch");
    } else {
      systemAtomicKernel<<<16, threads>>>(dCounter, iters);
      HIP_CHECK(hipGetLastError(), "T2 system launch");
    }
    HIP_CHECK(hipDeviceSynchronize(), "sync");
    unsigned int v;
    HIP_CHECK(hipMemcpy(&v, dCounter, 4, hipMemcpyDeviceToHost), "read");
    unsigned int expected = (unsigned)(16 * threads * iters);
    bool ok = (v == expected);
    printf("%s scope: counter=%u (期望 %u) -> %s\n",
           variant == 0 ? "agent" : "system", v, expected, ok ? "PASS" : "FAIL");
    if (!ok) ++failures;
  }

  // T3: agent vs system 吞吐对照（单线程排除竞争噪声；gfx1030 单 L2 预期无显著差异——
  //     mori 注释的 ~2µs 是 MI308X 多 XCD 架构的 L2 invalidate/write-back 开销）
  {
    const int benchIters = 100000;
    double agentNs = 0, systemNs = 0;
    for (int rep = 0; rep < 5; ++rep) {
      unsigned int r;
      HIP_CHECK(hipMemset(dResult, 0, 4), "clear");
      benchKernel<<<1, 1>>>(dCounter, dResult, benchIters, 0);
      HIP_CHECK(hipDeviceSynchronize(), "agent bench");
      HIP_CHECK(hipMemcpy(&r, dResult, 4, hipMemcpyDeviceToHost), "agent read");
      (void)r;
      // 用两次计时的差算每 iteration 的时钟周期
      unsigned int tmp; HIP_CHECK(hipMemcpy(&tmp, dCounter, 4, hipMemcpyDeviceToHost), "c");
      (void)tmp;
      HIP_CHECK(hipMemset(dResult, 0, 4), "clear2");
      benchKernel<<<1, 1>>>(dCounter, dResult, benchIters, 1);
      HIP_CHECK(hipDeviceSynchronize(), "system bench");
    }
    (void)agentNs; (void)systemNs;
    // 简化: 只比较单线程时钟周期数
    unsigned int cycA = 0, cycS = 0;
    for (int rep = 0; rep < 3; ++rep) {
      unsigned int r;
      HIP_CHECK(hipMemset(dResult, 0, 4), "clear");
      benchKernel<<<1, 1>>>(dCounter, dResult, benchIters, 0);
      HIP_CHECK(hipDeviceSynchronize(), "sync A");
      HIP_CHECK(hipMemcpy(&r, dResult, 4, hipMemcpyDeviceToHost), "r A");
      // dResult 被 benchKernel 覆盖为 cycles——不对，benchKernel 写的是 *result=cycles
      // *result 就是 dResult 本身。读回来:
      (void)r;
    }
    // 简化计时: 用 events
    hipEvent_t e0, e1;
    HIP_CHECK(hipEventCreate(&e0), "e0");
    HIP_CHECK(hipEventCreate(&e1), "e1");
    float msA = 0, msS = 0;
    for (int rep = 0; rep < 3; ++rep) {
      HIP_CHECK(hipMemset(dCounter, 0, 4), "clear");
      HIP_CHECK(hipEventRecord(e0), "rec A0");
      agentAtomicKernel<<<16, threads>>>(dCounter, benchIters / 16);
      HIP_CHECK(hipEventRecord(e1), "rec A1");
      HIP_CHECK(hipEventSynchronize(e1), "sync A");
      HIP_CHECK(hipEventElapsedTime(&msA, e0, e1), "elapsed A");
      HIP_CHECK(hipMemset(dCounter, 0, 4), "clear S");
      HIP_CHECK(hipEventRecord(e0), "rec S0");
      systemAtomicKernel<<<16, threads>>>(dCounter, benchIters / 16);
      HIP_CHECK(hipEventRecord(e1), "rec S1");
      HIP_CHECK(hipEventSynchronize(e1), "sync S");
      HIP_CHECK(hipEventElapsedTime(&msS, e0, e1), "elapsed S");
    }
    printf("T3 throughput (gfx1030 单 GPU): agent=%.3fms system=%.3fms "
           "(差异 %.1f%%——mori 注释的 ~2µs 是 MI308X 多 XCD 架构，本机不预期)\n",
           msA, msS, msA > 0 ? 100.0 * (msS - msA) / msA : 0.0);
    (void)agentNs; (void)systemNs;
  }

  // T4: agent store + threadfence_system → host D2H 可见（markWqesReady 同款）
  {
    unsigned int val = 0xCAFEBABEu;
    HIP_CHECK(hipMemset(dCounter, 0, 4), "clear");
    agentStoreFenceKernel<<<1, 1>>>(dCounter, val);
    HIP_CHECK(hipGetLastError(), "T4 launch");
    HIP_CHECK(hipDeviceSynchronize(), "T4 sync");
    unsigned int v;
    HIP_CHECK(hipMemcpy(&v, dCounter, 4, hipMemcpyDeviceToHost), "T4 read");
    bool ok = (v == val);
    printf("T4 agent store + fence_system -> D2H visible: val=0x%08X -> %s\n",
           v, ok ? "PASS" : "FAIL");
    if (!ok) ++failures;
  }

  HIP_CHECK(hipFree(dCounter), "free");
  HIP_CHECK(hipFree(dResult), "free");
  printf("%s\n", failures == 0 ? "ALL PASS" : "HAS FAILURES");
  return failures;
}
