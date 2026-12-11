# Results — custom_all_reduce（aiter 6862 行逐字剥离 + 依赖闭包 11 文件）2026-12-11

环境：容器 gfx-m1（rocm-dev:10.1.0 = core-10.1，HIP 7.16 / clang 24），
GPU RX 6950 XT（gfx1030）单卡。

## 判定：SOURCE_VERIFIED + COMPILE_BLOCKED（可执行验证脚本 scripts/verify.sh）

| 检查 | 结果 |
|---|---|
| 逐字拷贝 | `cmp` 字节相同 ×11：`custom_all_reduce.cuh`（6862 行）+ 全依赖闭包（aiter_hip_common/enum/logger/ck_tile_shim/mx_quant_utils/quant_amax_floor/hip_float8/hip_float8_impl/opus/opus.hpp/opus/dtypes.hpp）|
| 全闭包独立编译 | 唯一阻断：`CU_POINTER_ATTRIBUTE_RANGE_START_ADDR` 未声明（:4826/:4843 两处） |
| 阻断根因 | **ROCm 10.1 头文件不携带该常量**（新版 HIP/CUDA 环境才有）；aiter 全库亦无定义（外部构建环境提供）；aiter 从未为 gfx1030 编译此模块 |

## 定性

- 模块本身面向 MI 系多卡（IPC handle + 跨进程显存映射 + Signal/RankData/
  RankSignals/AllGatherV 类型族 + 1stage/2stage/allgather kernel 族）
- 单卡无法做运行时验证（IPC 语义需 ≥2 GPU）——运行时档欠账已在 README 注明
- 未伪造缺失常量的数值（错误的 RANGE 校验值会静默破坏指针安全检查）——
  阻断如实记录，scripts/verify.sh 是其可执行记录

## License

11 文件上游 MIT 原文逐字保留。verify 脚本：Apache-2.0。
