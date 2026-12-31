#!/bin/bash
# Runs ci/lec.sh on every module in ci/lec.list.
#
#   ci/lec_regress.sh <engine> <base ref> <cfg> [strict]
#
# Most changes are supposed to change behaviour, so by default the verdicts are
# only reported. With strict=1 (refactors) every module has to be EQUIVALENT.
# The verdicts are left in results/lec/summary.txt.
set -uo pipefail

engine=$1 base=$2 cfg=$3 strict=${4:-0}
top=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
summary=$top/results/lec/summary.txt
mkdir -p "$(dirname "$summary")"
: > "$summary"

while read -r -a entry; do
    "$top/ci/lec.sh" "$engine" "$base" "$cfg" "${entry[@]}" < /dev/null | tee /dev/stderr | tail -n1 >> "$summary"
done < <(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$top/ci/lec.list")

total=$(wc -l < "$summary") same=$(grep -c '^EQUIVALENT:' "$summary")
echo "$same of $total modules proven equivalent to $base"
[ "$total" -gt 0 ] || exit 1
[ "$strict" != 1 ] || [ "$same" -eq "$total" ]
