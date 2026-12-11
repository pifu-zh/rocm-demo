#!/bin/bash
# 构建/运行编译期配置纪律 demo + 特化 ISA 证据取证（gfx-m1 容器内）
# 用法: docker exec gfx-m1 bash <仓库>/demos/mori/compiler/flydsl_cfg_discipline/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
RES="$HERE/results"
mkdir -p "$RES/isa"

export LD_LIBRARY_PATH=/opt/rocm/lib:${LD_LIBRARY_PATH:-}
rm -rf /root/.flydsl/cache
DUMP="$RES/isa/dump"
rm -rf "$DUMP"
export FLYDSL_DUMP_IR=1 FLYDSL_DUMP_DIR="$DUMP"

python3 -u "$HERE/src/flydsl_cfg_disc.py" 2>&1 | tee "$RES/run_gfx1030.log"

# 特化 ISA 证据：
#   flag on/off —— 指令数差异（off 是恒等拷贝，on 多 mul+add）
#   block 256/64 —— 索引算术移位常数 8 vs 6（v_lshl_or_b32）
{
    echo "== specialization ISA deltas =="
    for k in cfg_flag_on_b256 cfg_flag_off_b256 cfg_flag_on_b64; do
        f="$DUMP/$k/17_final_isa.s"
        echo "$k: lines=$(wc -l < "$f")  shift-const=$(grep -oE 'v_lshl_or_b32 v[0-9]+, s[0-9]+, [0-9]+' "$f" | head -1)"
    done
    cp "$DUMP"/cfg_flag_on_b256/17_final_isa.s "$RES/isa/cfg_flag_on_b256.gfx1030.s"
    cp "$DUMP"/cfg_flag_off_b256/17_final_isa.s "$RES/isa/cfg_flag_off_b256.gfx1030.s"
    cp "$DUMP"/cfg_flag_on_b64/17_final_isa.s "$RES/isa/cfg_flag_on_b64.gfx1030.s"
    rm -rf "$DUMP"
} 2>&1 | tee "$RES/isa/evidence.txt"
