#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Build & run the mx_scale_round extraction probe (inside the ROCm container).
# Pure device-side math; works with or without a GPU present (device code
# still needs the ROCm toolchain to compile).
set -euo pipefail
cd "$(dirname "$0")/.."
HIPCC=${HIPCC:-hipcc}
ARCH=${ARCH:-gfx1030}
$HIPCC -x hip --offload-arch="$ARCH" -O3 src/main.hip -I include -o mx_scale_round_probe
./mx_scale_round_probe
