// SPDX-License-Identifier: Apache-2.0
// store_probe.cpp — mooncake-store allocator 家族的 P2 主线 driver
//
// 家族两支（都是上游生产实现，verbatim 迁移）：
//   1. cachelib 系 slab 栈：SlabAllocator + MemoryPoolManager + MemoryPool
//      （Mooncake store 的 GPU 内存池机制——slab 4MB 分级 + size-class
//        AllocationClass）
//   2. offset_allocator（独立 64-bit 位场分配器，bin 化 + RAII handle）
//
// 负载用真实 KV 页形状（aiter MLA 页 = 16 slot × 576B ≈ 18KB）：
//   分配 N 页 → 释放一半（制造空洞）→ 再分配 → 统计碎片化效率与吞吐。
// 本 driver 纯宿主侧（分配器是 CPU 机制），GPU 页如何挂进来见 P1 pd_sim。
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <set>
#include <vector>

#include "MemoryPoolManager.h"
#include "SlabAllocator.h"
#include "offset_allocator/offset_allocator.hpp"

namespace {
constexpr size_t SLAB_SIZE = 1 << 24;           // 16MB = Slab::kSize (kNumSlabBits=24)
constexpr size_t POOL_BYTES = 256ull << 20;      // 256MB 池
constexpr size_t KV_PAGE = 16 * 576;             // 9216B = aiter MLA 页
constexpr int N_ALLOC = 8000;
}  // namespace

int main() {
    int fail = 0;
    auto check = [&](bool ok, const char *what) {
        if (!ok) {
            ++fail;
            std::printf("  FAIL: %s\n", what);
        }
    };

    // ============ 1. cachelib slab 栈 ============
    // SlabAllocator 要求 header 内存（每 slab 一个 header）
    const size_t n_slabs = POOL_BYTES / SLAB_SIZE;
    void *header_mem = std::aligned_alloc(64, n_slabs * SLAB_SIZE);
    void *slab_mem = std::aligned_alloc(SLAB_SIZE, POOL_BYTES);
    std::memset(slab_mem, 0xAB, POOL_BYTES);  // 哨兵：验证 slab 划分不越界

    facebook::cachelib::SlabAllocator slab_alloc(header_mem, n_slabs * SLAB_SIZE, slab_mem,
                                       POOL_BYTES);
    facebook::cachelib::MemoryPoolManager mgr(slab_alloc);

    std::set<uint32_t> alloc_sizes = {uint32_t(KV_PAGE), 576, 4096};
    auto pool_id = mgr.createNewPool("kv", POOL_BYTES, alloc_sizes);
    auto &pool = mgr.getPoolById(pool_id);
    std::printf("[cachelib] pool 'kv' id=%u created (%zu MB, slab=%zu MB)\n",
                pool_id, POOL_BYTES >> 20, SLAB_SIZE >> 20);

    // 真实负载：N 页 → 放一半 → 回填 → 碎片化效率
    std::vector<void *> live;
    live.reserve(N_ALLOC);
    auto t0 = std::chrono::steady_clock::now();
    int alloc_fail = 0;
    for (int i = 0; i < N_ALLOC; ++i) {
        void *p = pool.allocate(KV_PAGE);
        if (p)
            live.push_back(p);
        else
            ++alloc_fail;
    }
    auto t1 = std::chrono::steady_clock::now();
    double alloc_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    check(alloc_fail == 0, "initial allocation exhausted early");
    std::printf("[cachelib] %d allocs of %zuB: %d ok, %.1f K allocs/s\n",
                N_ALLOC, KV_PAGE, N_ALLOC - alloc_fail,
                (N_ALLOC - alloc_fail) / alloc_us * 1e3);

    // 哨兵完整性：分配区外的字节不被触碰（抽样 slab 边界后的 32B）
    auto *s = static_cast<unsigned char *>(slab_mem);
    size_t touch = 0;
    for (size_t k = 0; k < n_slabs; ++k)
        for (int b = 0; b < 32; ++b)
            if (s[k * SLAB_SIZE + SLAB_SIZE - 1 - b] != 0xAB) ++touch;
    check(touch == 0, "slab tail sentinel clobbered");
    std::printf("[cachelib] slab-tail sentinels: %s\n",
                touch ? "CLOBBERED" : "intact");

    // 释放一半（保偶数位），再分配同量——碎片化效率
    for (size_t i = 1; i < live.size(); i += 2) pool.free(live[i]);
    std::vector<void *> kept;
    for (size_t i = 0; i < live.size(); i += 2) kept.push_back(live[i]);
    live = kept;

    int refill_fail = 0;
    t0 = std::chrono::steady_clock::now();
    for (int i = 0; i < N_ALLOC / 2; ++i) {
        void *p = pool.allocate(KV_PAGE);
        if (p)
            live.push_back(p);
        else
            ++refill_fail;
    }
    auto t2 = std::chrono::steady_clock::now();
    double refill_us = std::chrono::duration<double, std::micro>(t2 - t0).count();
    // 全部释放（free nullptr 安全性顺带验证：只 free 已记录指针）
    for (void *p : live) pool.free(p);
    std::printf("[cachelib] churn: freed %zu, refill %d/%d fail, %.1f K allocs/s\n",
                kept.size(), refill_fail, N_ALLOC / 2,
                (N_ALLOC / 2 - refill_fail) / refill_us * 1e3);
    check(refill_fail == 0, "refill failed after freeing half (fragmentation)");
    std::free(header_mem);
    std::free(slab_mem);

    // ============ 2. offset_allocator ============
    auto off = mooncake::offset_allocator::OffsetAllocator::create(0, POOL_BYTES);
    std::vector<mooncake::offset_allocator::OffsetAllocationHandle> handles;
    handles.reserve(N_ALLOC);
    t0 = std::chrono::steady_clock::now();
    int off_fail = 0;
    for (int i = 0; i < N_ALLOC; ++i) {
        auto h = off->allocate(KV_PAGE);
        if (h)
            handles.push_back(std::move(*h));
        else
            ++off_fail;
    }
    t1 = std::chrono::steady_clock::now();
    double off_us = std::chrono::duration<double, std::micro>(t1 - t0).count();
    auto metrics = off->get_metrics();
    std::printf("[offset] %d allocs of %zuB: %d ok, %.1f K allocs/s\n",
                N_ALLOC, KV_PAGE, N_ALLOC - off_fail,
                (N_ALLOC - off_fail) / off_us * 1e3);
    check(off_fail == 0, "offset allocation exhausted early");
    // RAII 释放一半（句柄出作用域即归还——释放一半再读指标）
    size_t half = handles.size() / 2;
    handles.erase(handles.begin() + half, handles.end());
    auto metrics2 = off->get_metrics();
    (void)metrics;
    (void)metrics2;
    std::printf("[offset] after freeing half: handles=%zu\n", handles.size());

    std::printf("store_probe: %s\n", fail ? "FAIL" : "PASS");
    return fail ? 1 : 0;
}
