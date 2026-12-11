#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Build & run the aiter_common extraction probe (inside the ROCm container).
set -euo pipefail
cd "$(dirname "$0")/.."
HIPCC=${HIPCC:-hipcc}
ARCH=${ARCH:-gfx1030}
$HIPCC -x hip --offload-arch="$ARCH" -O3 src/main.hip -I include -o aiter_common_probe
./aiter_common_probe
