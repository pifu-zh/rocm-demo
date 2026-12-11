#!/bin/bash
# 构建/运行四级逃生舱梯 + 逐级 ISA 特征指令取证（gfx-m1 容器内）
# 用法: docker exec gfx-m1 bash <仓库>/demos/mori/compiler/flydsl_escape_hatch/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
RES="$HERE/results"
mkdir -p "$RES/isa"

export LD_LIBRARY_PATH=/opt/rocm/lib:${LD_LIBRARY_PATH:-}
rm -rf /root/.flydsl/cache
DUMP="$RES/isa/dump"
rm -rf "$DUMP"
export FLYDSL_DUMP_IR=1 FLYDSL_DUMP_DIR="$DUMP"

python3 -u "$HERE/src/flydsl_hatch.py" 2>&1 | tee "$RES/run_gfx1030.log"

# 每级的 ISA 证据：L2 应含 ds_bpermute，L3 应含手注的 v_med3_f32
{
    echo "L2 l2_rocdl_intrinsic ISA evidence:"
    grep -c "ds_bpermute" "$DUMP"/l2_rocdl_intrinsic/17_final_isa.s || true
    echo "L3 l3_mlir_inline_asm ISA evidence (hand-injected asm):"
    grep -A1 -B1 "v_med3_f32" "$DUMP"/l3_mlir_inline_asm/17_final_isa.s || true
    cp "$DUMP/l2_rocdl_intrinsic/17_final_isa.s" "$RES/isa/l2.gfx1030.s"
    cp "$DUMP/l3_mlir_inline_asm/17_final_isa.s" "$RES/isa/l3.gfx1030.s"
    rm -rf "$DUMP"
} 2>&1 | tee "$RES/isa/evidence.txt"
