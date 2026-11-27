#!/bin/bash
#
# Test of the built-in TIPI from the TI (docs/tipi.md, "Testing the built-in TIPI"): puts the
# Extended BASIC programs in tools/tipi-xb into the TIPI folder with their test files, starts
# the network partners, waits while you run the programs, then checks what they wrote.
#
# Before running: as for tools/test-tipi-web.sh (built-in TIPI on, a TIPI folder inside build/),
# plus Extended BASIC at * READY *. Needs internet access (example.com, jsonplaceholder).
#
# Usage: [KEEP=1] tools/test-tipi-xb.sh   (KEEP leaves the files for a look) then, in Extended BASIC, as it prints:
#   OLD TIPI.TESTDIR.T1/b99  RUN    (then T2 to T5 the same way, in that order)
#   CALL FILES(1)  NEW  OLD TIPI.TESTDIR.T6/b99  RUN    (then CALL FILES(3) NEW to restore)
# T5 loads tools/tipi-xb/L2TEST.a99 (assembled here with the bundled xas99) to call the
# DSR's level 2 subprograms; T6 needs a disk controller (CALL FILES goes to it).
#

set -o nounset -o pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
RUNTIME=$ROOT/build/tipi-runtime
PY=$RUNTIME/python/bin/python3
[ -x "$PY" ] || { echo "$RUNTIME is missing. Run tools/build-tipi-runtime.sh first."; exit 1; }
pid=$(lsof -tiTCP@127.0.0.1:9900 -sTCP:LISTEN 2>/dev/null | head -1)
[ -n "$pid" ] || { echo "Nothing is listening on 127.0.0.1:9900. Is the built-in TIPI on?"; exit 1; }
log=$(lsof -p "$pid" 2>/dev/null | awk '$4 ~ /^1/ && $NF ~ /\/log\/tipiweb\.out$/ {print $NF; exit}')
[ -n "$log" ] || { echo "The web UI on 9900 isn't the built-in TIPI (no log/tipiweb.out)."; exit 1; }
H=$(dirname "$(dirname "$log")")
case "$H" in
  "$ROOT"/build/*) ;;
  *) echo "The TIPI folder is $H. Choose a folder inside $ROOT/build/ in Settings > TIPI first."; exit 1 ;;
esac
D=$H/tipi_disk
[ -e "$D/TESTDIR" ] || [ -e "$D/NTXT" ] && { echo "$D/TESTDIR or NTXT exists; remove it first."; exit 1; }

echo "TIPI folder: $H"
WORK=$(mktemp -d)
cp "$H/tipi.config" "$WORK/tipi.config.orig"
cleanup() {
  [ -n "${partners:-}" ] && { kill "$partners"; wait "$partners"; } 2>/dev/null
  [ -n "${KEEP:-}" ] && { echo "KEEP set: left TESTDIR, NTXT, the results and tipi.config"; return; }
  rm -rf "$D/TESTDIR" "$D/NTXT" "$D"/RESULT[1-6] "$D/AFTER" "$H/.tipivars/XBT"
  cp "$WORK/tipi.config.orig" "$H/tipi.config"
  rm -rf "$WORK"
}
trap cleanup EXIT

# Test files, made here: no images in the repository
mkdir -p "$D/TESTDIR" "$D/NTXT"
cp "$ROOT"/tools/tipi-xb/T?.b99 "$D/TESTDIR/"
printf 'LINE ONE\r\nLINE TWO\r\n' >"$D/TESTDIR/HELLO.txt"
printf 'A%.0s' $(seq 200) >"$D/TESTDIR/BIN.dat"
printf 'LONG NAME OK\n' >"$D/TESTDIR/A_VERY_LONG_FILENAME.txt"
printf 'NO EXT TEXT\n' >"$D/NTXT/NOTE"
# level 2: DSK1 = a folder with .sectors, DSK2 = a plain folder, DSK3 = file and directory calls
xdm() { "$PY" "$RUNTIME/xdt99/xdm99.py" "$@" >/dev/null; }
mkdir -p "$D/TESTDIR/L2SEC" "$D/TESTDIR/L2GEN" "$D/TESTDIR/L2FS/SUB"
xdm "$D/TESTDIR/L2SEC/.sectors" --initialize 360 -n L2DISK
printf 'IN SUB\n' >"$WORK/insub"
xdm -T "$WORK/insub" -f DIS/VAR80 -n INSUB -o "$D/TESTDIR/L2FS/SUB/INSUB"
cp "$D/TESTDIR/L2FS/SUB/INSUB" "$D/TESTDIR/L2GEN/GENFILE"
"$PY" "$RUNTIME/xdt99/xas99.py" -R "$ROOT/tools/tipi-xb/L2TEST.a99" -o "$WORK/L2TEST.obj" || exit 1
xdm -T "$WORK/L2TEST.obj" -f DIS/FIX80 -n L2TEST -o "$D/TESTDIR/L2TEST"
sed -i '' 's/^DSK1_DIR=.*/DSK1_DIR=/; s/^AUTO=.*/AUTO=off/; s/^NATIVE_TEXT_DIRS=.*/NATIVE_TEXT_DIRS=/' "$H/tipi.config"

python3 "$ROOT/tools/tipi-xb/partners.py" "$WORK/partners.log" &
partners=$!
started=$(date "+%Y-%m-%d %H:%M:%S")

echo "In Extended BASIC, run each program after the one before prints DONE:"
for t in 1 2 3 4 5; do echo "  OLD TIPI.TESTDIR.T$t/b99    then RUN    (prints DONE$t)"; done
echo "  CALL FILES(1)    NEW    OLD TIPI.TESTDIR.T6/b99    RUN    (prints DONE6)"
echo "  CALL FILES(3)    NEW    (restores the default)"
echo "Waiting up to 20 minutes for RESULT6..."
for _ in $(seq 600); do grep -q DONE "$D/RESULT6" 2>/dev/null && break; sleep 2; done

passed=0
failed=0
# expect <file> <extended regex for one line of it>
expect() {
  if [ -f "$1" ] && tr -d '\r' <"$1" | grep -E -- "$2" >/dev/null; then
    passed=$((passed + 1)); printf "  ok    %s: %s\n" "$(basename "$1")" "$2"
  else
    failed=$((failed + 1)); printf "  FAIL  %s: %s\n" "$(basename "$1")" "$2"
  fi
}
none() {
  if [ -f "$1" ] && ! tr -d '\r' <"$1" | grep '^ERR' >/dev/null; then
    passed=$((passed + 1)); printf "  ok    %s: no errors\n" "$(basename "$1")"
  else
    failed=$((failed + 1)); printf "  FAIL  %s: %s\n" "$(basename "$1")" "$(tr -d '\r' <"$1" 2>/dev/null | grep '^ERR' | head -3 | tr '\n' ' ')"
  fi
}

echo "T1: devices and files"
R=$D/RESULT1
none "$R"
expect "$R" '^CLOCK [1-7],[0-9]{2}/[0-9]{2}/[0-9]{2},'
expect "$R" '^ST '
expect "$R" '^CF DSK1_DIR=TESTDIR$'
expect "$R" '^DV80 REC ONE/REC TWO$'
expect "$R" '^REL +30 +R3$'
expect "$R" '^TXT LINE ONE/LINE TWO$'
expect "$R" '^BIN +128 +AAAA$'
expect "$R" '^DSK1 LINE ONE$'
expect "$R" '^CAT A_VERY`JQ3 '
expect "$R" '^VARS VAL ONE$'
expect "$R" '^HTTP .*doctype'
expect "$R" '^TCP +[0-9]+ +HTTP/1'
expect "$R" '^UDP +[0-9]+ +ECHO PING TI$'
expect "$R" '^SRV +[0-9]+ +HELLO TI'
expect "$R" '^LONG LONG NAME OK$'
expect "$R" '^DONE$'
expect "$WORK/partners.log" "^tcp got b'BYE FROM TI"
# by time: tipi.log rotates at 1 MB, into tipi.log.1
cat "$H"/log/tipi.log.1 "$H"/log/tipi.log 2>/dev/null | awk -v t="$started" '($1 " " substr($2, 1, 8)) >= t' >"$WORK/tipi.log"
expect "$WORK/tipi.log" 'LogFile .*XB LOG TEST'
expect "$WORK/tipi.log" 'skipping PDF conversion'
expect "$D/AFTER" '^REBOOT OK$'

echo "T2: JSON, URI1, native files"
R=$D/RESULT2
none "$R"
expect "$R" '^JSON delectus aut autem$'
expect "$R" '^URI1 2$'
expect "$R" '^NTXT NO EXT TEXT$'
expect "$R" '^DONE$'
expect "$D/TESTDIR/RAW" '^RAW BYTES'
expect "$D/NTXT/NEW" '^TEXT IN NTXT$'

echo "T3, T4: CS1 and AUTO"
none "$D/RESULT3"
expect "$D/RESULT3" '^CS1 CASSETTE +42 *$'
none "$D/RESULT4"
expect "$D/RESULT4" '^AUTO LINE ONE$'

echo "T5: level 2 subprograms (L2TEST)"
R=$D/RESULT5
none "$R"
for n in $(seq 0 15); do expect "$R" "^L2 +$n +0 *\$"; done
expect "$R" '^VOL1 L2DISK +$'
expect "$R" '^GEN +1440 *$'
expect "$R" '^DI +1 +1 *$'
expect "$R" '^DI +3 +2 *$'
expect "$R" '^DI +5 +128 *$'
L=$D/TESTDIR/L2FS
sector100() { dd if="$D/TESTDIR/L2SEC/.sectors" bs=256 skip=100 count=1 2>/dev/null | xxd -p | tr -d '\n'; }
check_cond() { if eval "$2"; then passed=$((passed + 1)); printf "  ok    %s\n" "$1"; else failed=$((failed + 1)); printf "  FAIL  %s\n" "$1"; fi; }
check_cond "sector 100 written" '[ "$(sector100)" = "$(printf "a55a%.0s" $(seq 128))" ]'
check_cond "directories created, renamed and deleted" '[ ! -e "$L/NEWDIR" ] && [ ! -e "$L/RENDIR" ]'
check_cond "DOUT renamed to DREN" '[ ! -e "$L/DOUT" ] && [ -f "$L/DREN" ]'
check_cond "DREN protected" '[ $(( 0x$(xxd -s 10 -l 1 -p "$L/DREN") & 0x08 )) -ne 0 ]'
check_cond "DREN holds the block written" '[ "$(dd if="$L/DREN" bs=1 skip=128 count=10 2>/dev/null)" = "DOUT DATA!" ]'

echo "T6: CALL FILES"
R=$D/RESULT6
none "$R"
expect "$R" '^TOP +15331 *$'
expect "$R" '^OPEN3 LINE ONE/LONG NAME OK$'

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
