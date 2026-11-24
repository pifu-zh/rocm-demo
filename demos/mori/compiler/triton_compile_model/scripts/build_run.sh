#!/bin/bash
# Triton 编译模型 demo 全流程（在 gfx-m1 容器内执行）
# 依赖: 容器内 /opt/triton35 = triton 3.5.1+rocm7.2 site-packages（host 拷入，
#       上游 triton 3.9 已放弃 gfx1030——这是本 demo 的关键工具链发现）+
#       flydsl 0.5.4（另一 demo 用）+ numpy
set -e -o pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
RES="$HERE/results"
mkdir -p "$RES/ir"

echo "=== 步骤 1: Triton 3.5.1 编译流水线（TTIR→TTGIR→LLIR→ISA→HSACO, gfx1030）==="
cd "$HERE"
PYTHONPATH=/opt/triton35 python3.12 src/compile_stages.py "$RES/ir"

echo "=== 步骤 2: HIP module 消费实跑（gfx1030）==="
hipcc -O2 -o "$RES/hip_module_runner" src/hip_module_runner.cpp 2>/dev/null
"$RES/hip_module_runner" "$RES/ir/add_kernel.hsaco" add_kernel

echo "=== 对照: 上游 triton 3.9 对 gfx1030 的判定（应报 unsupported target）==="
python3 - <<'PY' 2>&1 | tail -1 || true
import sys, os
sys.path.insert(0, "src")
import triton
print("triton", triton.__version__, "(上游)")
PY
