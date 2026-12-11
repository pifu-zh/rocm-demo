# Results — dpp_scan（aiter dpp_scan.h 逐字剥离）2026-12-11

环境：容器 gfx-m1（rocm-dev:10.1.0 = core-10.1，HIP 7.16 / AMD clang 24），
GPU RX 6950 XT（gfx1030，warpSize 32），-O3。

## 判定：SOURCE_VERIFIED + HARDWARE_PASS（默认 16-lane 面）+ 三层移植性判定

| 检查 | 结果 |
|---|---|
| 逐字拷贝 | `cmp` 字节相同 ×3：`dpp_scan.h`（52 行）+ `opus/opus.hpp` + `opus/dtypes.hpp` |
| `row_inclusive_sum_dpp<16>`（默认形态，上游 5 处调用） | **32/32 lane 位级全对** × 2 数据集（任意计数 + 全 1） |
| `row_inclusive_sum_dpp<8>`（上游唯一显式实例化 :3406） | **31-32/32 lane 错** vs GCN 8-group 模型——RDNA2 DPP bank_mask 边界语义与 GCN 不同，GCN 语义模块在 gfx10 上静默错值 |
| `wave_inclusive_sum_dpp` | **编译期阻断**：LLVM verifier "Invalid dpp_ctrl value: broadcasts are not supported on GFX10+"（dpp_ctrl 0x142/0x143 = row_bcast:15/31，GFX10+ 非法） |
| 负对照（exclusive 期望 vs inclusive 输出） | 全 lane 不同 → inclusive-ness 被真实测量 |

## 三层移植性判定（本剥离的主要产出）

1. **默认 16-lane 行扫描：gfx1030 干净**——row_shr:1/2/4/8 全序列位级正确。
2. **`<8>` 实例化：静默错值**——上游 topk_per_row_kernels.cu:3406 若在 RDNA2
   编译将得到错数据（RDNA2 DPP 的 bank_mask 不复现 GCN 的 4/8-lane 分组边界；
   两组数据两次运行不一致的错值模式也与 GCN 确定性不同）。重建 topk_per_row
   于 RDNA2 的任何人必须先看本条。
3. **wave 全宽变体：工具链硬阻断**——不是静默错值而是 verifier 拒绝，GFX9
   专属路径在架构层面不可达。

## 剥离注记

- 驱动门槛 = 上游可移植面（默认 16 + 负对照）；`<8>`/wave 是记录在案的发现，
  不是门槛。
- `<4>`/`<2>` 模板无上游调用点，按"只测上游调用面"纪律不测。
- 数据两套：任意小计数（0..4）与全 1（上游 0/1-flags 形态），宿主整数模型
  位级精确。
