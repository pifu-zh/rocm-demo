# flydsl_cfg_disc.py — flydsl 编译期配置纪律（模型 demo，非功能 demo）
#
# mori 分桶 JIT 与 known_block_size 背后的纪律：配置值在**追踪时**就定死，
# 编译产物按配置值分裂成不同特化（各自的 ISA 形态与缓存条目）。三个可观测面：
#   1. const_expr 编译期分支：FLAG=True/False 同源码两编译——False 变体里
#      那段代码不存在（ISA 指令数差异 + 输出各自对 CPU 模型位级一致）
#   2. known_block_size 特化：同一 kernel 体按 BLOCK=256/64 两编译——
#      索引算术的移位常数 8 vs 6 直接出现在 ISA 里（v_lshl_or_b32）
#   3. 内容寻址缓存：同一 launcher 二次 compile 命中缓存（秒级→毫秒级），
#      不同配置 → 不同缓存条目（~/.flydsl/cache/<launcher>/<sha256>.pkl）
import ctypes
import os
import sys
import time

import numpy as np
import flydsl.compiler as flyc
import flydsl.expr as fx
from flydsl.expr import const_expr
from flydsl.compiler import from_c_void_p

hip = ctypes.CDLL("libamdhip64.so")
for fn, args in [("hipMalloc", [ctypes.POINTER(ctypes.c_void_p), ctypes.c_size_t]),
                 ("hipMemcpy", [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]),
                 ("hipDeviceSynchronize", [])]:
    f = getattr(hip, fn)
    f.argtypes = args
    f.restype = ctypes.c_int

N = 1024
fail = 0


def check(ok, what):
    global fail
    if not ok:
        fail += 1
        print(f"  FAIL: {what}")


def alloc(nbytes):
    p = ctypes.c_void_p()
    assert hip.hipMalloc(ctypes.byref(p), nbytes) == 0, "hipMalloc"
    return p


h = (np.arange(N, dtype=np.float32) + 1.0)
d_src, d_dst = alloc(N * 4), alloc(N * 4)
assert hip.hipMemcpy(d_src, h.ctypes.data_as(ctypes.c_void_p), N * 4, 1) == 0


def make_cfg(kernel_name, launcher_name, flag, block):
    # flag / block 是普通 Python 值：追踪时定死 → 编译产物按它们分裂特化
    @flyc.kernel(name=kernel_name)
    def cfgk(dst, src):
        i = fx.block_idx.x * block + fx.thread_idx.x   # block 编译期已知
        v = src[i]
        if const_expr(flag):                            # 编译期分支
            v = v * 2.0 + 1.0
        dst[i] = v

    @flyc.jit
    def launcher(dst, src):
        cfgk(dst, src).launch(grid=(N // block, 1, 1), block=(block, 1, 1))

    launcher.__name__ = launcher_name
    return launcher


def compile_and_fetch(launcher, label):
    t0 = time.perf_counter()
    flyc.compile(launcher, from_c_void_p(fx.Float32, d_dst), from_c_void_p(fx.Float32, d_src))
    dt = time.perf_counter() - t0
    assert hip.hipDeviceSynchronize() == 0
    got = np.zeros(N, dtype=np.float32)
    assert hip.hipMemcpy(got.ctypes.data_as(ctypes.c_void_p), d_dst, N * 4, 2) == 0
    print(f"  {label:24} compile {dt * 1e3:7.1f} ms")
    return got, dt


CACHE = os.path.expanduser("~/.flydsl/cache")

# ---- 1+2: 三配置特化 ----
l_true = make_cfg("cfg_flag_on_b256", "l_flag_on_b256", True, 256)
l_false = make_cfg("cfg_flag_off_b256", "l_flag_off_b256", False, 256)
l_b64 = make_cfg("cfg_flag_on_b64", "l_flag_on_b64", True, 64)

print("=== specializations ===")
g_true, _ = compile_and_fetch(l_true, "flag=True block=256")
w_true = h * 2.0 + 1.0
check(np.array_equal(g_true, w_true), "flag=True output")
g_false, _ = compile_and_fetch(l_false, "flag=False block=256")
w_false = h.copy()   # 乘法也在 const_expr 分支内：False 特化 = 恒等拷贝
check(np.array_equal(g_false, w_false), "flag=False output (identity copy)")
g_b64, _ = compile_and_fetch(l_b64, "flag=True block=64")
check(np.array_equal(g_b64, w_true), "block=64 output (same math)")

# ---- 3: 内容寻址缓存命中 ----
print("=== cache hits ===")
g_hit, dt_hit = compile_and_fetch(l_true, "flag=True block=256 (hit)")
cache_entries = sum(len(files) for _, _, files in os.walk(CACHE)) if os.path.isdir(CACHE) else 0
print(f"  cache entries: {cache_entries} (expect >=3 distinct launcher keys)")
check(dt_hit < 0.5, f"cache hit compile not fast: {dt_hit:.3f}s")
check(np.array_equal(g_hit, w_true), "cache-hit output identical")

print(f"flydsl_cfg_disc: {'PASS' if fail == 0 else 'FAIL'}")
sys.exit(1 if fail else 0)
