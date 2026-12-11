# flydsl_escape_hatch — flydsl 四级逃生舱梯（HARDWARE_PASS，模型 demo）

**类目**: compiler ｜ **等级**: `HARDWARE_PASS`（四级全部实跑位级验证 + ISA 特征指令取证）

flydsl 的设计精髓不是某个功能，而是**下钻梯度**：表达式系统覆盖 95% 的代码，
剩下 5% 硬活靠逐级下钻，每一级都有独立的可观测证据。本 demo 只体现这个模型。

| 级 | 层 | 内容 | 证据 |
|---|---|---|---|
| L1 | 纯 fx 表达式 | `dst[i] = src[i] * 2.0`（DSL 正形基线） | 输出 vs CPU 模型 |
| L2 | `fx.rocdl` 内在穿透 | `ds_bpermute` 波内重排（lane i 收 lane i^1） | 输出位级 + **ISA 含 `ds_bpermute`** |
| L3 | `_mlir` 直通 llvm dialect | `llvm.InlineAsmOp` 手注 `v_med3_f32`（fx 层连 median-of-3 都没有） | 输出位级 + **末级 ISA 原样含手写 asm**（`;;#ASMSTART v_med3_f32 v1, v1, v2, v3; ;;#ASMEND`） |
| L4 | `from_c_void_p` 原生指针 | 一块 slab 主机侧手动切 3 个逻辑数组（0/64KB/128KB），DSL 只见三个裸指针 | 三数组各自位级验证 |

## 契约记录（走弯路实证）

- `fx.rocdl` 内在的 `res` 参数要 **MLIR 类型对象**：类型工厂 `T.i32()` 须在 kernel
  追踪上下文内调用；返回的 OpResult 可直接被 fx 存储收下（隐式 coerce）
- `ds_bpermute` 是整数 op（`ds_bpermute_b32`），index = 源 lane*4
- inline asm 会经**进程内 lld 按 gfx1030 校验**——手注 `v_brev_b32` 直接被拒
  （"instruction not supported on this GPU (gfx1030)"）；逃生舱不绕过目标校验，
  这本身是设计证据

## 结果

`results/run_gfx1030.log`：四级全 PASS，退出码 0；`results/isa/` 留 L2/L3 末级
ISA 与 evidence.txt。

复现：`docker exec gfx-m1 bash <repo>/demos/mori/compiler/flydsl_escape_hatch/scripts/build_run.sh`
