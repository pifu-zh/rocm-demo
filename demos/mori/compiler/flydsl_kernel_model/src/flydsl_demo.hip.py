# flydsl_demo.py — FlyDSL 编程模型与代码生成复现（§2 "FlyDSL 的编程模型与代码生成"）
#
# 【2026-12-12 状态】本文件是阻塞期的 torch 路草稿，从未执行成功；其中的
# `kernel[grid, block]` 下标启动形式在 flydsl 0.5.4 里并不存在。验证过的实跑
# 版本是 src/flydsl_probe.py（torch-free，HARDWARE_PASS），API 契约以其注释为准。
#
# 上游出处: ROCm/mori @ c5bdc391
#   - python/mori/ops/gemm_ar/kernels_sdma.py:346 @flyc.kernel(name=..., known_block_size=...)
#     Python 函数 → GPU kernel；fx 表达式系统 + const_expr 编译期分支
#   - kernels_sdma.py:82-91 flydsl.compiler/flydsl.expr/flydsl._mlir 导入（MLIR-based
#     代码生成栈）；:146 fx.rocdl.ds_bpermute（ROCDL 内在穿透）
#   - python/mori/cco/device/flydsl/buffer.py（buffer_load/store + 缓存策略）
#   - op 层: GemmArOp._compiled(m) 按 (N,K,M bucket) 分桶 JIT
#
# 本 demo 用容器内安装的 flydsl 0.5.4（PyPI cp312 wheel 实测可装）写最小 flyc.kernel:
# 向量 scale+add，编译（观察 flyc 的代码生成产物）并在 gfx1030 上启动验证。
# MORI-FUSED 的 GEMM 主体（8-wave fp8 schedule）是 gfx950 专属，本机无法执行——
# 只演示 DSL 编程模型本身（如实标注）。
#
# 已知阻塞（实测）: flydsl 0.5.4 的 compiler 模块 import 需 torch
# （jit_argument.py: import torch——PointerJitArg/_LayoutPlan 用 torch tensor 元数据）；
# 容器内已装 torch（CPU/CUDA 变体经 aliyun 镜像），启动是否走通取决于 flydsl 的
# 设备句柄获取方式（需实测——本 demo 即该实验）。
import sys

import flydsl
print("flydsl", flydsl.__version__)

import flydsl.compiler as flyc
import flydsl.expr as fx
import flydsl.expr.gpu as fgpu

@flyc.kernel(name="demo_scale_add", known_block_size=[256, 1, 1])
def scale_add_kernel(dst, src, n, scale: fx.const_expr):
    tid = fx.thread_idx.x
    if tid < n:
        v = fx.Float32(0)
        # 读 src[tid]*scale 写 dst[tid]（fx 表达式形态——具体 load/store API
        # 按 0.5.4 实测适配；mori 用 buffer_load/store 封装）
        v = src[tid] * scale
        dst[tid] = v

def main():
    import torch
    print("torch", torch.__version__)
    n = 1024
    src = torch.arange(n, dtype=torch.float32, device="cuda")
    dst = torch.zeros(n, dtype=torch.float32, device="cuda")
    scale = 2.0
    scale_add_kernel[1, 256](dst, src, n, scale)
    torch.cuda.synchronize()
    got = dst.cpu()
    mism = sum(1 for i in range(n) if got[i] != float(i) * scale)
    print(f"flydsl kernel run: mism={mism}/{n} (expect src*scale={scale}) -> {'PASS' if mism == 0 else 'FAIL'}")
    return 0 if mism == 0 else 1

if __name__ == "__main__":
    sys.exit(main())
