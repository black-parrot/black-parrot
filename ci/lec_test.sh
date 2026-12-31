#!/bin/bash
# Checks that ci/lec.sh tells good refactors from bad ones, by comparing
# rewrites of bp_be_scoreboard with the one in the working tree.
#
#   ci/lec_test.sh <engine>
#
# Each case commits its rewrite to a dangling commit through a temporary index;
# the working tree, the real index and the branch aren't touched.
set -uo pipefail

engine=$1
top=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
file=bp_be/src/v/bp_be_checker/bp_be_scoreboard.sv
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failed=0
reg=state_r

try() { # <name> <expected status> <next state> <reset value> <read value>
    local blob tree commit status
    # Everything between the localparam and the read ports is replaced
    awk -v next_state="$3" -v reset="$4" -v read="$5" '
        /logic \[rf_els_lp-1:0\] scoreboard_r;/ {
            print "  logic [rf_els_lp-1:0] state_r;"
            print "  wire [rf_els_lp-1:0] scoreboard_r = " read ";"
            print "  wire [rf_els_lp-1:0] set = score_v_i ? (rf_els_lp\047(1) << score_rd_i) : \0470;"
            print "  wire [rf_els_lp-1:0] clear = clear_v_i ? (rf_els_lp\047(1) << clear_rd_i) : \0470;"
            print "  always_ff @(posedge clk_i) state_r <= reset_i ? " reset " : " next_state ";"
            skip = 1
        }
        /for \(genvar/ { skip = 0 }
        !skip' "$top/$file" > "$tmp/new.sv"
    sed -i.bak "s/state_r/$reg/g" "$tmp/new.sv"
    grep -qF "wire [rf_els_lp-1:0] set =" "$tmp/new.sv" || { echo "FAIL $1: $file no longer has the code this test rewrites"; failed=1; return; }
    blob=$(git -C "$top" hash-object -w "$tmp/new.sv")
    export GIT_INDEX_FILE=$tmp/index
    git -C "$top" read-tree HEAD
    git -C "$top" update-index --cacheinfo "100644,$blob,$file"
    tree=$(git -C "$top" write-tree)
    unset GIT_INDEX_FILE
    commit=$(git -C "$top" -c user.name=lec -c user.email=lec@localhost commit-tree "$tree" -m "lec test: $1")

    "$top/ci/lec.sh" "$engine" "$commit" e_bp_default_cfg bp_be_scoreboard num_rs_p=3
    status=$?
    if [ "$status" = "$2" ]; then echo "PASS $1"; else echo "FAIL $1: exit status $status, expected $2"; failed=1; fi
}

# A rewrite, and the same with an inverted register. That one keeps the name the
# original register has after flattening, so EQY pairs them and can't prove it:
# it takes the whole-module proof.
try same 0 "(state_r | set) & ~clear" "'0" state_r
reg='\\scoreboard_reg.data_r '
try inverted 0 "~((~state_r | set) & ~clear)" "'1" "~state_r"
reg=state_r
# Set wins over clear
try priority 1 "(state_r & ~clear) | set" "'0" state_r
# Only goes wrong once register 5 is busy, so not in the first cycle
try late 1 "(state_r | (set & ~{rf_els_lp{state_r[5]}})) & ~clear" "'0" state_r
# Not reset properly
try reset 1 "(state_r | set) & ~clear" "'1" state_r

exit $failed
