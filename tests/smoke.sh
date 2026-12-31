#!/usr/bin/env bash
# Smoke tests for open-files. Fixture /proc tree + one live deleted-file test.
# ok() deliberately receives the exit status of a condition.
# shellcheck disable=SC2319
set -u

here=$(cd "$(dirname "$0")/.." && pwd)
bin="$here/open-files"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
# ok DESCRIPTION CONDITION-EXIT-CODE
ok() {
    if [[ $2 -eq 0 ]]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL: %s\n' "$1"
    fi
}
contains() { [[ $1 == *"$2"* ]]; }
not_contains() { [[ $1 != *"$2"* ]]; }

# ---- fixture /proc -------------------------------------------------------
proc="$tmp/proc"
mkdir -p "$proc"
data="$tmp/data"
mkdir -p "$data/subdir"
head -c 300000 /dev/zero > "$data/big.log"
head -c 5000 /dev/zero > "$data/small.txt"
head -c 1234 /dev/zero > "$data/notes.txt"

# mkproc PID COMM UID
mkproc() {
    mkdir -p "$proc/$1/fd" "$proc/$1/fdinfo"
    printf '%s\n' "$2" > "$proc/$1/comm"
    printf 'Name:\t%s\nUid:\t%s\t%s\t%s\t%s\n' "$2" "$3" "$3" "$3" "$3" \
        > "$proc/$1/status"
    printf '%s\0%s\0' "$2" "--serve" > "$proc/$1/cmdline"
}
# mkfd PID FD TARGET FLAGS(octal)
mkfd() {
    ln -s "$3" "$proc/$1/fd/$2"
    printf 'pos:\t0\nflags:\t%s\n' "$4" > "$proc/$1/fdinfo/$2"
}

mkproc 100 nginx 0
mkfd 100 3 "$data/big.log" 0100000
mkfd 100 4 "/var/log/app.log (deleted)" 0100001
mkfd 100 5 "socket:[12345]" 02
mkfd 100 6 "pipe:[999]" 00
mkfd 100 7 "$data/subdir" 040000
mkfd 100 8 "/dev/null" 02
mkfd 100 9 "$data/small.txt" 0100002

mkproc 200 postgres 999
mkfd 200 3 "$data/big.log" 0100000
mkfd 200 4 "anon_inode:[eventfd]" 02
mkfd 200 5 "/var/lib/db/base (deleted)" 0100002

mkproc 300 bash 1000
mkfd 300 0 "/dev/null" 02
mkfd 300 3 "$data/notes.txt" 0100000

run() { "$bin" --proc "$proc" "$@"; }

# ---- default view: files + dirs only ------------------------------------
out=$(run); code=$?
ok "default exit 0" "$([[ $code -eq 0 ]]; echo $?)"
contains "$out" "big.log"; ok "default shows big file" $?
contains "$out" "DELETED"; ok "deleted flagged" $?
contains "$out" "subdir"; ok "directory shown" $?
not_contains "$out" "socket:["; ok "socket hidden by default" $?
not_contains "$out" "pipe:["; ok "pipe hidden by default" $?
not_contains "$out" "/dev/null"; ok "device hidden by default" $?
contains "$out" "Showing 7 of 7"; ok "summary counts 7" $?
contains "$out" "2 deleted"; ok "summary deleted count" $?
contains "$out" "root"; ok "uid 0 resolved to root" $?
# largest first: big.log row before small.txt row
first_big=$(printf '%s\n' "$out" | grep -n 'big.log' | head -1 | cut -d: -f1)
first_small=$(printf '%s\n' "$out" | grep -n 'small.txt' | head -1 | cut -d: -f1)
ok "sort size desc" "$([[ $first_big -lt $first_small ]]; echo $?)"
# modes: r for fd3, w for deleted fd4, rw for fd9
contains "$out" " w    file"; ok "write mode parsed" $?
contains "$out" " rw   file"; ok "rw mode parsed" $?

# ---- --all / --type ------------------------------------------------------
out=$(run --all); code=$?
contains "$out" "socket:[12345]"; ok "--all shows socket" $?
contains "$out" "anon_inode:[eventfd]"; ok "--all shows anon" $?
contains "$out" "Showing 12 of 12"; ok "--all counts 12" $?
out=$(run --type socket)
contains "$out" "socket:[12345]"; ok "--type socket" $?
contains "$out" "Showing 1 of 1"; ok "--type socket count" $?
out=$(run --type device)
contains "$out" "Showing 2 of 2"; ok "--type device count" $?

# ---- filters -------------------------------------------------------------
out=$(run --deleted-only)
contains "$out" "app.log"; ok "deleted-only app.log" $?
contains "$out" "Showing 2 of 2"; ok "deleted-only count" $?
out=$(run --process NGINX)
contains "$out" "Showing 4 of 4"; ok "process filter ci" $?
out=$(run --pid 200,300)
contains "$out" "postgres"; ok "pid list postgres" $?
not_contains "$out" "nginx"; ok "pid list excludes nginx" $?
out=$(run --user root)
contains "$out" "nginx"; ok "user root" $?
not_contains "$out" "postgres"; ok "user root excludes others" $?
out=$(run --user 999)
contains "$out" "postgres"; ok "user by uid" $?
out=$(run "BIG.LOG")
contains "$out" "Showing 2 of 2"; ok "positional path substring ci" $?
out=$(run --exclude-path big.log --exclude-path small)
not_contains "$out" "big.log"; ok "exclude-path" $?
out=$(run --min-size 100K)
contains "$out" "Showing 2 of 2"; ok "min-size 100K" $?
out=$(run --min-size 400000); code=$?
ok "min-size no match exit 1" "$([[ $code -eq 1 ]]; echo $?)"
contains "$out" "No open files matched"; ok "no match message" $?

# ---- top / sort ----------------------------------------------------------
out=$(run --top 2)
contains "$out" "Showing 2 of 7"; ok "top limits rows, summary whole" $?
out=$(run --sort pid --top 0 --quiet)
first_line=$(printf '%s\n' "$out" | head -1)
ok "sort pid first is pid100 fd3" "$([[ $first_line == *big.log ]]; echo $?)"
out=$(run --sort size --reverse --top 1 --quiet)
ok "reverse smallest/unknown first" "$([[ $out == *"(deleted)"* || $out == *"app.log"* || $out == *"base"* ]]; echo $?)"
out=$(run --sort path --top 1 --quiet)
ok "sort path first" "$([[ $out == *"/data/big.log" ]]; echo $?)"

# ---- detail --------------------------------------------------------------
out=$(run --detail --pid 100)
contains "$out" "nginx --serve"; ok "detail cmdline" $?

# ---- JSON ----------------------------------------------------------------
out=$(run --json --top 0); code=$?
ok "json exit 0" "$([[ $code -eq 0 ]]; echo $?)"
printf '%s' "$out" > "$tmp/out.json"
python3 - "$tmp/out.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
files = d["files"]; s = d["summary"]
assert len(files) == 7, len(files)
assert s == {"matched": 7, "shown": 7, "processes": 3, "deleted": 2,
             "deleted_bytes": 0, "skipped_processes": 0}, s
big = [f for f in files if f["path"].endswith("big.log")]
assert len(big) == 2 and all(f["size_bytes"] == 300000 for f in big)
assert {f["mode"] for f in big} == {"r"}
deleted = [f for f in files if f["deleted"]]
assert len(deleted) == 2
assert all(f["size_bytes"] is None for f in deleted)  # fixture targets gone
assert {f["path"] for f in deleted} == {"/var/log/app.log", "/var/lib/db/base"}
nginx = [f for f in files if f["process"] == "nginx"][0]
assert nginx["user"] == "root" and nginx["uid"] == 0
assert nginx["command"] == "nginx --serve"
PY
ok "json structure + values" $?

out=$(run --json --process nosuchproc); code=$?
ok "json no match exit 1" "$([[ $code -eq 1 ]]; echo $?)"
contains "$out" '"files": []'; ok "json empty array" $?

# ---- CSV / quiet ---------------------------------------------------------
out=$(run --csv --top 0)
lines=$(printf '%s\n' "$out" | wc -l)
ok "csv header + 7 rows" "$([[ $lines -eq 8 ]]; echo $?)"
contains "$out" "100,nginx,root,3,r,file,0,300000,"; ok "csv row values" $?
out=$(run --quiet --deleted-only)
lines=$(printf '%s\n' "$out" | wc -l)
ok "quiet deleted 2 lines" "$([[ $lines -eq 2 ]]; echo $?)"

# ---- by-process ----------------------------------------------------------
out=$(run --by-process)
contains "$out" "nginx"; ok "by-process nginx" $?
contains "$out" "Showing 3 of 3 process(es), 7 open file(s)"; ok "by-process summary" $?
# nginx total: big 300000 + small 5000 + subdir (dir size varies) -> >= 305000
out=$(run --by-process --json)
printf '%s' "$out" > "$tmp/byproc.json"
python3 - "$tmp/byproc.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
procs = {p["pid"]: p for p in d["processes"]}
assert procs[100]["files"] == 4 and procs[100]["deleted"] == 1
assert procs[100]["total_bytes"] >= 305000
assert procs[200]["files"] == 2 and procs[200]["deleted"] == 1
assert procs[200]["total_bytes"] == 300000
assert procs[300]["files"] == 1 and procs[300]["total_bytes"] == 1234
assert d["summary"]["processes"] == 3
# sorted by total desc: nginx first
assert d["processes"][0]["pid"] == 100
PY
ok "by-process json aggregation" $?
out=$(run --by-process --csv)
lines=$(printf '%s\n' "$out" | wc -l)
ok "by-process csv rows" "$([[ $lines -eq 4 ]]; echo $?)"

# ---- colour --------------------------------------------------------------
out=$(run --color --deleted-only)
contains "$out" $'\033[1;31m'; ok "colour on deleted" $?
out=$(NO_COLOR=1 run --deleted-only)
not_contains "$out" $'\033['; ok "NO_COLOR honoured" $?

# ---- usage errors --------------------------------------------------------
run --sort bogus >/dev/null 2>&1; code=$?
ok "bad sort exit 2" "$([[ $code -eq 2 ]]; echo $?)"
run --type bogus >/dev/null 2>&1; code=$?
ok "bad type exit 2" "$([[ $code -eq 2 ]]; echo $?)"
run --all --type file >/dev/null 2>&1; code=$?
ok "--all + --type exit 2" "$([[ $code -eq 2 ]]; echo $?)"
run --top -1 >/dev/null 2>&1; code=$?
ok "bad top exit 2" "$([[ $code -eq 2 ]]; echo $?)"
run --min-size 12X >/dev/null 2>&1; code=$?
ok "bad min-size exit 2" "$([[ $code -eq 2 ]]; echo $?)"
run --pid abc >/dev/null 2>&1; code=$?
ok "bad pid exit 2" "$([[ $code -eq 2 ]]; echo $?)"
"$bin" --proc "$tmp/nope" >/dev/null 2>&1; code=$?
ok "missing proc exit 2" "$([[ $code -eq 2 ]]; echo $?)"
run --bogus >/dev/null 2>&1; code=$?
ok "unknown option exit 2" "$([[ $code -eq 2 ]]; echo $?)"
out=$("$bin" --help); code=$?
ok "help exit 0" "$([[ $code -eq 0 ]]; echo $?)"
contains "$out" "Usage:"; ok "help text" $?
out=$("$bin" --version)
contains "$out" "open-files 1.0.0"; ok "version" $?

# ---- empty proc ----------------------------------------------------------
mkdir -p "$tmp/emptyproc"
out=$("$bin" --proc "$tmp/emptyproc" --json); code=$?
ok "empty proc exit 1" "$([[ $code -eq 1 ]]; echo $?)"
contains "$out" '"files": []'; ok "empty proc json []" $?

# ---- live: real process holding a deleted file ---------------------------
live="$tmp/live.log"
head -c 200000 /dev/zero > "$live"
bash -c 'exec 3<>"$1"; sleep 10' _ "$live" &
holder=$!
sleep 0.5
rm -f "$live"
out=$("$bin" --pid "$holder" --deleted-only); code=$?
ok "live deleted exit 0" "$([[ $code -eq 0 ]]; echo $?)"
contains "$out" "DELETED"; ok "live deleted flagged" $?
contains "$out" "live.log"; ok "live deleted path" $?
contains "$out" "195.3 KiB"; ok "live deleted size known" $?
contains "$out" "1 deleted holding 195.3 KiB"; ok "live deleted bytes summary" $?
kill "$holder" 2>/dev/null
wait "$holder" 2>/dev/null

# ---- live: real /proc does not crash -------------------------------------
"$bin" --top 5 >/dev/null 2>&1; code=$?
ok "real /proc exit 0 or 1" "$([[ $code -le 1 ]]; echo $?)"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ $fail -eq 0 ]]
