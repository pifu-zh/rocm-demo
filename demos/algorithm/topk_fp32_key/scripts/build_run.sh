#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Build & run the topk_fp32_key extraction probe (inside the ROCm container;
# the module is all __host__ constexpr — runs CPU-only).
set -euo pipefail
cd "$(dirname "$0")/.."
HIPCC=${HIPCC:-hipcc}
$HIPCC -O3 src/main.cpp -I include -o topk_fp32_key_probe
./topk_fp32_key_probe
