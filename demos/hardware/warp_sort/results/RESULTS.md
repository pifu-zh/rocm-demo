# Results — warp_sort（aiter warp_sort.h + opus/opus.hpp 逐字剥离）2026-12-06

环境：容器 gfx-m1（rocm-dev:10.1.0 = core-10.1，HIP 7.16 / AMD clang 24），
GPU RX 6950 XT（gfx1030，warpSize 32），-O3。

## 判定：SOURCE_VERIFIED + HARDWARE_PASS

| 检查 | 结果 |
|---|---|
| 逐字拷贝 | `cmp` 字节相同 ×3 文件：`warp_sort.h` + `opus/opus.hpp`（4099 行）+ `opus/dtypes.hpp` |
| `warp_bitonic_merge_sort_to_reg<float>` 全波降序（topk_softmax_kernels_group.cu:942 同款） | **32/32 lane 位级全对** |
| `warp_cumsum` inclusive 前缀和（:946 同款） | **32/32 lane 位级全对** |
| 负对照（升序期望 vs 降序输出） | 全 32 lane 不同 → 排序方向被真实测量 |

## 剥离注记

- opus.hpp 是 warp_sort.h 的唯一依赖（4099 行设备半 DSL，自足：仅 std 头 +
  dtypes.hpp + hip_runtime_api）——随依赖一并逐字入库，即路线图"opus 设备半"。
- 上游调用面 grep 实证：全部调用在 topk_softmax_kernels_group.cu（to_reg :942/
  :1326、cumsum :946、build_with_early_stop+combine 阶梯 :1378-1439）。
- **未覆盖（下一步深化）**：wave64 的 `build_with_early_stop(64,32,1)` +
  combine 半带阶梯（需 -mwavefrontsize64，lds_async 已证 gfx1030 可用）；
  向量 T_vec 形态；`AITER_WARP_SORT_USE_INLINE_ASM=1` 路径。
- driver 全程宿主整数模型（37 与 211 互素 → 32 值两两不同、位级排序良定义；
  前缀和精确可表示），无共享代码路径。
