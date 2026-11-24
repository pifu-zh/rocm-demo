# memory_ordering_scopes — agent vs system scope 内存序实测（C-05）

**类目**: runtime ｜ **验证等级**: `HARDWARE_PASS`（gfx1030 实测，T1-T4 全过）
**上游对应**: `include/mori/cco/cco_scale_out.hpp:615-620` @ `c5bdc391` +
`include/mori/core/utils/utils.hpp:142-226`（atomic scope 封装）

## 1. 原理说明

mori 的内存序纪律（`cco_scale_out.hpp:615-620` 注释原文）：
```
relaxed agent-scope atomics（coherent across XCDs without flushing L2）
ordered by explicit system fences.
Acquire/release at agent scope would add an L2 invalidate or write-back to
every post, which measured at ~2 us on MI308X.
```
即：**agent-scope relaxed 原子**在同 GPU 内跨 XCD 一致（共享 L2），配合显式
system fence 实现跨域发布——比 acquire/release agent-scope 省去每次的 L2
invalidate/write-back（MI308X 上实测 ~2µs）。

**gfx1030 实测**（本机单 GPU、40 CU 单 L2）：

| 测试 | 内容 | 结果 |
|---|---|---|
| T1 agent-scope | 16 block × 64 线程 × 1000 次 fetch_add | counter=1024000 精确 |
| T2 system-scope | 同形态对照 | counter=1024000 精确 |
| T3 吞吐对照 | agent vs system 各 16 block × 100K 次原子 | **差异 0.0%**——单 L2 架构上两 scope 等价（mori 注释的 ~2µs 是 MI308X 多 XCD 架构的 L2 invalidate 开销，本机不预期） |
| T4 fence 可见性 | agent-scope store + threadfence_system → host D2H | 0xCAFEBABE 精确 |

关键教学价值：mori 的 scope 选择是**架构依赖的**（多 XCD 架构上 agent-scope
省跨 XCD L2 flush；单 L2 架构上 agent 与 system 等价）——不能照抄注释里的
"~2µs" 差异到不同硬件。

## 2. 上游出处

- `cco_scale_out.hpp:615-620`（agent-scope + system fence 纪律与 ~2µs 注释）
- `cco_scale_out.hpp:625-633`（markWqesReady: relaxed agent store → system
  fence → tag store 的三段式发布）
- `utils.hpp:142-226`（__hip_atomic_* scope 封装）
- 考古报告：`docs/archaeology/01-framework-core.md` §3.2（内存序总表）

## 3. 独立实现说明

单文件 HIP C++。agent scope 用 `__HIP_MEMORY_SCOPE_AGENT`，system 用
`__HIP_MEMORY_SCOPE_SYSTEM`（HIP 内建 atomic 原生 scope 参数——无需 inline asm）。

## 4. Reference / Correctness Test

T1/T2 期望 = grid×block×iters 精确；T3 计时为信息性（非验收项）；T4 判据 =
D2H 读回精确常量 0xCAFEBABE。

## 5. 构建

```bash
demos/runtime/memory_ordering_scopes/scripts/build_run.sh   # 容器内
```

## 6. Inspection

`results/run_gfx1030.log`。ISA 观察：agent vs system scope 的 fetch_add 编译
产物差异可用 Demo 2 的 objdump 管线验证（agent 省略 system-level 等待）。

## 7. Hardware Matrix

| 架构 | 结论 |
|---|---|
| gfx1030 + ROCm 10.1.0（本机） | 两 scope 正确等价、吞吐差异 0.0%（单 L2） |
| MI308X（多 XCD，mori 生产） | agent-scope + system fence 省 ~2µs/post（上游注释声称） |
| 通用规则 | 单 L2 架构上两 scope 语义等价；多 L2/XCD 架构上 agent-scope 省跨域 flush |

## 8. Execution Result

ALL PASS（2026-11-24）。未验证事项：MI308X/多 XCD 真机对照（本机无）、
acquire/release vs relaxed+fence 的 ISA 指令数差异（可后续用 Demo 2 管线做）。
