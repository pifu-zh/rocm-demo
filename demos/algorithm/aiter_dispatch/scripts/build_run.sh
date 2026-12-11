#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Build & run the aiter_dispatch extraction probe. Host-only module: plain
# C++ build (hipcc would force a default-gfx device pass over host code).
set -euo pipefail
cd "$(dirname "$0")/.."
CXX=${CXX:-c++}
# HIP vector headers live under /opt/rocm/include/hip; plain g++ has no
# HIP include path, so point it at the ROCm include root explicitly.
$CXX -O3 -D__HIP_PLATFORM_AMD__ src/main.cpp -I include -I /opt/rocm/include -o aiter_dispatch_probe
./aiter_dispatch_probe
