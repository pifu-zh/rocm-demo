// shmem_heap_modes.cpp — mori SHMEM 对称堆三模式的分配策略复现（D-02）
//
// 上游出处: ROCm/mori @ c5bdc391, src/shmem/init.cpp
//   - ConfigureShmemMode() :678-701  env MORI_SHMEM_MODE = isolation/static_heap(默认)/vmm_heap
//   - 静态堆: hipExtMallocWithFlags(Uncached) 4GB（internal.hpp:62），staticHeapUsed
//     从 256 偏移起步防自引用（:261-266）
//   - VMM 堆: TryInitializeVMMHeap :278-337 要求 ROCm≥7.0 + IsVMMSupported()，
//     16GB 虚拟 / 64MB chunk（失败回退静态堆 :370-375）
//   - isolation 模式: 无对称堆——各 PE 各自分配，put/get 走指针换算
//
// 本 demo 实测三模式的分配形态与可见性语义（单 GPU 单进程内的三策略对照;
// 跨进程维度由 ipc_symmetric_heap / lsa_flat_va 覆盖）:
//   M1 静态堆（Uncached 大块 + 偏移分配器）: 分配 → 256B 对齐偏移切割 → 写读回
//   M2 VMM 模式: hipMemAddressReserve + 物理块挂载 + 分片映射（lsa_flat_va 已验证，
//      此处做形态对照）
//   M3 isolation: 每对象独立 hipMalloc（无堆切割——mori isolation 模式对应物）
// 验证等级目标: HARDWARE_PASS（单进程分配/可见性/偏移切割语义）
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <vector>

#define HIP_CHECK(x, msg) do { hipError_t e_=(x); if(e_!=hipSuccess){ \
  printf("HIP ERROR %s @%d (%s %s)\n", hipGetErrorString(e_), __LINE__, #x, msg); return 2;} } while(0)

// 偏移分配器（mori 静态堆切割的最小形态: 256B 对齐 + bump 分配）
struct OffsetAllocator {
  uint8_t* base = nullptr;
  size_t used = 256;   // mori: staticHeapUsed 从 256 起步防自引用（init.cpp:261-266）
  void* alloc(size_t n) {
    size_t off = (used + 255) / 256 * 256;
    if (off + n > kHeapBytes) return nullptr;
    used = off + n;
    return base + off;
  }
  static constexpr size_t kHeapBytes = 16ULL << 20;   // mori 默认 4GB 的缩小版
};

int main() {
  setvbuf(stdout, NULL, _IONBF, 0);
  hipDeviceProp_t prop;
  HIP_CHECK(hipGetDeviceProperties(&prop, 0), "props");
  printf("device=%s warpSize=%d\n", prop.gcnArchName, prop.warpSize);
  int failures = 0;

  // ==== M1 静态堆: Uncached 大块 + 256B 对齐偏移切割（mori 默认模式）====
  {
    uint8_t* heap = nullptr;
    // mori: hipExtMallocWithFlags(Uncached)（init.cpp:237-242）
    HIP_CHECK(hipExtMallocWithFlags((void**)&heap, OffsetAllocator::kHeapBytes,
                                    hipDeviceMallocUncached), "M1 static alloc");
    OffsetAllocator alloc;
    alloc.base = heap;
    // 偏移切割 3 个对象（模拟 rank 间分配的对称堆区）
    void* a = alloc.alloc(1024);
    void* b = alloc.alloc(2048);
    void* c = alloc.alloc(512);
    if (!a || !b || !c) { printf("M1 alloc FAIL\n"); return 2; }
    // GPU 侧写读（SM store 经 L2，D2H 读取需内核完成刷新——标准 HIP 模型）
    HIP_CHECK(hipMemsetAsync(a, 0x11, 1024), "M1 fill a");
    HIP_CHECK(hipMemsetAsync(b, 0x22, 2048), "M1 fill b");
    HIP_CHECK(hipMemsetAsync(c, 0x33, 512), "M1 fill c");
    HIP_CHECK(hipDeviceSynchronize(), "M1 sync");
    std::vector<unsigned char> va(1024), vb(2048), vc(512);
    HIP_CHECK(hipMemcpy(va.data(), a, 1024, hipMemcpyDeviceToHost), "M1 read a");
    HIP_CHECK(hipMemcpy(vb.data(), b, 2048, hipMemcpyDeviceToHost), "M1 read b");
    HIP_CHECK(hipMemcpy(vc.data(), c, 512, hipMemcpyDeviceToHost), "M1 read c");
    bool ok = true;
    for (auto v : va) if (v != 0x11) ok = false;
    for (auto v : vb) if (v != 0x22) ok = false;
    for (auto v : vc) if (v != 0x33) ok = false;
    // 256B 对齐检查
    bool aligned = ((uintptr_t)a - (uintptr_t)heap) % 256 == 0 &&
                   ((uintptr_t)b - (uintptr_t)a) >= 1024 &&
                   ((uintptr_t)c - (uintptr_t)b) >= 2048;
    printf("M1 static heap (Uncached + offset alloc): fill/readback=%s bump-order=%s -> %s\n",
           ok ? "OK" : "CORRUPT", aligned ? "y" : "N", (ok && aligned) ? "PASS" : "FAIL");
    if (!(ok && aligned)) ++failures;
    HIP_CHECK(hipFree(heap), "M1 free");
  }

  // ==== M2 VMM 模式形态对照（物理块挂载 + 槽位；lsa_flat_va 已深测跨进程）====
  {
    void* flat = nullptr;
    HIP_CHECK(hipMemAddressReserve(&flat, 8ULL << 20, 2ULL << 20, 0, 0), "M2 reserve 8MB");
    hipMemGenericAllocationHandle_t h;
    hipMemAllocationProp ap = {};
    ap.type = hipMemAllocationTypePinned;
    ap.location.type = hipMemLocationTypeDevice; ap.location.id = 0;
    HIP_CHECK(hipMemCreate(&h, 2ULL << 20, &ap, 0), "M2 create 2MB");
    HIP_CHECK(hipMemMap(flat, 2ULL << 20, 0, h, 0), "M2 map");
    hipMemAccessDesc desc;
    desc.location.type = hipMemLocationTypeDevice; desc.location.id = 0;
    desc.flags = hipMemAccessFlagsProtReadWrite;
    HIP_CHECK(hipMemSetAccess(flat, 2ULL << 20, &desc, 1), "M2 setAccess");
    HIP_CHECK(hipMemset(flat, 0x44, 4096), "M2 fill");
    HIP_CHECK(hipDeviceSynchronize(), "M2 sync");
    std::vector<unsigned char> v(4096);
    HIP_CHECK(hipMemcpy(v.data(), flat, 4096, hipMemcpyDeviceToHost), "M2 read");
    bool ok = true;
    for (auto x : v) if (x != 0x44) ok = false;
    printf("M2 VMM mode (reserve+create+map+setAccess): fill/readback=%s -> %s\n",
           ok ? "OK" : "CORRUPT", ok ? "PASS" : "FAIL");
    if (!ok) ++failures;
    hipMemUnmap(flat, 2ULL << 20);
    hipMemRelease(h);
    hipMemAddressFree(flat, 8ULL << 20);
  }

  // ==== M3 isolation 模式: 每对象独立 hipMalloc（无堆切割）====
  {
    unsigned int *x = nullptr, *y = nullptr;
    HIP_CHECK(hipMalloc((void**)&x, 1024 * 4), "M3 alloc x");
    HIP_CHECK(hipMalloc((void**)&y, 1024 * 4), "M3 alloc y");
    HIP_CHECK(hipMemset(x, 0x55, 1024 * 4), "M3 fill x");
    HIP_CHECK(hipMemset(y, 0x66, 1024 * 4), "M3 fill y");
    HIP_CHECK(hipDeviceSynchronize(), "M3 sync");
    std::vector<unsigned int> vx(1024), vy(1024);
    HIP_CHECK(hipMemcpy(vx.data(), x, 1024 * 4, hipMemcpyDeviceToHost), "M3 read x");
    HIP_CHECK(hipMemcpy(vy.data(), y, 1024 * 4, hipMemcpyDeviceToHost), "M3 read y");
    bool ok = true;
    for (auto v : vx) if (v != 0x55555555u) ok = false;
    for (auto v : vy) if (v != 0x66666666u) ok = false;
    // isolation 语义: 两对象独立分配，地址无堆切割的邻接关系
    bool isolated = (uintptr_t)y - (uintptr_t)x > (1024 * 4);
    printf("M3 isolation mode (independent allocs): fill/readback=%s non-adjacent=%s -> %s\n",
           ok ? "OK" : "CORRUPT", isolated ? "y" : "n", (ok) ? "PASS" : "FAIL");
    if (!ok) ++failures;
    hipFree(x); hipFree(y);
  }

  printf("%s\n", failures == 0 ? "ALL PASS" : "HAS FAILURES");
  return failures;
}
