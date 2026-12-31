# open-files

List the files processes are holding open, straight from `/proc` —
largest first, with deleted-but-still-open files flagged. Pure Bash +
coreutils, read-only, no `lsof` required.

## Why

`df` says the disk is full, `du` cannot find the space: the classic
cause is a log file that was deleted (or rotated away) while a process
still holds it open. The space is only freed when that process closes
the file. `open-files --deleted-only` names the process, the path, and
how much space it is holding hostage:

```
$ open-files --deleted-only
PID     PROCESS          USER            FD MODE TYPE           SIZE FLAGS    PATH
63140   sleep            root             3 rw   file        5.0 MiB DELETED  /tmp/app.log

Showing 1 of 1 open file(s) from 1 process(es), 1 deleted holding 5.0 MiB. 1 process(es) unreadable (try sudo).
```

(Real output: a 5 MiB file deleted while a process held it open. The
fix is to restart/reload that process, or truncate via
`/proc/<pid>/fd/<fd>` — this tool only reports, it never touches
anything.)

## Install

```sh
git clone https://github.com/ardi969/open-files.git
cd open-files
chmod +x open-files
# optionally: cp open-files ~/bin/   (or anywhere on your PATH)
```

Requires Bash 4.4+ and GNU coreutils (`stat`, `readlink`, `sort`).
Linux only — it reads `/proc`.

## Usage

```sh
open-files                          # files + dirs, largest first, top 50
open-files --deleted-only           # only deleted-but-open files
open-files /var/log                 # path contains /var/log
open-files --process nginx          # one process (substring, any case)
open-files --pid 1234,5678          # specific PIDs
open-files --user www-data          # one user's processes
open-files --min-size 100M          # only big files
open-files --all                    # + sockets, pipes, anon inodes, devices
open-files --type socket            # only one type
open-files --by-process             # one row per process
open-files --json                   # machine-readable, with summary
open-files --csv > open.csv
sudo open-files                     # see other users' processes too
```

Example (real output on a small VM):

```
$ open-files --top 8
PID     PROCESS          USER            FD MODE TYPE           SIZE FLAGS    PATH
17      systemd-journal  root            19 rw   file        8.0 MiB -        /var/log/journal/a6ff702bd0c54396890460ffeae116c7/system.journal
1       systemd          root             9 r    file      134.6 KiB -        /usr/lib/systemd/systemd-executor
1       systemd          root             7 r    dir             0 B -        /sys/fs/cgroup
1       systemd          root             14 r    file            0 B -        /proc/1/mountinfo
1       systemd          root             18 rw   file            0 B -        /sys/fs/cgroup/init.scope/memory.pressure
17      systemd-journal  root             8 r    file            0 B -        /proc/sys/kernel/hostname
17      systemd-journal  root             13 rw   file            0 B -        /sys/fs/cgroup/system.slice/systemd-journald.service/memory.pressure

Showing 7 of 7 open file(s) from 2 process(es). 1 process(es) unreadable (try sudo).
```

## Columns and options

- **MODE** — `r`, `w` or `rw`, from the fd flags in
  `/proc/<pid>/fdinfo/<fd>`.
- **TYPE** — `file`, `dir`, `socket`, `pipe`, `anon` (eventfd, epoll,
  …), `device` (`/dev/null`, ttys, …) or `other`. By default only
  `file` and `dir` are shown; `--all` or `--type` widens that.
- **SIZE** — file size (`stat` through the fd, so deleted files still
  report their real size). `?` when it cannot be determined.
- **FLAGS** — `DELETED` for a file unlinked while still open. The
  summary totals the space those files hold, counting a file shared
  by several fds/processes only once (by device+inode).

More options: `--exclude-path TEXT` (repeatable), `--top N`
(0 = all), `--sort size|pid|process|path`, `--reverse`, `--detail`
(print each command line), `--full` (no name truncation),
`--include-self`, `--quiet` (one path per line), `--color` /
`--no-color` (`NO_COLOR` honoured), and `--proc DIR` to read a
fixture/snapshot tree instead of `/proc`.

Exit codes: `0` matches shown, `1` nothing matched, `2` usage error —
so `open-files --deleted-only --min-size 1G` works as a cron check
that only complains when a deleted file is holding real space.

## Notes and limits

- Without root you only see your own processes; the summary says how
  many processes were unreadable instead of silently hiding them.
  Run with `sudo` for the full picture.
- The script excludes its own file descriptors by default
  (`--include-self` to see them).
- A file literally named `something (deleted)` is indistinguishable
  from a deleted file in `/proc` — it will be flagged `DELETED`.
- Paths containing tabs or newlines are shown with those characters
  replaced by spaces.
- Processes come and go while scanning; a process that exits mid-scan
  is simply skipped.
- Tested on Ubuntu (systemd 255) against a fixture `/proc` tree and a
  live process holding a deleted file; see `tests/smoke.sh`
  (69 checks). Other distributions have not been verified, but the
  `/proc` layout used is standard kernel ABI.

## License

MIT — see [LICENSE](LICENSE).
