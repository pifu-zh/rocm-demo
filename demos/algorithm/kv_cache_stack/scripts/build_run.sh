#!/bin/bash
# KV cache 主线逐字剥离：构建 + 位级验证（gfx-m1 容器内）
# 用法: docker exec gfx-m1 bash <仓库>/demos/algorithm/kv_cache_stack/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
RES="$HERE/results"
mkdir -p "$RES"

# 剥离一致性审计：include/ 与 src/ 的逐字副本必须与上游 pin 相同
A=/home/zhuo/workspace/src/aiter
{
    echo "== cmp ledger (upstream aiter @ 1eab5ae12) =="
    for f in cache.h aiter_stream.h attention_dtypes.h aiter_opus_plus.h aiter_tensor.h \
             attention_generic.cuh dtype_float16.cuh dtype_float32.cuh dtype_bfloat16.cuh dtype_fp8.cuh; do
        cmp -s "$HERE/include/$f" "$A/csrc/include/$f" && echo "OK  include/$f" || echo "DIFF include/$f"
    done
    cmp -s "$HERE/include/lru_cache.h" "$A/csrc/cpp_itfs/lru_cache.h" && echo "OK  include/lru_cache.h" || echo "DIFF include/lru_cache.h"
    cmp -s "$HERE/src/cache_kernels.cu" "$A/csrc/kernels/cache_kernels.cu" && echo "OK  src/cache_kernels.cu (5980L)" || echo "DIFF src/cache_kernels.cu"
} | tee "$RES/cmp_ledger.txt"
grep -q DIFF "$RES/cmp_ledger.txt" && { echo "verbatim drift detected"; exit 1; } || true

HIPCC=${HIPCC:-hipcc}
$HIPCC -DUSE_ROCM -I "$HERE/include" -O2 --offload-arch=gfx1030 \
    "$HERE/src/main.cpp" "$HERE/src/cache_kernels.cu" -o "$HERE/kv_probe" 2>&1 | tee "$RES/build.log"
"$HERE/kv_probe" 2>&1 | tee "$RES/run_gfx1030.log"
