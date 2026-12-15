#!/usr/bin/env bash
#
# mayhem/test.sh — known-answer tests of crawl's save/bones readers and of an rc-driven headless game, run on the binary build.sh made.
# Upstream's catch2 suite would need a second full build of the game with its own objects in the same
# tree, so the oracle instead asserts exact output of the file-inspection modes on a committed save
# (mayhem/crawl-save-json/testsuite/fz.cs: a level-1 Mummy Artificer named fz, saved on D:1).
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}


B="$SRC/crawl-ref/source/crawl"
SAVE="$SRC/mayhem/crawl-save-json/testsuite/fz.cs"
[ -x "$B" ] || { echo "missing $B (build.sh must build it)" >&2; emit_ctrf crawl-kat 0 1; exit 1; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp "$SAVE" "$W/fz.cs"; printf 'junk' > "$W/junk.cs"
cd "$W"
pass=0; fail=0
check() { # check <name> <expected-substring> <cmd...>
  local name="$1" want="$2"; shift 2
  local out; out="$("$@" 2>&1)"
  if printf '%s' "$out" | grep -qF -- "$want"; then pass=$((pass+1)); echo "PASS $name"
  else fail=$((fail+1)); echo "FAIL $name: wanted [$want] got [${out:0:300}]"; fi
}
check save-json-desc '"short_desc":"fz, a level 1 Mummy Artificer"' "$B" -save-json fz.cs
check save-json-loadable '{"normal":{"loadable":true,"name":"fz","game_type":"normal"' "$B" -save-json fz.cs
check edit-save-ls-you 'you' "$B" -edit-save fz.cs ls
check edit-save-info-chr '     82/     77   1 chr' "$B" -edit-save fz.cs info
check edit-save-info-you '   3246/  25863   1 you' "$B" -edit-save fz.cs info
check edit-save-unused 'Unused space:     27211/54535 (50%)' "$B" -edit-save fz.cs info
check save-version 'Save file version for fz.cs is 34.349' "$B" -save-version fz.cs
check save-truncated 'corrupted -- header truncated' "$B" -save-json junk.cs
check bones-incompatible 'Incompatible bones file: fz.cs' "$B" -bones ls fz.cs --long
BONES="$SRC/mayhem/crawl-bones/testsuite/gh.bones"
check bones-ghost-name "Gh's ghost." "$B" -bones ls "$BONES" --long
check bones-ghost-desc 'The apparition of Gh  the Charlatan, a weakling Human Artificer.' "$B" -bones ls "$BONES" --long
check bones-ghost-hp 'Max HP: 15' "$B" -bones ls "$BONES" --long
check bones-count '1 ghosts total' "$B" -bones ls "$BONES" --long
# crawl-rc: a headless game from a player rc file, with the des cache build.sh made, ended by the
# target's driver. Every game below runs the EXACT command line of mayhem/Mayhemfile_crawl-rc (read from
# it, @@ replaced by the rc file; /mayhem/ is $SRC/ in the image), so a change there is tested here.
RC_CMD="$(sed -n 's/^ *- cmd: //p' "$SRC/mayhem/Mayhemfile_crawl-rc")"
RC_CMD="${RC_CMD// \/mayhem\// $SRC/}"; RC_CMD="${RC_CMD//=\/mayhem\//=$SRC/}"; RC_CMD="${RC_CMD#/mayhem/}"
case "$RC_CMD" in /*) ;; *) RC_CMD="$SRC/$RC_CMD" ;; esac
run_rc() { # run_rc <rc file>: the crawl-rc target's command on that input; prints its exit status
  local c="${RC_CMD//@@/$1}"
  $c </dev/null >/dev/null 2>>rc.err   # word splitting intended: the Mayhemfile cmd has no quoting
  echo "exit=$?"
}
# Each shipped seed must END (Mayhem's sanity check replays them all) and exit 0.
for seed in "$SRC"/mayhem/crawl-rc/testsuite/*; do
  check "rc-seed-ends-$(basename "$seed")" 'exit=0' run_rc "$seed"
done
cat > kat.rc <<'RC'
name = katrc
species = Human
background = Artificer
pregen_dungeon = false
{
function ready()
  crawl.dump_char()
end
}
RC
run_rc kat.rc >/dev/null
check rc-game-dump-title 'katrc the Charlatan (Human Artificer)' cat morgue/katrc.txt
check rc-game-dump-weapon 'a - +0 club' cat morgue/katrc.txt
check rc-game-dump-place 'You are on level 1 of the Dungeon.' cat morgue/katrc.txt
check edit-save-get-chr-bytes '77' bash -c "\"$B\" -edit-save fz.cs get chr - | wc -c"
cd "$SRC"
emit_ctrf crawl-kat "$pass" "$fail" 0
