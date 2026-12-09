#!/bin/bash
# Runs every program in a list on a BlackParrot simulator and checks that each
# one passed.
#
#   ci/sim.sh <tool> <cfg> <cosim> <list> [jobs]
#
# <cosim> is dromajo or spike (cosimulation: every committed instruction is
# checked against that model) or none. The simulator for <tool>, <cfg> and
# <cosim> must be built first:
#   make -C bp_top/<tool> build.<tool> CFG=<cfg> TAG=<cosim> DROMAJO_COSIM=1   (or SPIKE_COSIM=1)
# `make sim.<list>` (ci/ci.mk) builds it and runs this script.
#
# Each list line is "<suite>/<program>", the program
# $BP_RISCV_DIR/<suite>/<program>.riscv. Programs run <jobs> at a time
# (default: the CPU count). One passes when its log has BlackParrot's
# "[BSG-PASS]" and no "[BSG-FAIL]". Every program runs; the script fails at the
# end if any failed, and leaves the logs in results/ci/<cfg>.<cosim>/<list>/.
#
# Programs in ci/known-failing.list run too, but their failure is expected
# (XFAIL) and doesn't fail the script. One that passes (XPASS) does, so the
# list is trimmed as soon as whatever broke the program is fixed.
set -uo pipefail

tool=$1 cfg=$2 cosim=$3 list=$4 jobs=${5:-$(nproc)}
case $cosim in
    dromajo) flags="DROMAJO_COSIM=1 SPIKE_COSIM=0" ;;
    spike)   flags="DROMAJO_COSIM=0 SPIKE_COSIM=1" ;;
    none)    flags="DROMAJO_COSIM=0 SPIKE_COSIM=0" ;;
    *) echo "cosim must be dromajo, spike or none, not '$cosim'"; exit 1 ;;
esac
top=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
name=$(basename "$list" .list)
log_dir=$top/results/ci/$cfg.$cosim/$name
known=$(sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$top/ci/known-failing.list")
export tool cfg cosim flags log_dir top known
export SIM_TIMEOUT=${SIM_TIMEOUT:-60m}

# A simulation left from an earlier run would be reused (make targets), so
# each program runs from scratch
rm -rf "$log_dir"
mkdir -p "$log_dir"

run_one() {
    prog=$1
    log=$log_dir/${prog//\//_}.log
    rm -rf "$top/bp_top/$tool/results/bp_tethered.$cfg.$cosim/${prog#*/}"
    # shellcheck disable=SC2086 # flags is a list of make variables
    timeout "$SIM_TIMEOUT" make -s -C "$top/bp_top/$tool" "sim.$tool" CFG="$cfg" TAG="$cosim" $flags \
        SUITE="${prog%/*}" PROG="${prog#*/}" < /dev/null > "$log" 2>&1
    rc=$?
    passed=0
    if [ $rc -eq 0 ] && grep -q '\[BSG-PASS\]' "$log" && ! grep -q '\[BSG-FAIL\]' "$log"; then
        passed=1
    fi
    if printf '%s\n' "$known" | grep -q -x -F "$prog"; then
        if [ $passed = 1 ]; then
            echo "XPASS $prog (passes now: remove it from ci/known-failing.list)"
        else
            echo "XFAIL $prog (ci/known-failing.list)"
        fi
    elif [ $passed = 1 ]; then
        echo "PASS $prog"
    else
        echo "FAIL $prog (exit $rc)"
        tail -n 20 "$log" | sed 's/^/    /'
    fi
}
export -f run_one

# shellcheck disable=SC2016 # $1 expands in the bash that xargs starts
grep -v -e '^#' -e '^$' "$list" | xargs -P "$jobs" -I{} bash -c 'run_one "$1"' _ {} \
    | tee "$log_dir/summary.txt"

count() { grep -c "^$1 " "$log_dir/summary.txt"; }
echo "$name on $tool $cfg, cosim $cosim: $(count PASS) passed, $(count XFAIL) known failing, $(count FAIL) failed, $(count XPASS) unexpectedly passed"
failed=$(grep -E '^(FAIL|XPASS) ' "$log_dir/summary.txt" | awk '{print $1, $2}')
if [ -n "$failed" ]; then
    printf '%s\n' "$failed" | sed 's/^/  /'
    exit 1
fi
