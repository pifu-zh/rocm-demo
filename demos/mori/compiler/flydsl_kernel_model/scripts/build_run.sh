#!/bin/bash
# 构建/运行 flydsl gfx1030 探针（gfx-m1 容器内执行；纯 Python，无构建步骤）
# 用法: docker exec gfx-m1 bash <仓库>/demos/mori/compiler/flydsl_kernel_model/scripts/build_run.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
RES="$HERE/results"
mkdir -p "$RES/isa"

export LD_LIBRARY_PATH=/opt/rocm/lib:${LD_LIBRARY_PATH:-}

# 全阶段 IR + 末级 ISA 落盘（00_origin.mlir … 17_final_isa.s）
rm -rf /root/.flydsl/cache/launch_scale_add
DUMP="$RES/isa/dump"
rm -rf "$DUMP"
export FLYDSL_DUMP_IR=1 FLYDSL_DUMP_DIR="$DUMP"

python3 -u "$HERE/src/flydsl_probe.py" | tee "$RES/run_gfx1030.log"

# ISA 证据：final ISA（含 .amdgcn_target gfx1030 / scale_add 符号）+ 源级 MLIR +
# LLVM IR；全阶段 dump 可用 FLYDSL_DUMP_IR=1 一键复现，不进 git
cp "$DUMP/scale_add/17_final_isa.s" "$RES/isa/scale_add.gfx1030.s"
cp "$DUMP/scale_add/00_origin.mlir" "$RES/isa/scale_add.origin.mlir"
cp "$DUMP/scale_add/16_llvm_ir.ll" "$RES/isa/scale_add.llvm_ir.ll"
rm -rf "$DUMP"
grep -m1 "amdgcn_target" "$RES/isa/scale_add.gfx1030.s"
