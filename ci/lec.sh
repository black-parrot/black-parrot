#!/bin/bash
# Checks that a module still behaves the same after a refactor: compares the
# RTL at a git ref (gold) with the working tree (gate).
#
#   ci/lec.sh <engine> <base ref> <cfg> <module> [<parameter>=<value> ...]
#
# Usually run as `make lec LEC_TOP=<module>` (mk/Makefile.lec). Engines:
#   eqy     Yosys. EQY compares the designs register by register; whatever that
#           leaves open gets a proof of the whole module from reset (SBY).
#   kepler  Kepler-Formal's sequential equivalence checking, which doesn't
#           depend on register names. Needs `make tools_lec` in
#           black-parrot-tools.
#
# Exit status:
#   0  EQUIVALENT  proven for this module, configuration and parameters
#   1  DIFFERENT   there is an input sequence that tells the two apart
#   2  UNPROVEN    neither proven nor refuted; says nothing either way
#   3  ERROR       the check didn't run
#
# Environment:
#   LEC_TIMEOUT   seconds per proof (default 300)
#   LEC_BLACKBOX  modules to leave out, e.g. large SRAMs. Their contents aren't
#                 compared: only that both sides drive them identically.
#   LEC_JOBS      proofs run at a time (default: the CPU count)
# Logs are left in results/lec/<module>.<cfg>.<engine>/.
set -uo pipefail

[ $# -ge 4 ] || { sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p}' "$0"; exit 3; }
engine=$1 base=$2 cfg=$3 module=$4
shift 4
params=("$@")
top=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
timeout=${LEC_TIMEOUT:-300}
jobs=${LEC_JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu)}
out=$top/results/lec/$module.$cfg.$engine

finish() { # <exit status> <verdict> <detail>
    echo "$2: $module ($cfg${params[*]:+, ${params[*]}}) vs $base: $3" | tee "$out/verdict"
    exit "$1"
}
die() { finish 3 ERROR "$1"; }

rm -rf "$out"
mkdir -p "$out/gold" || exit 3
case $engine in
    eqy)    needs="yosys eqy sby" ;;
    kepler) needs="kepler-formal" ;;
    *)      die "engine must be eqy or kepler, not '$engine'" ;;
esac
for tool in $needs; do
    command -v "$tool" > /dev/null || die "$tool not found; build it in black-parrot-tools"
done

##########################################################
## The base RTL, with the submodule commits it was using
##########################################################

base_sha=$(git -C "$top" rev-parse -q --verify "$base^{commit}") || die "no commit '$base'"
git -C "$top" archive "$base_sha" bp_common bp_fe bp_be bp_me bp_top | tar -C "$out/gold" -x ||
    die "can't read the RTL at $base"
for lib in external/basejump_stl external/HardFloat; do
    sha=$(git -C "$top" rev-parse "$base_sha:$lib") || die "$base has no $lib"
    [ -e "$top/$lib/.git" ] || die "$lib isn't checked out; run make checkout"
    git -C "$top/$lib" cat-file -e "$sha^{commit}" 2> /dev/null ||
        git -C "$top/$lib" fetch -q --depth 1 origin "$sha" || die "can't fetch $lib $sha"
    mkdir -p "$out/gold/$lib"
    git -C "$top/$lib" archive "$sha" | tar -C "$out/gold/$lib" -x || die "can't read $lib $sha"
done

##########################################################
## File lists. A parameter the module doesn't have would be ignored silently,
## so check the names against its header first.
##########################################################

# The parameter list of $module in a tree
header() { # <tree>
    local file
    file=$(grep -rlE --include='*.sv' --include='*.v' "^[[:space:]]*module[[:space:]]+$module\b" \
        "$1"/bp_*/src "$1/external/basejump_stl" "$1/external/HardFloat/source")
    file=${file%%$'\n'*}
    [ -n "$file" ] || return 1
    sed -nE "/^[[:space:]]*module[[:space:]]+$module\b/,/\)[[:space:]]*;/p" "$file"
}

flist() { # <gold|gate> <tree>
    local head p
    head=$(header "$2") || die "no module $module in the $1 RTL"
    {
        # Not a Yosys flow by BaseJump's definition: under YOSYS, a parameter
        # that has to be given gets a bogus default instead of an error
        printf '%s\n' -DSYNTHESIS -DSURELOG -DBSG_NO_TIMESCALE
        if grep -qw bp_params_p <<< "$head"; then echo "-Gbp_params_p=$cfg"; fi
        for p in ${params[@]+"${params[@]}"}; do
            grep -qw "${p%%=*}" <<< "$head" || die "$module has no parameter ${p%%=*} in the $1 RTL" >&2
            echo "-G$p"
        done
        sed -e '/^#/d' -e '/^[[:space:]]*$/d' -e "s|\$BP_DIR|$2|g" "$2/bp_top/flist.vcs"
    } > "$out/$1.f"
}
flist gold "$out/gold" || exit 3
flist gate "$top" || exit 3

has_reset=0
if grep -qw reset_i <<< "$(header "$top")"; then has_reset=1; fi

##########################################################
## Kepler-Formal
##########################################################

if [ "$engine" = kepler ]; then
    [ -z "${LEC_BLACKBOX:-}" ] || die "LEC_BLACKBOX only works with the eqy engine"
    reset=()
    if [ $has_reset = 1 ]; then
        reset=(--sec-reset-cycles 1 --sec-reset-port reset_i=1)
    fi
    (cd "$out" && timeout "$timeout" kepler-formal -sv -v sec \
        --sv_design1_flist gold.f --sv_design1_top "$module" \
        --sv_design2_flist gate.f --sv_design2_top "$module" \
        ${reset[@]+"${reset[@]}"} --report-skipped-pos --output-dir "$out/kepler") > "$out/kepler.log" 2>&1
    case $? in
        0) finish 0 EQUIVALENT "proven by Kepler-Formal" ;;
        3) finish 1 DIFFERENT "counterexample in $out/kepler/cex" ;;
        1 | 2) finish 2 UNPROVEN "Kepler-Formal was inconclusive; see $out/kepler.log" ;;
        124) finish 2 UNPROVEN "Kepler-Formal ran out of time (LEC_TIMEOUT=$timeout)" ;;
        *) die "Kepler-Formal failed; see $out/kepler.log" ;;
    esac
fi

##########################################################
## Yosys
##########################################################

blackbox=()
for m in ${LEC_BLACKBOX:-}; do blackbox+=(--blackboxed-module "$m"); done

hint=" (parameters without a default need a value: LEC_PARAMS=\"name=value ...\")"
for side in gold gate; do
    # EQY cuts the design wherever a name matches. Hiding every name that isn't
    # a register or a port leaves few, meaningful cuts; cuts in the middle of
    # logic are slow and make EQY consider values that can't occur together.
    cat > "$out/$side.ys" << E
read_slang -f $out/$side.f --top $module --ignore-assertions ${blackbox[*]:-}
prep -flatten -top $module
memory_map
opt -full
select -set state t:\$*dff* %co1:+[Q] w:* %i
select -set hidden w:* x:* %d @state %d
rename -hide @hidden
opt_clean -purge
write_rtlil $out/$side.il
write_json $out/$side.json
E
    yosys -q -l "$out/$side.log" -s "$out/$side.ys" > /dev/null 2>&1 ||
        die "Yosys can't read the $side RTL: $(grep -m1 ERROR "$out/$side.log")$hint"
done

ports='
import json, sys
for name, port in sorted(json.load(open(sys.argv[1]))["modules"][sys.argv[2]]["ports"].items()):
    print(port["direction"], name, len(port["bits"]))'
for side in gold gate; do
    python3 -c "$ports" "$out/$side.json" "$module" > "$out/$side.ports" || die "can't list the $side ports"
done
diff "$out/gold.ports" "$out/gate.ports" > "$out/ports.diff" ||
    finish 1 DIFFERENT "the ports changed; see $out/ports.diff"

# EQY pairs left-out modules by instance name and ignores their parameters, so
# a changed SRAM depth would pass. Require them to match exactly.
if [ -n "${LEC_BLACKBOX:-}" ]; then
    list='
import json, sys
cells = json.load(open(sys.argv[1]))["modules"][sys.argv[2]]["cells"]
for name, cell in sorted(cells.items()):
    if not cell["type"].startswith("$"):
        print(name, cell["type"], json.dumps(cell["parameters"], sort_keys=True))'
    for side in gold gate; do
        python3 -c "$list" "$out/$side.json" "$module" > "$out/$side.blackboxes" ||
            die "can't list the $side black boxes"
    done
    [ -s "$out/gold.blackboxes" ] || die "$module has no instance of $LEC_BLACKBOX"
    diff "$out/gold.blackboxes" "$out/gate.blackboxes" > "$out/blackboxes.diff" ||
        finish 2 UNPROVEN "the LEC_BLACKBOX instances or their parameters changed; see $out/blackboxes.diff"
fi

cat > "$out/lec.eqy" << E
[gold]
read_rtlil $out/gold.il

[gate]
read_rtlil $out/gate.il

[strategy pdr]
use sby
engine abc pdr
option aigsmt none
timeout $timeout
E
eqy -f -j "$jobs" -d "$out/eqy" "$out/lec.eqy" > "$out/eqy.log" 2>&1
case $? in
    0) finish 0 EQUIVALENT "proven register by register" ;;
    2) ;;
    *) die "EQY failed; see $out/eqy.log" ;;
esac
open=$(sed -nE 's/.*Failed to prove equivalence of partition ([^ ]+)$/\1/p' "$out/eqy.log" | sort -u)
echo "not proven register by register ($(wc -w <<< "$open") left, listed in $out/open)"
echo "$open" > "$out/open"

[ -z "${LEC_BLACKBOX:-}" ] ||
    finish 2 UNPROVEN "see $out/open; with LEC_BLACKBOX there is no whole-module proof to fall back on"

# EQY starts from any register values, including ones that can't happen, so an
# open partition isn't a difference yet. Compare the outputs of both modules
# from reset instead, with registers that have no reset starting at zero. The
# trailing 'z releases reset after the first cycle (fminit repeats the last
# value; without it reset would be held forever and every proof would pass).
reset_cmds=
if [ $has_reset = 1 ]; then
    reset_cmds=$'fminit -seq in_reset_i 1,\'z\nchformal -assert -skip 1'
fi
cat > "$out/whole.sby" << E
[options]
mode prove
aigsmt none
timeout $timeout

[engines]
abc pdr

[script]
read_rtlil $out/gold.il
rename $module gold
read_rtlil $out/gate.il
rename $module gate
miter -equiv -make_assert -flatten gold gate miter
hierarchy -top miter
$reset_cmds
prep -top miter
setundef -undriven -init -zero
E
sby -f -d "$out/whole" "$out/whole.sby" > "$out/whole.log" 2>&1
case $(cut -d' ' -f1 "$out/whole/status" 2> /dev/null) in
    PASS) finish 0 EQUIVALENT "proven from reset, with registers that have no reset starting at zero" ;;
    FAIL) finish 1 DIFFERENT "see $out/whole.log" ;;
    TIMEOUT | UNKNOWN) finish 2 UNPROVEN "ran out of time (LEC_TIMEOUT=$timeout)" ;;
    *) die "SBY failed; see $out/whole.log" ;;
esac
