# flydsl_kernel_model — FlyDSL 编程模型与代码生成（§2，SOURCE_VERIFIED）

**类目**: compiler ｜ **验证等级**: `SOURCE_VERIFIED`（编程模型考古完成 + 容器内
flydsl 0.5.4 安装取证；**启动执行被 torch 依赖阻塞**——如实标注）
**上游对应**: `python/mori/ops/gemm_ar/kernels_sdma.py` @ `c5bdc391`

## 1. 编程模型考古（SOURCE_VERIFIED）

FlyDSL 是 mori MORI-FUSED（GEMM+集合通信融合）的 Python DSL，MLIR-based 代码
生成栈（`flydsl._mlir`）。mori 的使用形态（`kernels_sdma.py`）：

```python
import flydsl.compiler as flyc
import flydsl.expr as fx
from flydsl.expr import const_expr
import flydsl.expr.gpu as fgpu
from flydsl._mlir import ir                        # MLIR 直通

@flyc.kernel(name="mori_sdma_push_...", known_block_size=[PUSH_THREADS, 1, 1])
def push(dev_comm: Int64, win: Int64):
    tid = fx.thread_idx.x
    w = cco.CachedWindow(win)
    sdma = cco.DevComm(dev_comm).sdma()
    if const_expr(pushes):                          # 编译期分支
        sdma.put(tid, win, ..., coop=cco.CoopScope.THREAD, signal=signal)
    raw_cco.cco_system_fence(fx.Int32(0))           # ROCDL/设备封装
    _signal_and_wait(w, arr_off, flag, tid)
    fgpu.barrier()
```

要点：
- **@flyc.kernel(name, known_block_size)**：Python 函数 → GPU kernel；block size
  编译期已知（known_block_size）则展开
- **fx 表达式系统**：Int64/Int32/Float32、thread_idx、`const_expr`（编译期 if）、
  `fx.rocdl.ds_bpermute`（ROCDL 内在穿透，kernels_sdma.py:146）
- **MLIR 直通**：`flydsl._mlir.ir` + llvm dialect（kernels_sdma.py:91）
- **cco 设备层**（`mori/cco/device/flydsl/`）：DevComm/CachedWindow/sdma.put/
  quiet_queue（CoopScope）、buffer_load/store 缓存策略（CM_CACHED/NT/SC0/SC1）、
  u32 信号槽
- **分桶 JIT**：`GemmArOp._compiled(m)` 按 (N,K,M bucket) 编译并缓存变体；
  启动经 `fx.Stream(torch.cuda.current_stream())` 接入 torch 流

GEMM 主体（`_gemm_a8w8_8wave.py` 8-wave fp8 schedule）是 **gfx950 专属**；
`requirements-build.txt:9-12` 记录了 "flydsl backend" 依赖 cco Cython 扩展的
构建耦合。

## 2. 安装与阻塞取证（容器内实测 2026-11-23/24）

- `pip install flydsl`（PyPI，cp312 manylinux wheel）→ **flydsl 0.5.4 可装**
- `import flydsl` ✓；`import flydsl.compiler` → **ModuleNotFoundError: torch**
  （`flydsl/compiler/jit_argument.py:12 import torch`——PointerJitArg/_LayoutPlan
  用 torch tensor 元数据）
- **阻塞已精确定位（2026-11-24 实测）**：装 torch 2.15.0+cu132（PyPI 清华镜像）
  后 `import flydsl` / `flydsl.compiler` 全链成功 ✓，但启动路径
  `torch.arange(device="cuda")` → "Found no NVIDIA driver"——**CUDA 变体 torch
  无法驱动 AMD GPU**。解除阻塞需 torch-ROCm 构建（~2GB wheel）。演示代码就绪。

## 3. Hardware Matrix

FlyDSL GEMM 主体 gfx950 专属；flyc.kernel 基础形态理论上 arch 无关（未验证）。

## 4. Execution Result

未执行（torch 阻塞）。`src/flydsl_demo.hip.py` 为就绪的演示代码。
