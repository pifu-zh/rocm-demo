#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Build & run the lds_async extraction probe (inside the ROCm container).
# -mwavefrontsize64: the aiter module's thread mapping (lane_id & 63, 4 warps
# x 64 lanes) is wave64-native; on gfx1030 wave64 must be requested explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."

HIPCC=${HIPCC:-hipcc}
ARCH=${ARCH:-gfx1030}
WAVEFLAG=${WAVEFLAG:-}
if [ -z "$WAVEFLAG" ]; then
    if $HIPCC -x hip --offload-arch="$ARCH" -mwavefrontsize64 --version >/dev/null 2>&1; then
        WAVEFLAG="-mwavefrontsize64"
    fi
fi

echo "=== build (waveflag: '${WAVEFLAG:-<default>}') ==="
$HIPCC -x hip --offload-arch="$ARCH" -O3 $WAVEFLAG src/main.hip -I include -o lds_async_probe

echo "=== run ==="
./lds_async_probe
