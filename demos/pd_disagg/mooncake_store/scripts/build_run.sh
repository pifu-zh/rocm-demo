#!/bin/bash
# P2 胶水：cmp 台账 → g++ 编译 allocator 家族 → 链接 store_probe → 实跑
# 用法: docker exec gfx-m1 bash <仓库>/demos/pd_disagg/mooncake_store/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
M=/home/zhuo/workspace/src/mooncake
RES="$HERE/results"
mkdir -p "$RES" "$HERE/build_store"

# ---- 逐字台账（漂移即退出 1；胶水排除项：driver + metrics 链头网外文件）----
{
    echo "== cmp ledger (Mooncake v0.3.9 @ a00f757) =="
    for p in $(find "$HERE/include" "$HERE/src" -type f | sed "s|$HERE/||"); do
        case "$p" in
            src/store_probe.cpp) continue ;;  # 本仓库 driver（支线胶水）
        esac
        cmp -s "$HERE/$p" "$M/mooncake-store/$p" && echo "OK  $p" || echo "DIFF $p"
    done
} | tee "$RES/cmp_ledger.txt"
grep -q DIFF "$RES/cmp_ledger.txt" && { echo "verbatim drift detected"; exit 1; } || true

# ---- allocator 家族编译（纯宿主代码，上游用 gcc；clang 有 fmt consteval bug）----
CXXFLAGS="-I $HERE/include -I $HERE/include/cachelib_memory_allocator \
-I $HERE/include/cachelib_memory_allocator/include -I $HERE/include/cachelib_memory_allocator/fake_include \
-I /usr/local/include -I /usr/include/jsoncpp -O1 -fPIC -std=c++20"
for f in "$HERE"/src/cachelib_memory_allocator/*.cpp "$HERE"/src/offset_allocator.cpp; do
    o="$HERE/build_store/$(basename "${f%.cpp}").o"
    g++ $CXXFLAGS -c "$f" -o "$o" 2>> "$RES/build.log" || { echo "COMPILE FAIL: $f"; tail -15 "$RES/build.log"; exit 1; }
done
ar rcs "$HERE/build_store/libstore_alloc.a" "$HERE"/build_store/*.o

# ---- driver ----
g++ $CXXFLAGS "$HERE/src/store_probe.cpp" -L "$HERE/build_store" -lstore_alloc \
    -lglog -lpthread -o "$HERE/store_probe" 2>&1 | tee "$RES/link.log"
timeout 120 "$HERE/store_probe" 2>/dev/null | tee "$RES/run.log"
