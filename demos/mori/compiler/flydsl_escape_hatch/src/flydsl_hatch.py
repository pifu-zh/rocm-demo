# flydsl_hatch.py — flydsl 0.5.4 四级逃生舱梯（模型 demo，非功能 demo）
#
# flydsl 的设计精髓是下钻梯度：表达式系统覆盖 95% 的代码，硬活靠逐级下钻。
# 四级各有独立的可观测证据（输出对 CPU 模型 + ISA 特征指令）：
#   L1  纯 fx 表达式            —— DSL 正形（基线）
#   L2  fx.rocdl 内在穿透        —— ISA 应含 ds_bpermute（fx 没有的波内重排）
#   L3  _mlir 直通 llvm dialect —— ISA 应含 v_brev_b32（我们手写的 inline asm，
#                                  fx 层连 bit-reverse 都没有；MLIR 层手注入）
#   L4  from_c_void_p 原生指针   —— 主机侧手动布局三个逻辑数组于同一分配内，
#                                  DSL 只见三个裸指针（ctypes 算术 DSL 永远不感知）
# 契约记录（走弯路实证）：
#   - fx.rocdl 内在的 res 参数要 MLIR 类型对象：类型工厂 T.i32() 在 kernel 追踪
#     上下文内调用；返回的 OpResult 可直接被 fx 存储收下（隐式 coerce）
#   - ds_bpermute 是整数 op（ds_bpermute_b32），index = 源 lane*4
import ctypes
import sys

import numpy as np
import flydsl.compiler as flyc
import flydsl.expr as fx
import flydsl.expr.rocdl as rocdl
from flydsl.compiler import from_c_void_p
from flydsl._mlir.extras import types as T

hip = ctypes.CDLL("libamdhip64.so")
for fn, args in [("hipMalloc", [ctypes.POINTER(ctypes.c_void_p), ctypes.c_size_t]),
                 ("hipFree", [ctypes.c_void_p]),
                 ("hipMemcpy", [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]),
                 ("hipDeviceSynchronize", [])]:
    f = getattr(hip, fn)
    f.argtypes = args
    f.restype = ctypes.c_int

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


def todev(np_arr):
    d = alloc(np_arr.nbytes)
    assert hip.hipMemcpy(d, np_arr.ctypes.data_as(ctypes.c_void_p), np_arr.nbytes, 1) == 0, "H2D"
    return d


def fetch(d, np_like):
    got = np.zeros_like(np_like)
    assert hip.hipMemcpy(got.ctypes.data_as(ctypes.c_void_p), d, np_like.nbytes, 2) == 0, "D2H"
    return got


# ================= L1: 纯 fx 表达式 =================
N = 1024
h1 = (np.arange(N, dtype=np.float32) + 1.0)
d1s, d1d = todev(h1), alloc(N * 4)


@flyc.kernel(name="l1_pure_fx")
def l1(dst, src):
    i = fx.block_idx.x * 256 + fx.thread_idx.x
    dst[i] = src[i] * 2.0


@flyc.jit
def launch_l1(dst, src):
    l1(dst, src).launch(grid=(N // 256, 1, 1), block=(256, 1, 1))


flyc.compile(launch_l1, from_c_void_p(fx.Float32, d1d), from_c_void_p(fx.Float32, d1s))
assert hip.hipDeviceSynchronize() == 0
g1 = fetch(d1d, h1)
check(np.array_equal(g1, h1 * 2.0), "L1 pure fx")
print("L1 pure fx            :", "PASS" if np.array_equal(g1, h1 * 2.0) else "FAIL")

# ================= L2: fx.rocdl 内在穿透（ds_bpermute 波内重排）=================
NL = 32
h2 = (np.arange(NL, dtype=np.int32) * 16 + 3)
d2s, d2d = todev(h2), alloc(NL * 4)


@flyc.kernel(name="l2_rocdl_intrinsic")
def l2(dst, src):
    lane = fx.thread_idx.x
    v = src[lane]
    out = rocdl.ds_bpermute(T.i32(), (lane ^ 1) * 4, v)   # lane i 收 lane i^1 的值
    dst[lane] = out


@flyc.jit
def launch_l2(dst, src):
    l2(dst, src).launch(grid=(1, 1, 1), block=(NL, 1, 1))


flyc.compile(launch_l2, from_c_void_p(fx.Int32, d2d), from_c_void_p(fx.Int32, d2s))
assert hip.hipDeviceSynchronize() == 0
g2 = fetch(d2d, h2)
w2 = h2.copy()
w2[0::2], w2[1::2] = h2[1::2].copy(), h2[0::2].copy()
check(np.array_equal(g2, w2), "L2 ds_bpermute")
print("L2 fx.rocdl intrinsic :", "PASS" if np.array_equal(g2, w2) else "FAIL")

# ================= L3: _mlir 直通（llvm.inline_asm 手注 v_med3_f32）=================
h3 = ((np.arange(NL, dtype=np.int64) * 2654435761 % 10000).astype(np.int32)).astype(np.float32) / 16.0
d3s, d3d = todev(h3), alloc(NL * 4)


@flyc.kernel(name="l3_mlir_inline_asm")
def l3(dst, src):
    from flydsl._mlir.dialects import llvm
    from flydsl.expr.typing import as_ir_value
    lane = fx.thread_idx.x
    v = src[lane]
    v_ir = as_ir_value(v)
    v2_ir = as_ir_value(v * 0.5)
    v3_ir = as_ir_value(v * 1.5)
    # fx 层没有 median-of-3；在 MLIR 层手注 raw ISA（gfx1030: v_med3_f32）
    op = llvm.InlineAsmOp(
        res=T.f32(),
        operands_=[v_ir, v2_ir, v3_ir],
        asm_string="v_med3_f32 $0, $1, $2, $3;",
        constraints="=v,v,v,v",
    )
    dst[lane] = op.result


@flyc.jit
def launch_l3(dst, src):
    l3(dst, src).launch(grid=(1, 1, 1), block=(NL, 1, 1))


try:
    flyc.compile(launch_l3, from_c_void_p(fx.Float32, d3d), from_c_void_p(fx.Float32, d3s))
    assert hip.hipDeviceSynchronize() == 0
    g3 = fetch(d3d, h3)
    trip = np.stack([h3, h3 * 0.5, h3 * 1.5])
    w3 = np.sort(trip, axis=0)[1]          # median of three (no averaging)
    ok3 = np.array_equal(g3, w3)
    check(ok3, "L3 inline asm med3")
    print("L3 _mlir inline asm   :", "PASS" if ok3 else f"FAIL got={g3[:4]} want={w3[:4]}")
except Exception as e:
    print("L3 _mlir inline asm   : FAILED to build:", type(e).__name__, str(e)[:150])
    fail += 1

# ================= L4: from_c_void_p 原生指针（主机侧手动布局）=================
# 一块设备分配切成 3 个逻辑数组（偏移 0 / 64KB / 128KB），DSL 只见三个裸指针
SLAB, OFF = 1024, 64 * 1024
h4a = (np.arange(SLAB, dtype=np.float32) + 1.0)
h4b = (np.arange(SLAB, dtype=np.float32) + 2.0)
h4c = (np.arange(SLAB, dtype=np.float32) + 3.0)
slab = alloc(OFF * 2 + SLAB * 4)
for host, off in ((h4a, 0), (h4b, OFF), (h4c, OFF * 2)):
    assert hip.hipMemcpy(ctypes.c_void_p(slab.value + off),
                         host.ctypes.data_as(ctypes.c_void_p), SLAB * 4, 1) == 0
p_a = ctypes.c_void_p(slab.value + 0)
p_b = ctypes.c_void_p(slab.value + OFF)
p_c = ctypes.c_void_p(slab.value + OFF * 2)


@flyc.kernel(name="l4_raw_ptrs")
def l4(d1, d2, d3):
    i = fx.block_idx.x * 256 + fx.thread_idx.x
    d1[i] = d1[i] * 2.0
    d2[i] = d2[i] * 3.0
    d3[i] = d3[i] * 4.0


@flyc.jit
def launch_l4(a, b, c):
    l4(a, b, c).launch(grid=(SLAB // 256, 1, 1), block=(256, 1, 1))


flyc.compile(launch_l4,
             from_c_void_p(fx.Float32, p_a),
             from_c_void_p(fx.Float32, p_b),
             from_c_void_p(fx.Float32, p_c))
assert hip.hipDeviceSynchronize() == 0
g4 = np.zeros((3, SLAB), dtype=np.float32)
for idx, off in ((0, 0), (1, OFF), (2, OFF * 2)):
    assert hip.hipMemcpy(g4[idx].ctypes.data_as(ctypes.c_void_p),
                         ctypes.c_void_p(slab.value + off), SLAB * 4, 2) == 0
ok4 = (np.array_equal(g4[0], h4a * 2.0) and np.array_equal(g4[1], h4b * 3.0)
       and np.array_equal(g4[2], h4c * 4.0))
check(ok4, "L4 raw ptr manual layout")
print("L4 from_c_void_p slab :", "PASS" if ok4 else "FAIL")

for p in (d1s, d1d, d2s, d2d, d3s, d3d, slab):
    hip.hipFree(p)

print(f"flydsl_hatch: {'PASS' if fail == 0 else 'FAIL'}")
sys.exit(1 if fail else 0)
