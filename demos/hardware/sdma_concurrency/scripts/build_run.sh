#!/bin/bash
# 2b SDMA 并发实验：构建 + 双引擎并发实测
# 用法: docker exec gfx-m1 bash <仓库>/demos/hardware/sdma_concurrency/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
RES="$HERE/results"
mkdir -p "$RES"

HIPCC=${HIPCC:-hipcc}
$HIPCC -O2 --offload-arch=gfx1030 "$HERE/src/sdma_concurrency.hip" -o "$HERE/sdma_concurrency" \
    -lhsakmt -ldrm -ldrm_amdgpu -lnuma -lpthread 2>&1 | tee "$RES/build.log"

# 纪律：独占 GPU 运行（SDMA 机器状态敏感——mori sdma 线的既有教训）
timeout 200 "$HERE/sdma_concurrency" 2>/dev/null | tee "$RES/run_gfx1030.log"
