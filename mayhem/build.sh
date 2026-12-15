#!/usr/bin/env bash
#
# mayhem/build.sh — build Dungeon Crawl Stone Soup's console binary for fuzzing.
#
# Every target drives the stock `crawl` binary (crawl-ref/source/crawl) through one of its own
# file-inspection modes (the save container: -edit-save / -save-json; bones files: -bones), or a headless
# game driven by a player rc file (options + user Lua, crawl-rc). The whole game is compiled with $SANITIZER_FLAGS plus
# SanCov (-fsanitize=fuzzer-no-link) and DWARF 3, so Mayhem gets coverage on file-input runs.
# Upstream's own GNU make build is used unchanged (EXTERNAL_FLAGS / EXTERNAL_LDFLAGS hooks).
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}"
: "${MAYHEM_JOBS:=$(nproc)}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX MAYHEM_JOBS

cd "$SRC/crawl-ref/source"

# util/gen_ver.pl needs `git describe`; fall back to release_ver (gitignored, recreated here)
# when the checkout has no tags.
if ! git describe >/dev/null 2>&1; then
  echo "0.36-a0-mayhem-g$(git rev-parse --short HEAD 2>/dev/null || echo unknown)" > util/release_ver
fi

# SanCov on the whole project, unconditionally (also when SANITIZER_FLAGS is empty).
# Three UBSan checks are relaxed (only these): signed-integer-overflow, because crawl's hashes and noise
# generators wrap int32 on purpose (worley.cc `seed=702395077*xi + ...`, hit by every level generation);
# and enum, because every new game loads out-of-range enum values on purpose or from implicit copies
# (skills.cc:462 casts random_choose_weighted()'s -1 "none" sentinel to skill_type before checking it;
# player.h:160's implicit copy of `player` loads an unset monster_type); and float-cast-overflow, because
# skills.cc:2865 skill_exp_needed() casts cost * species_apt_factor() to unsigned, and the factor of an
# unusable skill is ~2^25, for every species. All three halted every game start.
# ASan and the rest of UBSan stay on and halting.
RELAX_FLAGS=""
case " $SANITIZER_FLAGS " in *undefined*) RELAX_FLAGS="-fno-sanitize=signed-integer-overflow,enum,float-cast-overflow" ;; esac
FUZZ_CFLAGS="$SANITIZER_FLAGS $RELAX_FLAGS -fsanitize=fuzzer-no-link $DEBUG_FLAGS"

# LeakSanitizer off at build time (mayhem/lsan_off.cc), linked into the game binary.
$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$SRC/mayhem/lsan_off.o"

# Console build with system Lua 5.4 / sqlite / ncurses (no contrib submodules needed).
# NO_PKGCONFIG is NOT set: the Makefile finds lua5.4 via pkg-config.
make -j"$MAYHEM_JOBS" \
  CC="$CC" CXX="$CXX" \
  EXTERNAL_FLAGS="$FUZZ_CFLAGS" \
  EXTERNAL_FLAGS_L="$FUZZ_CFLAGS" \
  EXTERNAL_LDFLAGS="$SANITIZER_FLAGS $RELAX_FLAGS -fsanitize=fuzzer-no-link $DEBUG_FLAGS $SRC/mayhem/lsan_off.o" \
  crawl

test -x ./crawl
echo "built $(pwd)/crawl"

# des/DB cache for the crawl-rc target. A game needs it, and without it every start runs the map
# compiler, which halts UBSan on an upstream out-of-bounds read: skills.cc:2889 species_apt() indexes
# _spec_skills with species 100, from you_base_skill (l-you.cc:1279) in vault Lua during
# map_def::validate_map_def, before any player exists. So a plain (unsanitized) copy of the game is
# built only to run `crawl -builddb`; the targets keep using the sanitized binary above, which reads
# the cache read-only via `-extra-opt-last save_dir=...`. The copy is the working tree's tracked and
# untracked-unignored files (so a patched tree is what gets compiled), in gitignored mayhem/descache/.
DC="$SRC/mayhem/descache/src"
mkdir -p "$DC"
( cd "$SRC" && { git ls-files -co --exclude-standard -- crawl-ref/source; \
                 if [ -f crawl-ref/source/util/release_ver ]; then echo crawl-ref/source/util/release_ver; fi; } \
    | tar -cf - --no-recursion -T - ) | tar -C "$DC" -xf -
make -C "$DC/crawl-ref/source" -j"$MAYHEM_JOBS" CC="$CC" CXX="$CXX" crawl
( cd "$DC/crawl-ref/source" && rm -rf saves && ./crawl -builddb && test -d saves/des && test -d saves/db \
  && mkdir -p saves/sprint saves/descent )  # game-mode dirs crawl would otherwise try to create at runtime
echo "des cache in $DC/crawl-ref/source/saves"
