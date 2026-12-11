#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Build & run the custom_all_reduce extraction probe (inside the ROCm
# container). COMPILE_PASS tier: multi-GPU IPC module — runtime needs >=2 GPUs.
set -euo pipefail
cd "$(dirname "$0")/.."
HIPCC=${HIPCC:-hipcc}
ARCH=${ARCH:-gfx1030}
$HIPCC -x hip --offload-arch="$ARCH" -O3 src/main.hip -I include -o car_probe
./car_probe
