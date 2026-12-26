#!/bin/bash
# Runs the app's own tests: ./test.sh <a folder of pictures>
# The folder needs a few dozen pictures. At least one must be a WMF, and one must show a rabbit and be called RABBIT.
# Windows open off screen and everything is saved in a scratch folder. The "find" part goes online to archive.org.
set -uo pipefail
cd "$(dirname "$0")"
[ $# -ge 1 ] && [ -d "$1" ] || { sed -n 2,4p "$0" | cut -c3-; exit 2; }
DISC="$(cd "$1" && pwd)"; WORK="$(mktemp -d)"; BAD=0
swift build -c release || exit 1
APP=.build/release/HoleErth
run() {      # run <name> <command...>: stops after two minutes
    local name=$1; shift; mkdir -p "$WORK/$name/home" "$WORK/$name/out"
    if perl -e 'alarm shift; exec @ARGV' 120 "$@" > "$WORK/$name/log" 2>&1; then echo "ok    $name"
    else echo "FAIL  $name"; grep "FAIL" "$WORK/$name/log"; BAD=1; fi
}
run shell "$APP" --shell-test "$WORK/shell/home"
for p in main find fonts slogans kept filedrop; do PART=$p run "$p" "$APP" --click-test "$DISC" "$WORK/$p/home" "$WORK/$p/out"; done
echo "Logs and pictures: $WORK"
exit $BAD
