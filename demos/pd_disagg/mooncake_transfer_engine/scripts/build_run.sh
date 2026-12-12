#!/bin/bash
# P1 全流程：台账 → hipify 构建 libte.a → 链接 pd_sim → 双进程实跑
# 用法: docker exec gfx-m1 bash <仓库>/demos/pd_disagg/mooncake_transfer_engine/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)

bash "$HERE/scripts/build_te.sh"

HIPCC=${HIPCC:-hipcc}
$HIPCC -DUSE_TCP -DUSE_HIP -D__HIP_PLATFORM_AMD__ -I "$HERE/include" \
    -I /usr/local/include -I /usr/include/jsoncpp -O1 -std=c++20 \
    "$HERE/src/pd_sim.cpp" -L "$HERE/build" -lte \
    -lglog -ljsoncpp -lnuma -libverbs -lpthread -o "$HERE/pd_sim" 2>&1 | tee "$HERE/results/link.log"

timeout 180 "$HERE/pd_sim" 2>/dev/null | tee "$HERE/results/run_gfx1030.log"
