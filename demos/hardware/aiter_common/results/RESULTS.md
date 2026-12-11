# Results — aiter_common（aiter 公共头四文件链逐字剥离）2026-12-11

环境：容器 gfx-m1（rocm-dev:10.1.0，HIP 7.16 / clang 24），GPU RX 6950 XT，
-O3。全链编译通过（aiter_hip_common 732 + aiter_enum 103 + aiter_logger 1874
+ ck_tile_shim 631 = 3340 行逐字拷贝，cmp ×4）。

## 判定：SOURCE_VERIFIED + HARDWARE_PASS

| 检查 | 结果 |
|---|---|
| 逐字拷贝 | 4 文件 `cmp` 字节相同 |
| device WARP_SIZE（真模块替换 dpp_reduce 的 excerpt stub 预言） | **32** ✓（GFX9 分支未取，与 stub 一致） |
| `get_gpu_arch()`（host 静态函数） | 返回 "gfx1030" |
| `get_num_cu_func()` | 40 = hipDeviceProp.multiProcessorCount |
| `is_fp8_ocp_arch()` | false（gfx1030 不在 fp8-ocp 表，符合预期） |
| `AiterThrowGuard` 作用域 | throw 消息 "[AITER] f:1 probe"；出栈恢复 prev 标志 |
| `aiter_logger` env 级别 | AITER_LOG_LEVEL=DEBUG→10，缺省→20 |

## 剥离注记

- `get_gpu_arch`/`get_num_cu_func`/`is_fp8_ocp_arch` 是**宿主静态函数**（全局
  作用域、internal linkage）——不能从 kernel 调用；上游调用点即宿主代码。
- WARP_SIZE 是 `WarpSizeValue` 转换算子（device 32/GFX9 64；host 常量求值兜底
  64）——上游警告"勿在宿主运行时使用"已由 stub 文档化，真模块同款行为。
- ck_tile_shim.h（631 行）为 ENABLE_CK 未定义时的 ck_tile 替身，纯 std 依赖。
