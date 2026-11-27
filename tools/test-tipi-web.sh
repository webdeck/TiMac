#!/bin/bash
#
# Smoke test of the built-in TIPI's web UI (docs/tipi.md, "Built-in TIPI"): drives every route
# of http://127.0.0.1:9900 and checks what each one did in the TIPI folder.
#
# Before running:
#   1. tools/build-tipi-runtime.sh <TIPI checkout>, then build and run the app.
#   2. Settings > TIPI: Enable TIPI, Use the built-in TIPI, and Choose Folder… a folder inside
#      build/ (for example build/tipi-test-home). The script refuses any other folder, since it
#      creates, renames, restores and deletes files there.
#
# Usage: tools/test-tipi-web.sh
#

set -o nounset -o pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
B=http://127.0.0.1:9900
RUNTIME=$ROOT/build/tipi-runtime
PY=$RUNTIME/python/bin/python3

# The TIPI folder: where the web UI's output goes (TIPILocalServer writes it to <folder>/log)
pid=$(lsof -tiTCP@127.0.0.1:9900 -sTCP:LISTEN 2>/dev/null | head -1)
[ -n "$pid" ] || { echo "Nothing is listening on 127.0.0.1:9900. Is the built-in TIPI on?"; exit 1; }
log=$(lsof -p "$pid" 2>/dev/null | awk '$4 ~ /^1/ && $NF ~ /\/log\/tipiweb\.out$/ {print $NF; exit}')
[ -n "$log" ] || { echo "The web UI on 9900 isn't the built-in TIPI (no log/tipiweb.out)."; exit 1; }
H=$(dirname "$(dirname "$log")")
case "$H" in
  "$ROOT"/build/*) ;;
  *) echo "The TIPI folder is $H. Choose a folder inside $ROOT/build/ in Settings > TIPI first."; exit 1 ;;
esac
[ -x "$PY" ] || { echo "$RUNTIME is missing. Run tools/build-tipi-runtime.sh first."; exit 1; }

echo "TIPI folder: $H"
D=$H/tipi_disk
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cp "$H/tipi.config" "$WORK/tipi.config.orig" 2>/dev/null

# Test files, made here: no disk images in the repository
F=$WORK/fx
mkdir -p "$F"
printf '10 PRINT "UPLOADED"\n20 END\n' >"$F/UPL.b99"
printf 'HELLO TEXT\n' >"$F/NOTE.txt"
printf 'DISK FILE ONE\n' >"$F/d1.txt"
"$PY" "$RUNTIME/xdt99/xdm99.py" "$F/WEBDSK.dsk" --initialize 360 -n WEBDSK >/dev/null
"$PY" "$RUNTIME/xdt99/xdm99.py" "$F/WEBDSK.dsk" -a "$F/d1.txt" -n D1 -f DIS/VAR80 >/dev/null
(cd "$F" && tar -czf bogus-backup.tar.gz NOTE.txt)

passed=0
failed=0
exceptions() { grep -c "Exception on" "$log"; }

# check <name> <expected codes> <condition, run after the request> -- <curl arguments>
check() {
  local label=$1 want=$2 cond=$3; shift 4
  local before=$(exceptions)
  local code=$(curl -s -o "$WORK/body" -w '%{http_code}' "$@")
  local why=""
  [[ " $want " == *" $code "* ]] || why="HTTP $code"
  [ "$(exceptions)" -gt "$before" ] && why="${why:+$why, }exception in $log"
  if [ -z "$why" ] && ! eval "$cond"; then why="check failed: $cond"; fi
  if [ -z "$why" ]; then
    passed=$((passed + 1)); printf "  ok    %s\n" "$label"
  else
    failed=$((failed + 1)); printf "  FAIL  %s (%s)\n" "$label" "$why"
  fi
}
body() { grep -q -- "$1" "$WORK/body"; }
waitfor() { for _ in $(seq 20); do eval "$1" && return 0; sleep 0.5; done; return 1; }

# a leftover from an earlier run
curl -s -o /dev/null -d path= -d selected=WEBTEST $B/delete

echo "Pages"
check "home redirects"         "302"  'true' -- $B/
check "files"                  "200"  'body TIPICFG' -- $B/files
check "static CSS"             "200"  'body bootstrap' -- $B/bootstrap/css/bootstrap.min.css
check "static font"            "200"  'true' -- $B/bootstrap-icons/font/fonts/bootstrap-icons.woff2
check "about"                  "200"  'body "Version"' -- $B/about
check "service log"            "200"  'body TipiService' -- $B/logs
check "OS log (tipi.log here)" "200"  'body TipiService' -- $B/oslogs
check "PI.CONFIG"              "200"  'body TIPI_NAME' -- $B/piconfig
check "emulation"              "200"  'true' -- $B/emulation
check "reboot page"            "200"  'true' -- $B/rebootnow
check "shutdown page"          "200"  'true' -- $B/shutdownnow

echo "Files"
check "new folder"             "302"  '[ -d "$D/WEBTEST" ]' -- -d path= -d newdir=WEBTEST $B/newdir
check "upload native files"    "302"  '[ -f "$D/WEBTEST/UPL.b99" ] && [ -f "$D/WEBTEST/NOTE.txt" ]' -- \
  -F path=/WEBTEST -F upload_file=@"$F/UPL.b99" -F upload_file=@"$F/NOTE.txt" $B/uploadFile
check "upload .dsk (extracted)" "302" 'waitfor "[ -f \"$D/WEBTEST/WEBDSK/D1\" ] && [ -f \"$D/WEBTEST/WEBDSK/.sectors\" ]"' -- \
  -F path=/WEBTEST -F upload_file=@"$F/WEBDSK.dsk" $B/uploadFile
check "folder listing"         "200"  'body "UPL/b99" && body WEBDSK' -- $B/files/WEBTEST
check "download"               "200"  'body "HELLO TEXT"' -- $B/WEBTEST/NOTE.txt
check "search"                 "200"  'body WEBDSK' -- -G -d globpat='*' -d matchpaths=on -d type_program=on -d type_dv80=on $B/search
check "TIFILES convert (no-op on text)" "302" '[ "$(cat "$D/WEBTEST/NOTE.txt")" = "HELLO TEXT" ]' -- \
  -d path=/WEBTEST -d selected=NOTE/txt $B/tifiles

echo "BASIC editor (xbas99)"
check "open"                   "200"  'body UPLOADED' -- -G --data-urlencode file_name=/WEBTEST/UPL.b99 -d path=/WEBTEST $B/edit_basic_file
check "save"                   "200"  'grep -q EDITED "$D/WEBTEST/UPL.b99"' -- \
  --data-urlencode file_name=/WEBTEST/UPL.b99 --data-urlencode $'file_contents=10 PRINT "EDITED"\n20 END\n' \
  -d rp=/files/WEBTEST $B/save_basic_file
check "new"                    "200"  'body textarea' -- -d path=/WEBTEST -d file=NEWPROG.b99 $B/new_basic_file
check "rename"                 "302"  '[ -f "$D/WEBTEST/RENAMED.b99" ] && [ ! -e "$D/WEBTEST/UPL.b99" ]' -- \
  -d path=/WEBTEST -d originalFilename=UPL.b99 -d newFilename=RENAMED.b99 $B/update-filename

echo "Mapping"
check "map DSK1"               "302"  'grep -q "^DSK1_DIR=WEBTEST.WEBDSK$" "$H/tipi.config"' -- -d path=/WEBTEST -d selected=WEBDSK $B/mapdsk1
check "unmap DSK1"             "302"  'grep -q "^DSK1_DIR=$" "$H/tipi.config"' -- -d path=/WEBTEST $B/unmapdsk1
check "map CS1"                "302"  'grep -q "^CS1_FILE=WEBTEST.NOTE$" "$H/tipi.config"' -- -d path=/WEBTEST -d selected=NOTE $B/mapcs1
check "unmap CS1"              "302"  'grep -q "^CS1_FILE=$" "$H/tipi.config"' -- -d path=/WEBTEST $B/unmapcs1

echo "Settings"
check "PI.CONFIG save"         "200"  'grep -q "^TIPI_NAME=WEBTEST$" "$H/tipi.config"' -- -d TIPI_NAME=WEBTEST $B/piconfig-update
check "emulation save"         "302"  '[ -f "$H/.emulation" ]' -- -d enabled=true $B/emulation-update
check "reboot request (dropped)"   "200" 'true' -- -X POST $B/rebootnow
check "shutdown request (dropped)" "200" 'true' -- -X POST $B/shutdownnow

echo "Backup and restore"
before=$(ls "$H"/tipi-backup-*.tar.gz 2>/dev/null)
check "backup"                 "302"  'waitfor "[ -n \"\$(comm -13 <(echo \"$before\") <(ls \"$H\"/tipi-backup-*.tar.gz 2>/dev/null))\" ]"' -- -X POST $B/backupnow
archive=$(comm -13 <(echo "$before") <(ls "$H"/tipi-backup-*.tar.gz 2>/dev/null) | head -1)
name=$(basename "${archive:-none}")
check "archive contents"       "200"  'tar -tzf "$archive" | grep -q "^tipi_disk/WEBTEST/RENAMED.b99$" && ! tar -tzf "$archive" | grep -q "TIPICF\|tipi_disk/NET"' -- $B/backup
check "backup listed"          "200"  'body "$name"' -- $B/backup
rm "$D/WEBTEST/RENAMED.b99"
check "restore"                "302"  'waitfor "[ -f \"$D/WEBTEST/RENAMED.b99\" ]"' -- -d backup_file="$name" $B/restorenow
check "restore reported"       "200"  'body completed' -- $B/backup
check "upload backup"          "302"  '[ -f "$H/bogus-backup.tar.gz" ]' -- -F upload_file=@"$F/bogus-backup.tar.gz" $B/backupul
check "restore without tipi_disk refused" "302" 'sleep 2.5; [ ! -e "$H/NOTE.txt" ]' -- -d backup_file=bogus-backup.tar.gz $B/restorenow
check "refusal reported"       "200"  'body "invalid tipi archive"' -- $B/backup
check "restore outside folder refused" "302" 'sleep 2.5; true' -- -d backup_file=../../../../etc/hosts $B/restorenow
check "refusal reported"       "200"  'body "invalid tipi archive"' -- $B/backup
check "delete backup"          "302"  '[ ! -e "$H/bogus-backup.tar.gz" ]' -- -d backup_file=bogus-backup.tar.gz $B/delete-backup
check "delete backup"          "302"  '[ ! -e "$archive" ]' -- -d backup_file="$name" $B/delete-backup

echo "Clean up"
check "delete folder"          "302"  '[ ! -e "$D/WEBTEST" ]' -- -d path= -d selected=WEBTEST $B/delete
[ -f "$WORK/tipi.config.orig" ] && cp "$WORK/tipi.config.orig" "$H/tipi.config"

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
