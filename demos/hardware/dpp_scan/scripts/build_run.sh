#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Build & run the dpp_scan extraction probe (inside the ROCm container).
set -euo pipefail
cd "$(dirname "$0")/.."
HIPCC=${HIPCC:-hipcc}
ARCH=${ARCH:-gfx1030}
$HIPCC -x hip --offload-arch="$ARCH" -O3 src/main.hip -I include -o dpp_scan_probe
./dpp_scan_probe
