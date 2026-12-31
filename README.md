# grync

Compares two folders with `rsync`, shows what would be copied in a tree you can open and close in the terminal and, only if you ask, copies it. The folders can be local or remote via ssh, even both.

![Tree with new files, different files and files where only the date changed](screenshots/tree.png)

## Usage

```bash
git clone https://github.com/lhenry2k/grync.git
cd grync
cp grync-exclude.example.txt grync-exclude.txt
./grync.bash /local/folder host:/remote/folder
```

This is a dry run: it writes nothing to the destination. To actually copy, add `go` at the end:

```bash
./grync.bash /local/folder host:/remote/folder go
```

Each folder can be a local path, `host:/path` or `host://path`. If both are remote, `rsync` runs on the source host, which must be able to reach the destination host via ssh.

## What the columns mean

- **new**: files that do not exist in the destination
- **different**: files that would be overwritten with other content
- **date only**: content already identical, verified by checksum

## The two versions of a file

Enter on a file shows the two versions side by side. Ctrl-D goes back to the tree.

![Two versions of a file side by side](screenshots/compare.png)

`d` shows only the differences:

![Only the lines that differ](screenshots/differences.png)

Over 1 MB per side, only the beginning is shown, or the end for logs, clearly marked with `[TRUNC]`.

## Keys

| Key | In the tree |
|---|---|
| Arrows, `j` `k`, PgUp, PgDn, Home, End | move |
| Enter, Space, click | open or close a node, open a file |
| Right / left | open / close or go to the parent |
| `e` / `c` | open everything under the node / close all |
| `q`, Esc | quit and print the summary |

| Key | In a file |
|---|---|
| Space / Enter | next page / next line |
| `d` | differences only or everything |
| Ctrl-D, `q` | back to the tree |

## Settings

- `grync-exclude.txt`: exclusions, in `rsync --exclude-from` syntax. Required.
- `grync.conf`: optional, see `grync.conf.example`. It sets the protected names that block `go`, the folder the exclusions start from and the folders that contain projects.
- `NOTUI=1`: static summary only. `DEPTH=n`: how many levels it shows.

The first two files are in `.gitignore`: they can reveal private names and paths.

## Good to know

- It deletes nothing in the destination.
- It does not list files that exist only in the destination, files that are newer there, or excluded files.
- It keeps permissions, owner and group as far as the ssh user is allowed to set them.
- The full rsync logs stay in `/tmp/grync.*.log`, file names included.

## Requirements

Bash, Python 3.6 or later with `curses`, `rsync`, `diff` and, for remote folders, `ssh`.
