#!/bin/bash
# Records Atrium's smoothness tour on the Mac and reports its hitches, step by step (spike C3, ADR 0022).
#
#   scripts/hitches.sh <Atrium.app> [launch arguments...]
#
# `make hitches` builds a Release copy and runs this. Atrium starts with its tour (`-AtriumTour YES`), and Instruments
# attaches to it with the Hitches and Points of Interest instruments. The tour waits until Instruments
# records, scrolls, opens ⌘K, changes the time of day and switches modules for about 45 seconds, then quits
# Atrium, which ends the recording. Atrium's window comes to the front meanwhile, so leave the Mac alone: work in
# other apps can delay Atrium's frames. On a display faster than 120 Hz, the tour moves the window to a slower
# one and back, because its clock can't keep up with a faster display.
#
# Instruments attaches instead of launching Atrium, because Atrium launched by `xctrace record --launch` didn't run
# its tour. The trace names the Mac and its model, so it stays in build/, which git ignores.
#
# Extra launch arguments (CLAUDE.md) go to Atrium, to compare a variation with the usual tour, such as
# `make hitches ARGS="-AtriumReduceTransparency YES"`.
set -euo pipefail

app=${1:?usage: scripts/hitches.sh <Atrium.app> [launch arguments...]}
shift
out=build/hitches
trace=$out/tour.trace
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

mkdir -p "$out"
rm -rf "$trace"
xcrun swiftc -O scripts/hitches.swift -o build/hitches-report
# Instruments records only the frames the screen shows, and a locked Mac shows none of Atrium's.
if ioreg -n Root -d1 -a | grep -A1 CGSSessionScreenIsLocked | grep -q '<true/>'; then
	echo "The Mac is locked, so the screen would show none of Atrium's frames. Unlock it, then run this again." >&2
	exit 1
fi

echo "Atrium runs its tour while Instruments records, then quits by itself (about a minute)."
"$app/Contents/MacOS/Atrium" -AtriumTour YES -AtriumGenericOwner YES -AtriumEncryption ready -AtriumDayPhase day "$@" >"$out/atrium.log" 2>&1 &
atrium=$!
# The recording ends when Atrium quits. The time limit only stops a tour that never ends.
if ! xcrun xctrace record --no-prompt --attach "$atrium" --time-limit 3m \
	--instrument Hitches --instrument 'Points of Interest' --output "$trace" >"$out/xctrace.log" 2>&1; then
	cat "$out/xctrace.log" >&2
	exit 1
fi
wait "$atrium"

# The tour's notes: the display's rate and how fast it scrolled.
notes=$(/usr/bin/log show --style compact --last 10m \
	--predicate "processID == $atrium AND subsystem == \"atrium\" AND category == \"app\"" | sed -n 's/.*\[atrium:app\] //p')
echo "$notes"
echo
rate=$(sed -n 's/.*on a \([0-9]*\) Hz display.*/\1/p' <<<"$notes")

table() {
	xcrun xctrace export --input "$trace" --xpath "/trace-toc/run[@number=\"1\"]/data/table[@schema=\"$1\"]"
}
table hitches >"$out/hitches.xml"
table OSSignpostIntervals >"$out/intervals.xml"
table hitches-updates >"$out/updates.xml"
build/hitches-report "$out/intervals.xml" "$out/hitches.xml" "$out/updates.xml" "${rate:-0}"
