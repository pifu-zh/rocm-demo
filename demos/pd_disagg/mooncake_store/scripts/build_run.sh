#!/bin/bash
# mooncake_store 全流程：cmp 台账 → allocator 家族 → P2/P3/P4 probes → RPC 服务面
# 用法: docker exec gfx-m1 bash <仓库>/demos/pd_disagg/mooncake_store/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
M=/home/zhuo/workspace/src/mooncake
RES="$HERE/results"
mkdir -p "$RES" "$HERE/build_store"

# ---- 逐字台账（漂移即退出 1）----
# 胶水排除：本仓库 driver×3 + HA 占位 stub + version.h（CMake 模板 substitute）
{
    echo "== cmp ledger (Mooncake v0.3.9 @ a00f757) =="
    for p in $(find "$HERE/include" "$HERE/src" -type f | sed "s|$HERE/||"); do
        case "$p" in
            src/store_probe.cpp|src/store_master_probe.cpp|src/pd_rpc_client.cpp|src/ha_glue_stub.cpp|include/version.h)
                continue ;;
        esac
        cmp -s "$HERE/$p" "$M/mooncake-store/$p" && echo "OK  $p" || echo "DIFF $p"
    done
} | tee "$RES/cmp_ledger.txt"
grep -q DIFF "$RES/cmp_ledger.txt" && { echo "verbatim drift detected"; exit 1; } || true

# ---- 编译旗标（allocator/host 件用 g++=上游工具链；RPC 面带 ylt IBV）----
INC="-I $HERE/include -I $HERE/mooncake-common -I $HERE/include/cachelib_memory_allocator \
-I $HERE/include/cachelib_memory_allocator/include -I $HERE/include/cachelib_memory_allocator/fake_include \
-I /usr/local/include -I /usr/include/jsoncpp"
CXXFLAGS_HOST="$INC -O1 -fPIC -std=c++20"
DEFS="-DUSE_TCP -DUSE_HIP -D__HIP_PLATFORM_AMD__ -DYLT_ENABLE_IBV"

# ---- P2: allocator 家族 ----
for f in "$HERE"/src/cachelib_memory_allocator/*.cpp "$HERE"/src/offset_allocator.cpp; do
    o="$HERE/build_store/$(basename "${f%.cpp}").o"
    g++ $CXXFLAGS_HOST -c "$f" -o "$o" 2>> "$RES/build.log" || { echo "COMPILE FAIL: $f"; tail -15 "$RES/build.log"; exit 1; }
done
rm -f "$HERE"/build_store/libstore_alloc.a
ar rcs "$HERE/build_store/libstore_alloc.a" "$HERE"/build_store/AllocationClass.o \
    "$HERE"/build_store/MemoryAllocator.o "$HERE"/build_store/MemoryPool.o \
    "$HERE"/build_store/MemoryPoolManager.o "$HERE"/build_store/Slab.o \
    "$HERE"/build_store/SlabAllocator.o "$HERE"/build_store/offset_allocator.o

# ---- P2 driver ----
g++ $CXXFLAGS_HOST "$HERE/src/store_probe.cpp" -L "$HERE/build_store" -lstore_alloc \
    -lglog -lpthread -o "$HERE/store_probe" 2>> "$RES/build.log"
timeout 120 "$HERE/store_probe" 2>/dev/null | tee "$RES/run.log"

# ---- P3: MasterService 对象寻址 probe ----
g++ $CXXFLAGS_HOST -c "$HERE/src/allocator.cpp" -o "$HERE/build_store/allocator.o" 2>> "$RES/build.log"
g++ $CXXFLAGS_HOST -c "$HERE/src/master_service.cpp" -o "$HERE/build_store/master_service.o" 2>> "$RES/build.log"
g++ $CXXFLAGS_HOST -c "$HERE/src/master_metric_manager.cpp" -o "$HERE/build_store/master_metric_manager.o" 2>> "$RES/build.log"
g++ $CXXFLAGS_HOST -c "$HERE/src/segment.cpp" -o "$HERE/build_store/segment.o" 2>> "$RES/build.log"
g++ $CXXFLAGS_HOST -c "$HERE/src/task_manager.cpp" -o "$HERE/build_store/task_manager.o" 2>> "$RES/build.log"
g++ $CXXFLAGS_HOST -c "$HERE/src/utils.cpp" -o "$HERE/build_store/utils.o" 2>> "$RES/build.log"
g++ $CXXFLAGS_HOST -c "$HERE/src/types.cpp" -o "$HERE/build_store/types.o" 2>> "$RES/build.log"
g++ $CXXFLAGS_HOST "$HERE/src/store_master_probe.cpp" "$HERE/build_store/allocator.o" \
    "$HERE/build_store/master_service.o" "$HERE/build_store/master_metric_manager.o" \
    "$HERE/build_store/segment.o" "$HERE/build_store/task_manager.o" \
    "$HERE/build_store/utils.o" "$HERE/build_store/types.o" \
    -L "$HERE/build_store" -lstore_alloc -lglog -ljsoncpp -lpthread \
    -o "$HERE/store_master_probe" 2>> "$RES/build.log"
timeout 60 "$HERE/store_master_probe" 2>/dev/null | tee "$RES/run_master.log"

# ---- P4: RPC 服务面 ----
# 依赖构建旗标（上游 USE_HIP 机制 = hipify-perl；master 走此路径的 host 件不需要）
g++ -w -DYLT_ENABLE_IBV $INC -O1 -fPIC -std=c++20 -c "$HERE"/mooncake-common/default_config.cpp \
    -o "$HERE/build_store/default_config.o" 2>> "$RES/build.log"
g++ -w $DEFS $INC -O1 -fPIC -std=c++20 -c "$HERE/src/rpc_service.cpp" -o "$HERE/build_store/rpc_service.o" 2>> "$RES/build.log"
g++ -w $DEFS $INC -O1 -fPIC -std=c++20 -c "$HERE/src/master_client.cpp" -o "$HERE/build_store/master_client.o" 2>> "$RES/build.log"
g++ -w $DEFS $INC -O1 -fPIC -std=c++20 -c "$HERE/src/http_metadata_server.cpp" -o "$HERE/build_store/http_metadata_server.o" 2>> "$RES/build.log"
g++ -w -DYLT_ENABLE_IBV $INC -O1 -fPIC -std=c++20 -c "$HERE/src/master.cpp" -o "$HERE/build_store/master.o" 2>> "$RES/build.log"
g++ -w $INC -O1 -fPIC -std=c++20 -c "$HERE/src/ha_glue_stub.cpp" -o "$HERE/build_store/ha_glue_stub.o" 2>> "$RES/build.log"

# 客户端 probe（MasterClient = coro_rpc 客户端）
g++ -w $DEFS $INC -O1 -std=c++20 "$HERE/src/pd_rpc_client.cpp" \
    "$HERE/build_store/master_client.o" "$HERE/build_store/types.o" "$HERE/build_store/utils.o" \
    "$HERE/build_store/libstore_alloc.a" -lglog -ljsoncpp -libverbs -lpthread -o "$HERE/pd_rpc_client" 2>> "$RES/build.log"

# master 守护进程（master.cpp verbatim = 上游 main；HA 分支符号以 stub 占位）
g++ -w $DEFS $INC -O1 -std=c++20 $HERE/build_store/master.o $HERE/build_store/default_config.o \
    $HERE/build_store/http_metadata_server.o $HERE/build_store/ha_glue_stub.o \
    $HERE/build_store/rpc_service.o $HERE/build_store/allocator.o $HERE/build_store/master_service.o \
    $HERE/build_store/master_metric_manager.o $HERE/build_store/segment.o $HERE/build_store/task_manager.o \
    $HERE/build_store/utils.o $HERE/build_store/types.o $HERE/build_store/libstore_alloc.a \
    -lgflags -lglog -ljsoncpp -lyaml-cpp -lnuma -libverbs -lpthread \
    -o "$HERE/mooncake_master" 2>> "$RES/build.log"

"$HERE/mooncake_master" --rpc_port 50051 > "$RES/master_daemon.log" 2>&1 &
MPID=$!
sleep 2
timeout 60 "$HERE/pd_rpc_client" 2>/dev/null | grep -vE "TRACE|INFO " | tee "$RES/run_rpc.log"
kill $MPID 2>/dev/null || true
echo "mooncake_store all stages done"
