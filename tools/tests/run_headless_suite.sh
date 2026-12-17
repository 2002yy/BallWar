#!/usr/bin/env bash
# Run the headless runner suite locally the way CI runs it, but with a throwaway
# user-data directory per script instead of the player's real one.
#
# Why not just back up and restore the real slot files: a test that can only be
# run by moving the player's saves around is a test nobody will run. On Windows
# Godot resolves user:// from APPDATA, so pointing APPDATA at a temp directory
# isolates every write - settings, saves, logs - with no cleanup step that can
# be forgotten and no risk of clobbering a real slot.
#
# Note: do NOT wrap this in tools/run-win.sh. That wrapper hardcodes APPDATA for
# the trimmed-environment problem, which would put the runs back into the real
# user directory. A direct launch is enough here because the project is already
# imported (the wrapper is only needed for the first import).
#
# Usage:
#   tools/tests/run_headless_suite.sh
#   GODOT=/path/to/godot tools/tests/run_headless_suite.sh SmokeTestRunner
#   BALLWAR_TEST_TMPDIR=/d/ballwar-tmp tools/tests/run_headless_suite.sh
#
# Temp space: throwaway dirs go under BALLWAR_TEST_TMPDIR, then TMPDIR, then
# /tmp. No machine-specific drive is baked in - pick one with room, e.g. when
# C: is nearly full:
#   BALLWAR_TEST_TMPDIR=/d/tmp tools/tests/run_headless_suite.sh
#
# Exit code: 0 only if every runner passed.

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"

GODOT="${GODOT:-}"
if [ -z "$GODOT" ]; then
	for candidate in \
		/d/Godot/4.7.1/Godot_v4.7.1-stable_win64_console.exe \
		/c/Program\ Files/Godot/Godot_v4.7.1-stable_win64_console.exe; do
		[ -x "$candidate" ] && GODOT="$candidate" && break
	done
fi
if [ -z "$GODOT" ] && command -v godot > /dev/null 2>&1; then
	GODOT="$(command -v godot)"
fi
if [ -z "$GODOT" ]; then
	echo "GODOT not found; set GODOT=/path/to/godot" >&2
	exit 2
fi

# Windows (MSYS/Git Bash) needs Windows-style paths handed to a native .exe:
# PWD was POSIX (`/c/...`) and APPDATA was `/tmp/...`, and the engine died with
# a silent access violation before printing its banner. `pwd -W` and cygpath
# only exist under MSYS, so CI on Linux keeps the plain POSIX values.
ROOT_RUN="$ROOT"
to_native() { printf '%s' "$1"; }
if command -v cygpath > /dev/null 2>&1; then
	ROOT_RUN="$(cd "$ROOT" && pwd -W)"
	to_native() { cygpath -w "$1"; }
fi

# --- throwaway directories ------------------------------------------------
#
# Every directory this script creates is registered in TEMP_DIRS and removed by
# a single EXIT trap, so an interrupted run cleans up too. Removals are
# *verified* by re-stat instead of trusting an exit code, because both `rm -f`
# and the environment's path wrapper report success on paths they refused:
# under Git Bash `mktemp` hands back `C:\Users\...\Temp/ballwar-user-xxxx` and
# `rm -rf` on a backslash drive prefix is rejected with "embedded drive prefix
# is not allowed" while still exiting 0 when the caller used -f. That silent
# no-op leaked 674 directories / 80 MB before anyone noticed. Paths are
# therefore normalised to POSIX before removal, and a failure is loud.
TEMP_BASE="${BALLWAR_TEST_TMPDIR:-${TMPDIR:-/tmp}}"
TEMP_DIRS=()
LEAKED=()
KEEP_LOGS=0

to_posix() {
	if command -v cygpath > /dev/null 2>&1; then
		cygpath -u "$1" 2>/dev/null || printf '%s' "$1"
	else
		printf '%s' "$1"
	fi
}

# True when the directory is gone, whichever path form the shell can stat.
dir_gone() {
	[ ! -e "$(to_posix "$1")" ] && [ ! -e "$1" ]
}

remove_temp_dir() {
	local dir="$1"
	[ -n "$dir" ] || return 0
	dir_gone "$dir" && return 0
	# Only ever delete a directory this script made. Nothing else matches.
	case "$(basename "$dir")" in
		ballwar-test-*|ballwar-user-*|ballwar-runner-logs-*) ;;
		*)
			printf 'WARN: refusing to remove non-sandbox path: %s\n' "$dir" >&2
			return 1
			;;
	esac
	rm -rf "$(to_posix "$dir")" 2>/dev/null
	local rc=$?
	if dir_gone "$dir"; then
		return 0
	fi
	LEAKED+=("$dir")
	printf 'WARN: could not remove temp dir (rm exit=%d): %s\n' "$rc" "$dir" >&2
	printf 'WARN: rm may have refused the path form; remove it by hand.\n' >&2
	return 1
}

cleanup_all() {
	local rc=$?
	trap - EXIT INT TERM
	local d
	for d in ${TEMP_DIRS[@]+"${TEMP_DIRS[@]}"}; do
		remove_temp_dir "$d"
	done
	if [ "$KEEP_LOGS" -ne 1 ]; then
		remove_temp_dir "$LOGS"
	fi
	if [ "${#LEAKED[@]}" -gt 0 ]; then
		printf 'WARN: %d temp dir(s) left behind:\n' "${#LEAKED[@]}" >&2
		printf '  %s\n' "${LEAKED[@]}" >&2
	fi
	exit "$rc"
}

LOGS=""
trap cleanup_all EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Fail before the first runner instead of silently writing into the real
# user:// directory when the temp volume is full or missing.
if [ ! -d "$TEMP_BASE" ] || [ ! -w "$TEMP_BASE" ]; then
	printf 'ERROR: temp base is not a writable directory: %s\n' "$TEMP_BASE" >&2
	printf 'ERROR: set BALLWAR_TEST_TMPDIR to a directory with free space.\n' >&2
	exit 3
fi

LOGS="$(mktemp -d "$TEMP_BASE/ballwar-runner-logs-XXXXXX")"
if [ -z "$LOGS" ] || [ ! -d "$LOGS" ]; then
	printf 'ERROR: could not create log dir under %s (disk full?).\n' "$TEMP_BASE" >&2
	exit 3
fi
echo "godot : $GODOT"
echo "tmp   : $TEMP_BASE"
echo "logs  : $LOGS"

DEFAULT_RUNNERS=(
	SmokeTestRunner
	ChamberV033TestRunner
	MatchRandomTestRunner
	FireLedgerTestRunner
	TurretIdentityTestRunner
	FortressTerrainTestRunner
	FortressGameplayTestRunner
	ResourceAccountsTestRunner
	BulletStepOrderTestRunner
	StartMenuSceneTestRunner
	GameHUDSceneTestRunner
	EventRouletteSceneTestRunner
	SettingsPanelSceneTestRunner
	GameStateCoordinatorTestRunner
	SaveFlowControllerTestRunner
	SaveBitExactnessTestRunner
	RestorePlanTestRunner
	RestoreLifecycleTestRunner
	MultiEntitySaveTestRunner
	FacilityTurretTestRunner
	ReserveEconomyTestRunner
	ConstructionTestRunner
	DevelopmentTestRunner
	BattleTelemetryTestRunner
	FactionAITestRunner
	FormalMatchTestRunner
	Hexagon6TestRunner
	Octagon8TestRunner
	StrategicCrossroadsTestRunner
	FourNationsTestRunner
	CentralCitadelTestRunner
	MapDefinitionTestRunner
	GlobalPhaseEventTestRunner
	NeutralTerritoryTestRunner
	BorderFacilityTestRunner
	BorderFortressTestRunner
	MapSelectionTestRunner
	CentralCollapseTestRunner
	GravityFieldTestRunner
	GravityBulletTestRunner
	WarReviewTestRunner
	WarReviewPageTestRunner
	DynamicWarTestRunner
	IndustrializationFormalTestRunner
	GravityFormalTestRunner
	DynamicEventPoolTestRunner
	IntegrationTestRunner
	LayoutSanityTestRunner
	SettingsAndResultTestRunner
	EndToEndContinueMainTestRunner
	BoardCoordinatesTestRunner
	AudioIsolationTestRunner
)

if [ "$#" -gt 0 ]; then
	RUNNERS=("$@")
else
	RUNNERS=("${DEFAULT_RUNNERS[@]}")
fi

fail=0
for script in "${RUNNERS[@]}"; do
	iso="$(mktemp -d "$TEMP_BASE/ballwar-user-XXXXXX")"
	if [ -z "$iso" ] || [ ! -d "$iso" ]; then
		printf 'ERROR: could not create temp user dir under %s (disk full?).\n' "$TEMP_BASE" >&2
		fail=1
		break
	fi
	TEMP_DIRS+=("$iso")
	log="$LOGS/${script}.log"
	APPDATA="$(to_native "$iso")" XDG_DATA_HOME="$iso" PWD="$ROOT_RUN" MSYS2_ARG_CONV_EXCL='*' \
		"$GODOT" --headless --audio-driver Dummy --path "$ROOT_RUN" \
		--script "res://scripts/tests/${script}.gd" > "$log" 2>&1
	status=$?
	mark=""
	if grep -Eq "SCRIPT ERROR|^ERROR:|FAIL" "$log"; then
		mark="ERR-OR-FAIL"
		status=1
	elif grep -q "PASS" "$log"; then
		mark="PASS"
	fi
	printf "%-34s exit=%d %s\n" "$script" "$status" "$mark"
	if ! remove_temp_dir "$iso"; then
		printf '%-34s WARN: temp dir not removed\n' "$script" >&2
	fi
	[ "$status" -ne 0 ] && fail=1
done

echo "----"
if [ "$fail" -eq 0 ]; then
	echo "all runners passed"
	# Passing runs keep no logs; the trap removes LOGS on exit.
else
	echo "some runners failed; logs kept in $LOGS"
	KEEP_LOGS=1
fi
exit "$fail"
