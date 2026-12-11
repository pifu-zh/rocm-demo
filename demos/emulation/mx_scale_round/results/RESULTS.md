# Results — mx_scale_round（aiter mx_quant_utils.h + quant_amax_floor.h 逐字剥离）2026-12-11

环境：容器 gfx-m1（rocm-dev:10.1.0 = core-10.1，HIP 7.16 / AMD clang 24），
GPU RX 6950 XT（gfx1030），-O3。纯 device-side 数学，宿主整数/双精度模型对拍。

## 判定：SOURCE_VERIFIED + HARDWARE_PASS

| 检查 | 结果 |
|---|---|
| 逐字拷贝 | `cmp` 字节相同 ×2：`mx_quant_utils.h`（246 行）+ `quant_amax_floor.h`（20 行） |
| E8M0 舍入扫掠 | **49152 案例（4096 amax × 4 模式 × 3 dtype）0 mismatch**——边界值（6/448/240/128/256/447.9）、2^k×[.25,1] 全网格、kAmaxFloor、1e-30/1e30、NaN/Inf、4096 随机 |
| `kAmaxFloor` | 位型 == 1e-10f；448/floor = 4.480e12（文档 ~4.5e12 声明） |
| `inv_scale()` 文档声明 | **精确证实**：256 字节中仅 byte 254 与 1.0f/dq 不同（2^-127 subnormal 被 rcp 冲到 +0）——与源码注释逐字吻合 |
| `mx_scale_shuffle_idx` | 32×64 tile（pad 64）满映射 = 双射，无碰撞 |

## 宿主模型（独立性说明）

期望由文档化公式（floor/ceil_pow2、Even 半步位加）以双精度重算预测 float 乘积
（两 float 之积在 double 中精确 → 舍入后即设备乘法的正确舍入结果）；NaN/Inf 只比
指数域。修复过程中纠正过一次**模型自身 bug**（E8M0 byte = 指数域 127，非浮点最高
字节 0x3F）——模型错了 49140/49152 个案例而模块零错，独立模型的 finding 方向性
证明了它确实独立。

## 调用面纪律

`fp_f32_to_e8m0_block_scale` 模板实参必须编译期烘焙（模块的 switch-on-constant
纪律，与 s_waitcnt 同族）——driver 用 `<int M>` 模式阶梯展开，不用运行时分发。
