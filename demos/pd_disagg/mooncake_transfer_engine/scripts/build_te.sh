#!/bin/bash
# P1 胶水：逐字台账 → hipify-perl（上游 USE_HIP 构建本义）→ 静态库
# 用法: docker exec gfx-m1 bash <仓库>/demos/pd_disagg/mooncake_transfer_engine/scripts/build_te.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
M=/home/zhuo/workspace/src/mooncake
RES="$HERE/results"
BUILD="$HERE/build"
mkdir -p "$RES" "$BUILD/hip"

# ---- 逐字台账（漂移即退出 1）----
{
    echo "== cmp ledger (Mooncake v0.3.9 @ a00f757) =="
    for p in $(find "$HERE/include" -type f | sed "s|$HERE/||"); do
        if [ "$(basename $p)" = "default_config.h" ]; then
            cmp -s "$HERE/$p" "$M/mooncake-common/include/default_config.h" && echo "OK  $p" || echo "DIFF $p"
        else
            cmp -s "$HERE/$p" "$M/mooncake-transfer-engine/$p" && echo "OK  $p" || echo "DIFF $p"
        fi
    done
    for p in $(find "$HERE/src" "$HERE/mooncake-common" -type f | sed "s|$HERE/||"); do
        case "$p" in
            src/pd_sim.cpp) continue ;;  # 本仓库 driver（支线胶水）
            src/*) u="$M/mooncake-transfer-engine/$p";;
            mooncake-common/default_config.cpp) u="$M/mooncake-common/src/default_config.cpp";;
            mooncake-common/default_config.h) u="$M/mooncake-common/include/default_config.h";;
        esac
        cmp -s "$HERE/$p" "$u" && echo "OK  $p" || echo "DIFF $p"
    done
} | tee "$RES/cmp_ledger.txt"
grep -q DIFF "$RES/cmp_ledger.txt" && { echo "verbatim drift detected"; exit 1; } || true

# ---- hipify（上游 hipify_files 的等价动作：verbatim 树保持 CUDA 形态）----
HIPIFY=$(command -v hipify-perl || echo /opt/rocm/bin/hipify-perl)
rm -rf "$BUILD/hip"
mkdir -p "$BUILD/hip/src/common/base" "$BUILD/hip/src/transport/tcp_transport" "$BUILD/hip/src/transport/hip_transport" "$BUILD/hip/src/transport/rdma_transport"
for f in "$HERE"/src/*.cpp "$HERE"/src/common/base/*.cpp "$HERE"/src/transport/transport.cpp \
         "$HERE"/src/transport/tcp_transport/*.cpp "$HERE"/src/transport/hip_transport/*.cpp \
         "$HERE"/src/transport/rdma_transport/*.cpp; do
    case "$f" in *pd_sim.cpp) continue ;; esac   # 本仓库 driver 不参与 hipify/静态库
    rel=${f#"$HERE"/src/}
    "$HIPIFY" "$f" > "$BUILD/hip/src/$rel"
done

# ---- 静态库 ----
CXXFLAGS="-DUSE_TCP -DUSE_HIP -D__HIP_PLATFORM_AMD__ -I $HERE/include -I $BUILD/hip/src -I src -I /usr/local/include -I /usr/include/jsoncpp -O1 -fPIC -std=c++20"
O=""
for f in $(find "$BUILD/hip/src" -name "*.cpp" | grep -v CMakeLists); do
    o="$BUILD/$(echo ${f#"$BUILD"/hip/} | tr / _).o"
    hipcc $CXXFLAGS -c "$f" -o "$o" 2>> "$RES/build.log" || { echo "COMPILE FAIL: $f"; tail -20 "$RES/build.log"; exit 1; }
    O="$O $o"
done
ar rcs "$BUILD/libte.a" $O
echo "libte.a: $(du -h $BUILD/libte.a | cut -f1), objects: $(echo $O | wc -w)"
