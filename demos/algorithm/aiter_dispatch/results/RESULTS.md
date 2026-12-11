# Results — aiter_dispatch（aiter aiter_dispatch.h + aiter_enum.h 逐字剥离）2026-12-11

环境：容器 gfx-m1（rocm-dev:10.1.0），宿主 g++ -O3（host-only 模块；
-__HIP_PLATFORM_AMD__ + /opt/rocm/include 供 HIP 向量头）。

## 判定：SOURCE_VERIFIED + HARDWARE_PASS（host-only 模块）

| 检查 | 结果 |
|---|---|
| 逐字拷贝 | `cmp` 字节相同 ×2：`aiter_dispatch.h`（437 行）+ `aiter_enum.h`（103 行，enum+AiterDtype_to_str 单一事实源） |
| FLOATING16 阶梯 | fp16→`__half`、bf16→`hip_bfloat16` 槽位绑定正确 |
| FLOATING_TYPES（VLLM_ 阶梯） | fp32→`float` 正确 |
| VEC_SIZE 阶梯 | 32/16/8/4/2/1 全档 constexpr VEC_SIZE 正确绑定 |
| 错误路径 | 非 floating dtype 在 AiterThrowGuard 下抛 `runtime_error`，消息携带 dispatch NAME（"float16-only kernel"）与 dtype 串（"u8"），stderr 逐字可见 |

## 剥离注记

- 依赖 stub：`aiter_hip_common.h` excerpt（g_aiter_can_throw/AiterThrowGuard/
  check_fail/AITER_CHECK，上游 36/43-53/63-79/88-95 行原文；真文件 732 行在
  路线图）。**stub 首版漏了 AiterThrowGuard 的 `bool prev_;` 成员**——excerpt
  必须 class 整体摘录，不能凭记忆补。
- 上游 include 顺序：aiter_hip_common 先于 aiter_dispatch（driver 遵守）。
- 宏体 `__VA_ARGS__ break;` 要求调用方语句自带分号——do-while(0) 包裹合法。
- 该头与 `design/dispatch`（改写版）同源不同层：本剥离是上游原宏族，
  design/dispatch 是其行为级重写——两者并存供对照。
