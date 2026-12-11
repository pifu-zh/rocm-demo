#!/bin/bash
# 构建 + 运行部分排空值曲线实验 + 逐内核 ISA 取证（gfx-m1 容器内）
# 用法: docker exec gfx-m1 bash <仓库>/demos/emulation/lds_partial_drain/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
RES="$HERE/results"
mkdir -p "$RES/isa"

HIPCC=${HIPCC:-hipcc}
WAVEFLAG=""
if $HIPCC -x hip --offload-arch=gfx1030 -mno-wavefrontsize64 --version >/dev/null 2>&1; then
    WAVEFLAG="-mno-wavefrontsize64"   # 实验 kernel 是 1 wave32/wg 设计
fi

$HIPCC -x hip --offload-arch=gfx1030 -O3 $WAVEFLAG "$HERE/src/lds_partial_drain.hip" \
    -o "$HERE/lds_partial_drain" 2>&1 | tee "$RES/build.log"
"$HERE/lds_partial_drain" | tee "$RES/run_gfx1030.log"

# ---- 逐内核 ISA 取证：等待结构 + VGPR + 每波 tile 指令数 ----
BUNDLER=$(command -v clang-offload-bundler || echo /opt/rocm/lib/llvm/bin/clang-offload-bundler)
OBJDUMP=$(command -v llvm-objdump || echo /opt/rocm/lib/llvm/bin/llvm-objdump)
$HIPCC -x hip --offload-arch=gfx1030 -O3 $WAVEFLAG --cuda-device-only \
    "$HERE/src/lds_partial_drain.hip" -o "$RES/isa/dev.co" >> "$RES/build.log" 2>&1
"$BUNDLER" --type=o --input="$RES/isa/dev.co" --output="$RES/isa/gfx1030.co" \
    --targets=hipv4-amdgcn-amd-amdhsa--gfx1030 --unbundle >> "$RES/build.log" 2>&1
"$OBJDUMP" -d --triple=amdgcn-amd-amdhsa "$RES/isa/gfx1030.co" > "$RES/isa/full.s"

python3 - "$RES/isa" <<'PY' | tee "$RES/isa/wait_structure.txt"
import re, sys
text = open(sys.argv[1] + "/full.s", errors="ignore").read()
label = {"_Z8k_serialPKfPfii": "serial",
         "_Z6k_pipeILi2EEvPKfPfii": "pipe FD (src vmcnt(0))",
         "_Z6k_pipeILi1EEvPKfPfii": "pipe PD (src vmcnt(1))",
         "_Z6k_pipeILi0EEvPKfPfii": "pipe NW (src: no wait)"}
funcs = re.split(r"\n(?=[0-9a-f]+ <)", text)
for f in funcs:
    m = re.match(r"[0-9a-f]+ <([^>]+)>", f)
    if not m:
        continue
    name = m.group(1)
    if name not in label:
        continue
    waits = [w.strip() for w in re.findall(r"s_waitcnt ([a-z_()0-9]+)", f)]
    loads = len(re.findall(r"buffer_load_dword[^\n]*lds", f))
    ds = len(re.findall(r"\tds_[a-z_]+", f))
    vmax = max([int(x) for x in re.findall(r"\bv(\d+)", f)] or [0])
    print(f"{label[name]}")
    print(f"  s_waitcnt per kernel body: {waits}")
    print(f"  buffer_load..lds: {loads}  ds_ops: {ds}  max VGPR: v{vmax}")
PY
echo "ISA evidence: $RES/isa/"
