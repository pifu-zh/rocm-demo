#!/bin/bash
# pd_mini（小型 PD 分离库）构建 + 双进程端到端验证
# 用法: docker exec gfx-m1 bash <仓库>/demos/pd_disagg/pd_mini/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
TE=/home/zhuo/workspace/src/rocm-demo/demos/pd_disagg/mooncake_transfer_engine
RES="$HERE/results"
mkdir -p "$RES" "$HERE/build"

# 前置：P1 的 libte.a 必须已构建（transfer-engine 逐字闭包的产物）
[ -f "$TE/build/libte.a" ] || bash "$TE/scripts/build_te.sh"

INC="-I $HERE/include -I $TE/include -I $TE/include/cachelib_memory_allocator \
-I $TE/include/cachelib_memory_allocator/fake_include -I $TE/mooncake-common \
-I /usr/local/include -I /usr/include/jsoncpp"

# hipcc 对 .o/.a 输入有解析 quirk——库源与 driver 单次调用合并编译，
# 传输引擎闭包经 -L -lte 引入（P1 产物）
HIPCC=${HIPCC:-hipcc}
$HIPCC -w -DYLT_ENABLE_IBV $INC -O1 -std=c++20 \
    "$HERE/src/pd_sim_demo.cpp" "$HERE/src/pd_channel.cpp" \
    -L "$TE/build" -lte \
    -lglog -ljsoncpp -lnuma -libverbs -lpthread -o "$HERE/pd_sim_demo" 2>&1 | tee "$RES/build.log"

timeout 120 "$HERE/pd_sim_demo" 2>/dev/null | tee "$RES/run_gfx1030.log"
