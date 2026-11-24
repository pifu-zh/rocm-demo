# shmem_heap_modes — mori SHMEM 对称堆三模式复现（D-02）

**类目**: runtime ｜ **验证等级**: `HARDWARE_PASS`（gfx1030 实测，3 模式全过）
**上游对应**: `src/shmem/init.cpp` @ `c5bdc391`——`ConfigureShmemMode()` :678-701
（env `MORI_SHMEM_MODE` = isolation / static_heap 默认 / vmm_heap）

## 1. 原理说明

mori SHMEM 的对称堆有三种模式（`init.cpp:678-701`），本 demo 逐一复现分配形态与
可见性语义（单 GPU 单进程；跨进程维度由 ipc_symmetric_heap / lsa_flat_va 覆盖）：

| 模式 | mori 实现 | demo 复现点 | 结果 |
|---|---|---|---|
| **static_heap（默认）** | `hipExtMallocWithFlags(Uncached)` 4GB 大块 + 256B 对齐偏移切割（staticHeapUsed 从 256 起步防自引用，init.cpp:261-266） | Uncached 大块 + bump 分配器切 3 对象 → GPU fill → D2H 读回 + bump 顺序检查 | ✅ |
| **vmm_heap** | `TryInitializeVMMHeap` :278-337：要求 ROCm≥7.0 + VMM 支持，16GB 虚拟/64MB chunk；失败**回退静态堆**（:370-375） | hipMemAddressReserve(8MB)+Create(2MB)+Map+SetAccess → fill/readback | ✅ |
| **isolation** | 无对称堆——各 PE 各自分配，put/get 走指针换算 | 独立 hipMalloc×2 → 各自 fill/readback | ✅ |

关键细节（从 mori 源码提取并在 demo 中复现）：
- 静态堆偏移分配器的 **256B 对齐 + 起步偏移 256**（防 self-reference 的设计）
- Uncached 分配的 D2H 读回：SM store 经 L2 后 D2H 读回依赖标准内核完成刷新
  （与 twoshot_ar_protocol 的发现一致——该处 D2H 读 NT store 写穿的内存；
  本 demo 用 hipMemsetAsync（SDMA/fill 路径）写，读回两侧一致）
- VMM 模式的**回退链**：VMM 不可用 → 静态堆（mori init.cpp:370-375）

## 2. 上游出处

- `src/shmem/init.cpp:678-701`（模式选择）、`:237-242`（Uncached 静态堆）、
  `:261-266`（256 起步偏移）、`:278-337`（VMM 初始化）、`:370-375`（回退链）
- 考古报告：`docs/archaeology/02-shmem-cco-kiwi.md` §1.2

## 3. 独立实现说明

单文件 HIP C++，三段独立验证。OffsetAllocator 为 mori 静态堆切割器的最小形态
（256B 对齐 + bump）。

## 4. Reference / Correctness Test

fill-pattern 读回逐字节比对；bump 顺序与 256B 对齐由 host 独立断言。

## 5. 构建

```bash
demos/runtime/shmem_heap_modes/scripts/build_run.sh   # 容器内
```

## 6. Inspection

`results/run_gfx1030.log`。

## 7. Hardware Matrix

gfx1030 + ROCm 10.1.0 实测三模式全过（VMM 在 RDNA2 上可用——与 lsa_flat_va 互证）。

## 8. Execution Result

ALL PASS（2026-11-23）。未验证事项：跨进程对称堆（ipc_symmetric_heap 已覆盖）、
Uncached 与 Cached 分配在 IPC alias 下的策略不一致（twoshot_ar_protocol 的发现，
ARCH_MATRIX 已记）。
