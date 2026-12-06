#!/bin/sh
#
# perlcritic at --severity 4, gated against a checked-in baseline.
#
# A plain "fail on any violation" gate is not usable here: handle_metadata
# carries five known violations at severity 4 and 5, every one of them a bug
# that is deliberately still present (see t/perlcritic.baseline). Making the
# check red from day one would either wedge the branch ruleset or train
# everyone to ignore it.
#
# So the gate is differential. The current violations, reduced to
# <file> <policy> and sorted, are compared against the baseline:
#
#   * a violation not in the baseline  -> FAIL (a new problem)
#   * a baseline entry no longer hit   -> FAIL (fixed; drop it from the file)
#
# Refresh the baseline with:  t/perlcritic.sh --update
#
# PERLCRITIC may name a wrapper; by default the tool is expected on PATH.

set -u

##############################################################################
# Settings

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH='' cd -- "$here/.." && pwd)

PERLCRITIC=${PERLCRITIC:-perlcritic}
SEVERITY=${SEVERITY:-4}

baseline="$here/perlcritic.baseline"

targets='handle_metadata t'

#-----------------------------------------------------------------------------
# Run perlcritic, its stdout into $work/raw and its stderr into $work/errors.
# Returns perlcritic's exit status: 0 clean, 2 violations found, and anything
# else -- 1 from perlcritic itself, or whatever a wrapper exits with -- a run
# that produced no verdict.

run_perlcritic() {

  # shellcheck disable=SC2086
  ( cd -- "$root" && $PERLCRITIC --severity "$SEVERITY" --verbose '%f %p%n' $targets ) \
    > "$work/raw" 2> "$work/errors"

}

#-----------------------------------------------------------------------------
# Reduce $work/raw to "<file> <policy>" per violation, sorted and
# deduplicated.
#
# Line numbers are deliberately left out: they churn on every edit and would
# make the baseline useless. Policy-per-file is the stable unit.
#
# "<file> source OK" lines are perlcritic's clean-file notices, and the
# not-installed notices (see tool_errors) are dropped here too should a build
# print them on stdout. Neither is a violation.

current_violations() {

  grep -v ' source OK$' "$work/raw" \
    | grep -v '^Policy .* is not installed\.$' \
    | sed '/^$/d' \
    | sort -u

}

#-----------------------------------------------------------------------------
# The tool's stderr without the "Policy ... is not installed" notices, which
# come from .perlcriticrc naming policies this build of Perl::Critic does not
# ship and say nothing about why a run failed.

tool_errors() {

  grep -v '^Policy .* is not installed\.$' "$work/errors"

}

##############################################################################
# Main

if ! command -v "$PERLCRITIC" >/dev/null 2>&1; then
  echo "perlcritic.sh: '$PERLCRITIC' is not on PATH" >&2
  exit 2
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/perlcritic.XXXXXX") || exit 2

# A signal does not run the EXIT trap in sh, so turn each into an exit.
trap 'rm -rf -- "$work"' EXIT
trap 'exit 1' HUP INT TERM

status=0
run_perlcritic || status=$?

if [ "$status" -ne 0 ] && [ "$status" -ne 2 ]; then
  echo "perlcritic.sh: '$PERLCRITIC' failed (exit $status), so there is no verdict:" >&2
  tool_errors >&2
  exit 2
fi

actual=$(current_violations)

if [ "${1:-}" = '--update' ]; then

  {
    sed -n '1,/^# END HEADER$/p' "$baseline" 2>/dev/null
    printf '%s\n' "$actual"
  } > "$baseline.new"

  mv "$baseline.new" "$baseline"

  echo "perlcritic.sh: baseline refreshed; review the diff before committing"
  exit 0

fi

if [ ! -f "$baseline" ]; then
  echo "perlcritic.sh: $baseline is missing; run 't/perlcritic.sh --update'" >&2
  exit 2
fi

expected=$(grep -v '^#' "$baseline" | sed '/^$/d' | sort -u)

if [ "$actual" = "$expected" ]; then
  printf 'perlcritic: severity %s, %s known violation(s), none new\n' \
    "$SEVERITY" "$(printf '%s' "$expected" | grep -c . || true)"
  exit 0
fi

echo 'perlcritic: the violation set does not match t/perlcritic.baseline' >&2
echo >&2
echo '  - lines are violations that have gone away (drop them from the baseline)' >&2
echo '  + lines are NEW violations (fix them)' >&2
echo >&2

printf '%s\n' "$expected" > "$work/expected"
printf '%s\n' "$actual"   > "$work/actual"

diff -u "$work/expected" "$work/actual" >&2

exit 1
