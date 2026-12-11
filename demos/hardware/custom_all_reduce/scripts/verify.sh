#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Verification for the custom_all_reduce extraction: asserts the compile
# block is exactly the documented one (CU_POINTER_ATTRIBUTE_RANGE_START_ADDR
# absent from ROCm 10.1 headers) — an executable record of the finding.
set -uo pipefail
cd "$(dirname "$0")/.."
HIPCC=${HIPCC:-hipcc}
ARCH=${ARCH:-gfx1030}
OUT=$(mktemp /tmp/car_probe.XXXX)
if $HIPCC -x hip --offload-arch="$ARCH" -O3 \
        -DCAR_TRYT_COMPILE src/car_try_include.hip -I include -o "$OUT" \
        > "$OUT.log" 2>&1; then
    echo "UNEXPECTED: module compiled on gfx1030/10.1 — re-evaluate tier"
    rm -f "$OUT" "$OUT.log"; exit 1
fi
if grep -q "CU_POINTER_ATTRIBUTE_RANGE_START_ADDR" "$OUT.log"; then
    echo "VERIFIED COMPILE-BLOCKED: missing CU_POINTER_ATTRIBUTE_RANGE_START_ADDR"
    echo "  (ROCm 10.1 headers do not carry it; module targets a newer"
    echo "   HIP/CUDA header environment — see results/RESULTS.md)"
    rm -f "$OUT" "$OUT.log"; exit 0
fi
echo "FAILED FOR A DIFFERENT REASON — investigate:"; grep -E "error:" "$OUT.log" | head -5
rm -f "$OUT" "$OUT.log"; exit 2
