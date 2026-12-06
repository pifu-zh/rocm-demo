# Results — lds_async（aiter op_lds.hpp 逐字剥离）2026-12-06

环境：容器 gfx-m1（rocm-dev:10.1.0 = core-10.1，HIP 7.16 / AMD clang 24），
GPU RX 6950 XT（gfx1030），`-mwavefrontsize64 -O3`。

## 判定：SOURCE_VERIFIED + HARDWARE_PASS

| 检查 | 结果 |
|---|---|
| 逐字拷贝 | `cmp` 字节相同 vs aiter @ 1eab5ae12 `csrc/kernels/mha_native/fused/op_lds.hpp` |
| wave64 | `-mwavefrontsize64` 在 gfx1030 生效，kernel 内报告 wavefront=64（模块映射硬需求满足） |
| 位级正确性 | **2048/2048 映射槽位** × 3 reps 全对（两个 headdim 半 tile，K 布局字节图按模块自述常量宿主重算） |
| 负对照（无 fence） | **10/10 reps 出现陈旧数据** → `async_load_fence` 承重实证 |

## 移植风险实测结论

1. **builtin miscompile（7.2 记录）在 10.1 + 本用法下不触发**：`__builtin_amdgcn_raw_ptr_buffer_load_lds`
   的 +32 dword 错位发生在"固定偏移 `__shared__` 数组、基址非 0"的用法；本模块
   是动态共享基址（offset 0）+ 指针内偏移由后端折叠进 m0——位级全对。
2. **wave64 在 gfx1030 HIP 中可用**（显式 flag），模块无需 wave32 改造。
3. K 布局每 per-warp slab 有 16B padding 缝隙（256B 有效 + 16B padding = 272B
   stride），模块从不写 padding——对比域必须排除（driver 的 `mapped[]`），
   且 LDS 不清零时 padding 槽是残留垃圾。

## 机制事实（源码自述 + 本验证互证）

aiter 版 soft TMA 的资源节省机制 = **零 VGPR 直通**（`buffer_load...lds`，
"streams HBM straight into LDS without occupying any VGPRs → raises occupancy,
lets the load overlap GEMM0 compute"）+ `async_load_fence(4)` 半排空流水
（下一 headdim 半的 4 次 issue 在飞时消费当前半）。异步粒度按每波 VM 指令计
（一 issue = 1 条），与 s_waitcnt 编码域完全兼容。
