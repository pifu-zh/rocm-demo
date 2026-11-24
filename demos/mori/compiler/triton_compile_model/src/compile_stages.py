# compile_stages.py — Triton 编译模型观察: 逐阶段导出 TTIR/TTGIR/LLIR/ISA
# 上游对应: mori 的 shmem bitcode 即为 Triton extern 库（core.py:99-171, cov=5）；
# 本脚本用 Triton 官方 compile API 对 gfx1030 走全流水线并保存全部中间产物
# （目标 §2: "能够展示编译过程时，必须保留关键中间产物"）。
import sys, os
import triton
import triton.language as tl
from triton.backends.compiler import GPUTarget

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from kernel import add_kernel

out_dir = sys.argv[1] if len(sys.argv) > 1 else "results/ir"
os.makedirs(out_dir, exist_ok=True)

# 手动驱动编译管线（等价于 JIT 的内部流程），目标: hip/gfx1030/warp32
src = triton.compiler.ASTSource(
    fn=add_kernel,
    signature={"x_ptr": "*fp32", "y_ptr": "*fp32", "o_ptr": "*fp32", "n": "i32"},
    constexprs={"BLOCK": 1024},
)
target = GPUTarget("hip", "gfx1030", 32)
compiled = triton.compile(src, target=target)

# 逐阶段产物（compiled.asm dict: ttir/ttgir/llir/amdgcn/hsaco...）
stages = {
    "ttir": "Triton IR（层级无关）",
    "ttgir": "Triton-GPU IR（coalesce/layout）",
    "llir": "LLVM IR（AMDGPU 后端前）",
    "amdgcn": "GCN ISA（汇编）",
}
for key, desc in stages.items():
    data = compiled.asm.get(key)
    if data:
        path = os.path.join(out_dir, f"add_kernel.{key}")
        open(path, "w").write(data if isinstance(data, str) else data.decode())
        print(f"{key:8s} -> {path}  ({desc}, {len(data)} bytes)")
    else:
        print(f"{key:8s} -> MISSING")

hsaco = compiled.asm.get("hsaco") or compiled.asm.get("cubin")
if hsaco:
    path = os.path.join(out_dir, "add_kernel.hsaco")
    open(path, "wb").write(hsaco)
    print(f"hsaco   -> {path} ({len(hsaco)} bytes)")
else:
    print("hsaco -> MISSING")
    sys.exit(2)

# kernel 名（hipModuleGetFunction 用）
print("kernel_name:", compiled.name)
open(os.path.join(out_dir, "kernel_name.txt"), "w").write(compiled.name)
