#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
export BP_DIR="$PWD"
mkdir -p work/clint_regression
verilator --binary --timing --top-module tb_clint -j 2 \
  --Mdir "$BP_DIR/work/clint_regression/obj_dir" \
  -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT \
-Wno-TIMESCALEMOD -Wno-WIDTHCONCAT \
  -f "$BP_DIR/bp_top/flist.vcs" \
  "$BP_DIR/bp_me/test/tb/bp_clint/testbench.sv"
"$BP_DIR/work/clint_regression/obj_dir/Vtb_clint"