# flydsl_kernel_model — FlyDSL 编程模型与代码生成（§2，HARDWARE_PASS）

**类目**: compiler ｜ **验证等级**: `HARDWARE_PASS`（flyc.kernel 基础形态 gfx1030
实跑通过 + 真机 ISA；GEMM 主体 gfx950 专属仍未动，其考古为 SOURCE_VERIFIED）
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

## 2. 安装与阻塞取证（2026-11-23/24）→ 阻塞被推翻（2026-12-12 实测）

- `pip install flydsl`（PyPI，cp312 manylinux wheel）→ **flydsl 0.5.4 可装**
- `import flydsl` ✓；`import flydsl.compiler` → **ModuleNotFoundError: torch**
  （`flydsl/compiler/jit_argument.py:12 import torch`）
- 装 torch 2.15.0+cu132 后 import 全链成功，但 `torch.arange(device="cuda")` →
  "Found no NVIDIA driver"——CUDA 变体 torch 驱不动 AMD GPU。**当时据此判为
  "启动被 torch 阻塞，解锁需 ~2GB torch-ROCm wheel"。这个推断是错的。**
- **2026-12-12 源码取证推翻阻塞判断**：
  - arch 检测首选 `rocm_agent_enumerator`/`rocminfo`（`runtime/device.py`，
    Linux 路径 torch 只是末位 fallback），**不碰 torch**；本机检出 gfx1030/warp32
  - 运行时自带 ctypes HIP 绑定（`runtime/device_runtime/rocm.py` →
    `libamdhip64.so`），启动不经过 torch
  - 参数协议有原生指针直通道 **`flyc.from_c_void_p(element_type, ptr)`**
    （PointerJitArg；mori 上游传 Int64 句柄走的就是这条路），DLPack/torch.Tensor
    只是可选适配器
  - torch 的实际地位：import 门（任意变体均可）+ torch.Tensor 参数适配器 +
    可选 autotune。**GPU 路径可以完全 torch-free，零额外下载**

### 0.5.4 API 契约（实跑钉死，每条都走过弯路）

- `@flyc.kernel` 产物**不能 `[grid, block]` 下标启动**（demo 草稿那么写是从未
  跑过的想当然）——必须在 `@flyc.jit` 启动器里调用，返回 KernelLauncher 再
  `.launch(grid=, block=)`，由 `flyc.compile(launcher, *args)` 编译+首启并返回
  CompiledFunction（~5µs 快路径重启，已验证第二次启动同样数据正确）
- 指针参数下标语义：`dst[i]` 是 **load**（解引用），`dst[i] = v` 才是 store
  （`expr/typing.py`: `__getitem__ = (self+off).load()`）
- **手造 DLPack capsule 喂 DLTensorAdaptor 段错误**（含真 deleter 也一样）——
  torch 适配器才是它实测过的路径，别绕 from_c_void_p（诚实负结果）
- `LD_LIBRARY_PATH` 需含 `/opt/rocm/lib`（libamdhip64.so 不在默认加载路径）
- 内核缓存是**内容寻址**：`~/.flydsl/cache/<launcher>/<sha256>.pkl`（1985B，
  只存元数据；code object 在进程内）——与 jit_content_cache 同族模式
- 全阶段 IR 落盘：`FLYDSL_DUMP_IR=1 FLYDSL_DUMP_DIR=<dir>` → 17 阶段
  `00_origin.mlir … 16_llvm_ir.ll, 17_final_isa.s`

## 3. Hardware Matrix

- **flyc.kernel 基础形态：gfx1030 实跑通过（HARDWARE_PASS）**——"理论 arch 无关"
  已升级为验证事实；RDNA2 上无任何 arch 拒绝
- FlyDSL GEMM 主体仍为 gfx950 专属（本次未动）

## 4. Execution Result

`src/flydsl_probe.py`（torch-free 探针）：scale_add 4 blocks×256 threads，
ctypes 直配设备内存 + from_c_void_p 原生指针参数，编译+首启+fast-path 重启
两轮，**1024/1024 位级一致 → PASS**（`results/run_gfx1030.log`）。

ISA 证据（`results/isa/`，FLYDSL_DUMP_IR 产物精选）：
- `scale_add.gfx1030.s`：`.amdgcn_target "amdgcn-amd-amdhsa-unknown-gfx1030"`、
  `.amdhsa_code_object_version 6`、`scale_add`/`scale_add.kd` 符号；LLD 24.0.0 链接
- 编译器细节：`bid*256+tid` 被折叠成单条 `v_lshl_or_b32 v0, s6, 8, v0`——
  编译器证明了 `tid<256` 时 OR==ADD（索引融合指令）
- `scale_add.origin.mlir` / `scale_add.llvm_ir.ll`：管道首末形态对照

复现：`docker exec gfx-m1 bash <repo>/demos/mori/compiler/flydsl_kernel_model/scripts/build_run.sh`
（退出码完整性：probe 汇总 fail 计数 sys.exit；脚本 set -euo pipefail）。
