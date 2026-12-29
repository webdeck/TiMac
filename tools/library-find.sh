#!/bin/sh
# Looks up library files by name, title, old path or anything else a search finds. See docs/library.md.
# Usage: tools/library-find.sh <words> [library folder]
cd "$(dirname "$0")/.." || exit 1
[ -n "$1" ] || { sed -n '2,3p' "$0"; exit 1; }
db="${2:-library}/Library.sqlite"
[ -f "$db" ] || { echo "$db isn't there: open the folder in TiMac's Library window first"; exit 1; }
# As the app does: every word, the last one as a beginning. Quotes in SQL and FTS5 are doubled.
words=$(printf '%s' "$1" | tr -cs '[:alnum:]' ' ' | sed 's/^ *//; s/ *$//; s/[^ ][^ ]*/"&"/g')
[ -n "$words" ] || { echo "Give a word to look for"; exit 1; }
like=$(printf '%s' "$1" | sed "s/'/''/g")
sqlite3 -readonly -separator '	' "$db" "
    SELECT kind, path, title, source FROM items
    WHERE missing = 0 AND (instr(lower(path), lower('$like')) OR instr(lower(source), lower('$like')) OR instr(lower(identical), lower('$like'))
        OR id IN (SELECT item FROM set_items JOIN sets ON sets.id = set_id WHERE state = 'accepted' AND instr(lower(name), lower('$like'))))
    UNION
    SELECT kind, path, title, source FROM (SELECT items.* FROM search JOIN items ON items.id = search.rowid
        WHERE search MATCH '{title file contents labels notes} : ($words*)' AND missing = 0 ORDER BY bm25(search, 20, 10, 5, 5, 5, 1) LIMIT 40)"
