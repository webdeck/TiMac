#!/bin/bash
# Makes a DSDD disk that boots MDOS 7.46 (boot ROM 2.00) and runs GPL mode: &TI1 for the TI title screen, &TI2 for
# the 80-column menu. Usage: make-gpl-disk.sh <MDOS 7.46 folder> <output.dsk> [module disk and files…]
# For example: make-gpl-disk.sh library/disks/COLLECT/MDOS746DIS gpl.dsk library/disks/COLLECT/Geneve/genevecarts/MODULE06.dsk PARSEC PARSEC1 PARSEC2 PARSEC3
set -e
xdm99="python3 ${XDM99:-$HOME/src/xdt99/xdm99.py}"
mdos=$1 out=$2; shift 2
rm -f "$out"
$xdm99 "$out" -X DSDD -n GPL
$xdm99 "$out" -t -a "$mdos"/MDOS/SYSTEM-SYS "$mdos"/EPROM/LOAD-MFM "$mdos"/GPL740/{GPL,GPM,GPN,GPO,GPP,MYGPL,MYGPM,MYGPN,MYGPO,MYGPP}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
printf 'TIMODE2\nA:MYGPL\n' > "$tmp/ti1"; printf 'TIMODE2\nA:GPL\n' > "$tmp/ti2"
$xdm99 "$out" -a "$tmp/ti1" -f DV80 -n TI1
$xdm99 "$out" -a "$tmp/ti2" -f DV80 -n TI2
if [ $# -gt 1 ]; then
    modules=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); shift
    (cd "$tmp" && $xdm99 "$modules" -t -e "$@")
    $xdm99 "$out" -t -a "$tmp"/*.tfi
fi
