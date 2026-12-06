# lds_async — aiter 异步 DRAM→LDS 直通模块的逐字剥离（K 路径）

**类目**: emulation · **验证级别**: SOURCE_VERIFIED + HARDWARE_PASS（目标）
**上游**: `aiter/csrc/kernels/mha_native/fused/op_lds.hpp` @ `1eab5ae12c93af3c8c660202d9a413f637c2f011`（MIT）
**剥离方式**: **逐字拷贝**（`cmp` 字节相同，见 build 日志），不改造——include 依赖
`runner/params.hpp` 以最小 stub 满足（op_lds.hpp 本体不引用任何 params 符号）。
**结果**: 见 `results/RESULTS.md`

## 模块是什么（aiter D64 FMHA fwd 的 LDS 数据搬运层）

- **K 路径**: `async_copy_k_subtile` —— `__builtin_amdgcn_raw_ptr_buffer_load_lds`
  **DRAM→LDS 直通，零 VGPR 占用**（源码自述："saves registers (raising occupancy)
  and lets the load overlap GEMM0 compute"——这就是 aiter 版 soft TMA 的资源节省机制）
- **异步纪律**: 每次 issue 只 bump vmcnt；消费前必须 `async_load_fence`（vmcnt 排空
  至 ≤N，N=4 为流水线档、0 为全排空）+ `s_barrier`；LDS 读写互斥用 `block_sync_lds`
  （lgkmcnt(0)+barrier）
- **几何**: 256 线程 = 4 warp × **64 lane（wave64）**；m0 每波私有，按
  `buf*4608 + warp*0x110 + issue*0x440 + lane*4` 扇出；单次 issue 256B/波
- 3-buffer 旋转 + bank-conflict padding（0x110=272B per-warp stride）由调用方
  pipeline.hpp 编排

## 本 driver 验证什么

单 workgroup（256 线程）单 tile：两个 headdim 半 tile（k_col 0/32 → buf 0/1）按
pipeline.hpp 的顺序 stage，然后 `fence(0)+s_barrier` 全量 dump LDS 与**宿主按
模块自述字节图重算的期望**做**位级**对比（4608 dwords × 3 reps）。

负对照: mode 1 省略 fence 直接读——任何一次出现陈旧数据即证明 fence 承重
（审计规矩：机制 demo 必须自带反证）。

## 已知移植风险（保留实测记录）

1. `__builtin_amdgcn_raw_ptr_buffer_load_lds` 在 gfx1030/ROCm 7.2 有 miscompile
   记录（固定偏移 shared 数组基址折叠 m0=0 → +32 dword 错位）；本模块用动态共享
   基址 + 指针内偏移，10.1 下是否触发由本 driver 实测
2. 模块映射是 **wave64 原生**（`lane_id & 63`）；gfx1030 需显式 wave64
   （build 脚本默认加 `-mwavefrontsize64`），mode 2 报告 kernel 实际 wave 宽度

## Build & Run

```bash
cd demos/emulation/lds_async && bash scripts/build_run.sh
```

## License

`include/op_lds.hpp`: 上游 MIT 原文（文件头 SPDX 块），逐字保留。
driver/脚本: Apache-2.0（仓库默认）。
