#!/bin/bash
# 构建 + 运行融合 GEMM 单卡 rank 仿真（gfx-m1 容器内）
# 用法: docker exec gfx-m1 bash <仓库>/demos/emulation/fused_gemm_rank_sim/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
RES="$HERE/results"
mkdir -p "$RES"

HIPCC=${HIPCC:-hipcc}
$HIPCC -x hip --offload-arch=gfx1030 -O3 "$HERE/src/fused_gemm_rank_sim.hip" \
    -o "$HERE/fused_gemm_rank_sim" 2>&1 | tee "$RES/build.log"
"$HERE/fused_gemm_rank_sim" | tee "$RES/run_gfx1030.log"
