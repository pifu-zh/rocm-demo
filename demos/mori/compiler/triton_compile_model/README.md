# triton_compile_model — Triton 编译模型与 gfx1030 消费链（§2 "Triton 的编译模型"）

**类目**: compiler ｜ **验证等级**: `HARDWARE_PASS`（Triton 编译的 kernel 经 HIP
module API 在 gfx1030 上实跑，mism=0/4096）+ `STATIC_ANALYSIS_PASS`（全阶段
中间产物：TTIR/TTGIR/LLIR/ISA/HSACO 逐级落盘）

**上游关联**: mori 的 shmem 设备 bitcode（cov=5）正是为 Triton extern 链接而生
（`core.py:99-171`，见 B-08 demo）；本 demo 验证 Triton 编译模型本身及其产物
被 HIP 运行时消费的完整链路。

## 1. 原理说明

Triton 编译流水线（kernel.py 的 vector-add kernel 走全管线）：
```
@triton.jit Python → TTIR（层级无关）→ TTGIR（GPU 抽象/coalesce/layout）
→ LLIR（LLVM IR，AMDGPU 后端前）→ AMDGCN ISA（汇编）→ HSACO（code object）
→ hipModuleLoad/GetFunction/Launch（HIP 运行时消费）
```
全部中间产物逐级落盘（`results/ir/`）——满足目标 §2 "必须保留关键中间产物"。

### 关键发现（工具链版本考古）

1. **上游 Triton 3.9 已放弃 RDNA2**：`unsupported target: 'gfx1030'`
   （ConvertWarpPipeline 阶段报错，MLIR 诊断完整留档）。mori 的 Triton extern
   路径在 gfx1030 上被上游工具链版本卡死的判定成立——但**旧版可用**：
2. **triton 3.5.1+rocm7.2（AMD 官方 rocm 变体 wheel）完整支持 gfx1030**：
   全流水线编译成功、产物在 ROCm 10.1 运行时上加载运行正确——版本组合
   "triton 3.5.1+rocm7.2 编译 × ROCm 10.1 运行时消费" 向后兼容。
3. **Triton 内核 ABI（实测元数据）**：amdhsa.kernels 显示 **6 个 kernarg**——
   4 个用户参数 + **2 个隐藏指针**（global scratch 等）；`kernarg_segment_size=48`；
   `max_flat_workgroup_size=128`（num_warps=4）——`BLOCK=1024` 是"每程序元素数"，
   128 线程 strided 覆盖。首版用 1024 线程启动 → launch failure；漏传隐藏参数 →
   launch failure。两处失败形态与修复均已留档。

## 2. 上游出处

- Triton 编译管线：`triton/compiler/compiler.py`（3.5.1: stages ttir→ttgir→llir→isa）
- mori 关联：`python/mori/jit/core.py:99-171`（shmem bitcode 供 Triton 链接）、
  `docs/MORI_JIT_ARCHITECTURE.md:204-231`（extern lib 消费）
- 容器依赖：`/opt/triton35` = triton 3.5.1+rocm7.2.0.gita272dfa8 site-packages
  （host `~/.local/lib/python3.12/site-packages/triton*` 拷入）

## 3. 独立实现说明

- `src/kernel.py`：vector-add Triton kernel（masked load/store）
- `src/compile_stages.py`：`triton.compile(ASTSource(...), target=GPUTarget("hip","gfx1030",32))`
  手动驱动全管线，逐阶段落盘
- `src/hip_module_runner.cpp`：hipModuleLoad/GetFunction/Launch 消费 hsaco
  （含 Triton ABI 的 6 参适配 + 128 线程启动配置）

## 4. Reference / Correctness Test

consumer 验证 `o[i] == x[i] + y[i]`（x/y 为 host 独立生成的 4096 元素），mism=0。

## 5. 构建

```bash
demos/compiler/triton_compile_model/scripts/build_run.sh   # 容器内
```
容器内 triton 环境重建（若 /opt/triton35 丢失）：
```bash
docker cp <host>/.local/lib/python3.12/site-packages/triton gfx-m1:/opt/triton35/triton
# + dist-info 目录；python3.12 为容器原生（24.04）
```

## 6. Inspection

`results/ir/`：add_kernel.{ttir,ttgir,llir,amdgcn}（文本，逐级可读）+ hsaco +
kernel_name.txt；`results/run_gfx1030.log`（全流程输出）。

## 7. Hardware Matrix

| 架构 | 结论 |
|---|---|
| **gfx1030 + triton 3.5.1+rocm7.2 → ROCm 10.1 运行时** | ✅ 编译+运行全链 |
| gfx1030 + 上游 triton 3.9 | ❌ unsupported target（上游放弃 RDNA2——本 demo 的关键取证） |
| gfx942/950/1250 + triton 3.9 | 上游支持（未在本机验证） |

## 8. Execution Result

`results/run_gfx1030.log`：全流程 PASS（2026-11-24，两轮稳定）。
未验证事项：Triton kernel 调用 mori shmem extern bitcode（extern_elementwise
链接——需要 triton 侧 API 适配，见 B-08）；tl.dot 等计算密集形态的 ISA 质量。
