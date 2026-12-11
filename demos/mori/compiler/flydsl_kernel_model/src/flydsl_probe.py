# flydsl_probe.py — flyc.kernel 基础形态在 gfx1030 上的实跑验证（torch-free 路径）
#
# 上游出处: ROCm/mori @ c5bdc391（@flyc.kernel 形态取自
#   python/mori/ops/gemm_ar/kernels_sdma.py:346；本文件是我们的独立复现）
#
# 历史：flydsl 0.5.4 的 import 需要 torch（jit_argument.py:12），曾经据此把本
# demo 判为 "启动执行被 torch 阻塞"（torch-CUDA 变体驱不动 AMD GPU，解锁似乎要
# ~2GB torch-ROCm wheel）。2026-12-12 源码取证推翻了这个推断：
#   - arch 检测首选 rocm_agent_enumerator/rocminfo（runtime/device.py），不碰 torch
#   - 运行时是自带 ctypes HIP 绑定（runtime/device_runtime/rocm.py → libamdhip64.so）
#   - 参数协议有原生指针直通道：flyc.from_c_void_p(element_type, ptr)（PointerJitArg，
#     mori 上游传 Int64 句柄走的就是这条路）
# torch 的实际地位只剩 import 门 + torch.Tensor 参数适配器。本探针安装着 CUDA
# 变体 torch 但全程不用它碰 GPU——基础形态零下载解锁。
#
# 实测钉死的 0.5.4 API 契约（都走过弯路，记录在此）：
#   - @flyc.kernel 产物不能 [grid, block] 下标启动（demo 草稿那么写是从未跑过的
#     想当然）——必须在 @flyc.jit 启动器里调用，返回 KernelLauncher 再
#     .launch(grid=, block=)，由 flyc.compile(launcher, *args) 编译+首启
#   - 指针参数下标语法：dst[i] 是 load（解引用），dst[i] = v 才是 store
#     （expr/typing.py: __getitem__ = (self+off).load()）
#   - 手造 DLPack capsule 喂 DLTensorAdaptor 会段错误（torch 适配器才是它测过的
#     路径）——别绕 from_c_void_p
#   - 需要 LD_LIBRARY_PATH 含 /opt/rocm/lib（libamdhip64.so 不在默认加载路径）
#   - 全阶段 IR 落盘：FLYDSL_DUMP_IR=1 FLYDSL_DUMP_DIR=<dir>（17 阶段，
#     00_origin.mlir … 17_final_isa.s）
import ctypes
import sys

import flydsl.compiler as flyc
import flydsl.expr as fx
from flydsl.compiler import from_c_void_p

N = 1024
NBYTES = N * 4
SCALE = 2.0

fail = 0


def check(ok, what):
    global fail
    if not ok:
        fail += 1
        print(f"  FAIL: {what}")


hip = ctypes.CDLL("libamdhip64.so")
for fn, args in [("hipMalloc", [ctypes.POINTER(ctypes.c_void_p), ctypes.c_size_t]),
                 ("hipFree", [ctypes.c_void_p]),
                 ("hipMemcpy", [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]),
                 ("hipMemset", [ctypes.c_void_p, ctypes.c_int, ctypes.c_size_t]),
                 ("hipDeviceSynchronize", [])]:
    f = getattr(hip, fn)
    f.argtypes = args
    f.restype = ctypes.c_int

# ---- 设备缓冲（ctypes 直配，不经 torch）----
import numpy as np
d_src = ctypes.c_void_p()
d_dst = ctypes.c_void_p()
check(hip.hipMalloc(ctypes.byref(d_src), NBYTES) == 0, "hipMalloc src")
check(hip.hipMalloc(ctypes.byref(d_dst), NBYTES) == 0, "hipMalloc dst")
h_src = np.arange(N, dtype=np.float32)
check(hip.hipMemcpy(d_src, h_src.ctypes.data_as(ctypes.c_void_p), NBYTES, 1) == 0, "H2D")
check(hip.hipMemset(d_dst, 0, NBYTES) == 0, "memset dst")

# ---- arch 门（ROCm 工具检测，预期 gfx1030/warp32）----
from flydsl.runtime.device import get_rocm_arch, get_warp_size
arch = get_rocm_arch()
print(f"arch: {arch} warp={get_warp_size(arch)}")

# ---- kernel + 启动器（上游编排：jit 启动器内 kernel(...).launch(...)）----
@flyc.kernel(name="scale_add", known_block_size=[256, 1, 1])
def scale_add(dst, src):
    i = fx.block_idx.x * 256 + fx.thread_idx.x
    dst[i] = src[i] * SCALE  # setitem 即 store；src[i] 即 load

@flyc.jit
def launch_scale_add(dst, src):
    scale_add(dst, src).launch(grid=(N // 256, 1, 1), block=(256, 1, 1))

# ---- 编译 + 首启，再走 fast-path 重启（两次都过数据校验）----
compiled = flyc.compile(launch_scale_add, from_c_void_p(fx.Float32, d_dst),
                        from_c_void_p(fx.Float32, d_src))
print("compiled:", type(compiled).__name__)
compiled(from_c_void_p(fx.Float32, d_dst), from_c_void_p(fx.Float32, d_src))
check(hip.hipDeviceSynchronize() == 0, "sync")

h_dst = np.zeros(N, dtype=np.float32)
check(hip.hipMemcpy(h_dst.ctypes.data_as(ctypes.c_void_p), d_dst, NBYTES, 2) == 0, "D2H")
mism = int(np.sum(h_dst != h_src * SCALE))
check(mism == 0, f"result mism={mism}/{N}")
print(f"result: mism={mism}/{N}")

hip.hipFree(d_src)
hip.hipFree(d_dst)
print(f"flydsl_probe: {'PASS' if fail == 0 else 'FAIL'}")
sys.exit(1 if fail else 0)
