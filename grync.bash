#!/bin/bash
# grync: compares two folders with rsync, shows the result as a tree and, only with "go", copies.
#   ./grync.bash SOURCE DESTINATION        dry run, read only
#   ./grync.bash SOURCE DESTINATION go     real copy (deletes nothing in the destination)
#   each one is a local folder or host:/path (host://path works too), and both can be remote:
#   in that case rsync runs on the source host, which must be able to reach the destination host via ssh.
#   The contents of the two folders are compared. Files that exist only in the destination, files that
#   are newer there (-u) and excluded files are never listed.
# Next to the script, not in git:
#   grync-exclude.txt  rsync exclusions (see grync-exclude.example.txt)
#   grync.conf         optional, local settings (see grync.conf.example)
# Only the tree summary goes to the screen; the verbose rsync log stays in /tmp.
# In a terminal the dry run opens a full-screen interactive tree (nodes open and close);
# on exit it prints the static summary. With "go" there is no interactive tree.
#   arrows or j/k, PgUp/PgDn, Home/End, wheel  move
#   Enter, Space or click  open/close     right  open     left  close or go to the parent
#   e  open everything under the node     c  close all    q, Esc or Ctrl-C  quit
# On a file, Enter, Space, right or click shows the two versions side by side as text (source on the left,
# destination on the right, via ssh if remote, read only); Ctrl-D, q or Ctrl-C go back to the tree.
#   Space next page, Enter next line, d differences only or everything;  | changed  < only in the source  > only in the destination
#   over 1 MB per side it reads only the beginning (the end for logs) and says so with [TRUNC]
#   (the tree uses the mouse: to select text, holding Shift is usually enough)
# NOTUI=1 ./grync.bash ... -> static summary only, as when the output is not a terminal
# DEPTH=n ./grync.bash ... -> folder levels shown inside each project in the static summary (default 2)
set -u
HERE=$(dirname -- "$(readlink -f -- "$0")")
EXC=$HERE/grync-exclude.txt
STAMP=$(date +%F-%H%M)
DRY=/tmp/grync.$STAMP.dry.log
REAL=/tmp/grync.$STAMP.log
# values that grync.conf can change
PROTECTED='config\.php|secrets\.php|\.env$'   # "go" stops if the list contains these names (regex)
ROOT=                                    # folder that rules with a leading / start from; empty = the two chosen folders
CONTAINERS=                              # subfolders of ROOT that contain projects, separated by spaces
[ -r "$HERE/grync.conf" ] && . "$HERE/grync.conf"
ROOT=${ROOT%/}
usage() { echo "usage: $0 SOURCE DESTINATION [go]   (local folder or host:/path)"; exit 1; }
parse_place() {  # $1=folder or host:/path -> HOST (empty if local) and DIR, absolute and with a trailing /
  local v=$1
  [[ $v =~ ^ssh://([^/]+)(/.*)$ ]] && v="${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"
  if [[ $v =~ ^([A-Za-z0-9_][A-Za-z0-9_.@-]*):(/.*)$ ]]; then HOST=${BASH_REMATCH[1]}; DIR=${BASH_REMATCH[2]}
  elif [[ $v =~ ^[^/]+: ]]; then echo "invalid remote path: $1 (an absolute host:/path is needed)"; exit 1
  else HOST=; DIR=$(realpath -e -- "$v" 2>/dev/null) && [ -d "$DIR" ] || { echo "no such folder: $1"; exit 1; }
  fi
  while [[ $DIR == *//* ]]; do DIR=${DIR//\/\//\/}; done
  DIR=${DIR%/}/
}
GO=0; ARG=("$@")
[ $# -gt 0 ] && [ "${!#}" = "go" ] && { GO=1; ARG=("${@:1:$#-1}"); }
case ${#ARG[@]} in
  2) parse_place "${ARG[0]}"; SH=$HOST; SP=$DIR
     parse_place "${ARG[1]}"; DH=$HOST; DP=$DIR
     [ "$SH:$SP" = "$DH:$DP" ] && { echo "source and destination are the same folder"; exit 1; }
     [ "$GO" = 1 ] && [ "$DP" = / ] && { echo "refusing to copy onto the root folder /"; exit 1; } ;;
  *) usage ;;
esac
[ -r "$EXC" ] || { echo "missing $EXC (start from grync-exclude.example.txt)"; exit 1; }
# with ROOT the rules start from there: here they are rebased onto the chosen subfolder
SUB=/
if [ -n "$ROOT" ]; then
  case $SP in "$ROOT"/*) SUB=${SP#"$ROOT"} ;; *) case $DP in "$ROOT"/*) SUB=${DP#"$ROOT"} ;; *) SUB=- ;; esac ;; esac
fi
[ "$SP" = "$ROOT/" ] || [ "$DP" = "$ROOT/" ] || CONTAINERS=
RULES=$(P="$SUB" awk 'BEGIN{p=ENVIRON["P"]} /^[#;]/||/^$/{next} !/^\//{print;next} p!="-"&&index($0,p)==1{print "/" substr($0,length(p)+1)}' "$EXC")

OPTS=(-azurpogvxs --itemize-changes --exclude-from=-)
run_rsync() {  # $@=extra options: rsync source -> destination, exclusions from stdin
  local a c= ap="'" ap2="'\\''"
  if [ -n "$SH" ] && [ -n "$DH" ]; then
    local d="$DH:$DP"; [ "$SH" = "$DH" ] && d=$DP
    for a in rsync -e 'ssh -o BatchMode=yes -o ConnectTimeout=8' "$@" "${OPTS[@]}" "$SP" "$d"; do
      c+=" '${a//$ap/$ap2}'"
    done
    ssh -T -o BatchMode=yes -o ConnectTimeout=8 "$SH" "$c" <<<"$RULES"
  else
    rsync "$@" "${OPTS[@]}" "${SH:+$SH:}$SP" "${DH:+$DH:}$DP" <<<"$RULES"
  fi
}

check_rc() {  # $1=rc $2=log $3=phase
  case $1 in
    0|24) return 0 ;;
    23) echo "== $3: warnings (rc=23, e.g. permission denied) =="; grep -E '^rsync' "$2" | head -20; return 23 ;;
    *)  echo "== $3: ERROR rc=$1 =="; grep -E '^rsync|^ssh' "$2" | head -20; return 1 ;;
  esac
}

show_tree() {  # $1=dry run log: interactive tree (if possible) and static summary, read only
  local tui=0
  [ "$GO" = 0 ] && [ "${NOTUI:-0}" = 0 ] && [ -t 0 ] && [ -t 1 ] && tui=1
  # the program comes from descriptor 3: stdin stays the keyboard
  python3 -I /dev/fd/3 "$1" "${DEPTH:-2}" "$tui" "$SH" "$SP" "$DH" "$DP" "$CONTAINERS" 3<<'PY'
import re, subprocess, sys
log, depth, tui = sys.argv[1], int(sys.argv[2]), sys.argv[3] == '1'
SH, SP, DH, DP = sys.argv[4:8]                      # host (empty = local) and folder of source and destination
if SH == DH: NAME_A, NAME_B, ON_A, ON_B = 'SOURCE', 'DESTINATION', 'in the source', 'in the destination'
else:
    NAME_A, ON_A = (SH.upper(), 'on ' + SH) if SH else ('HERE', 'here')
    NAME_B, ON_B = (DH.upper(), 'on ' + DH) if DH else ('HERE', 'here')
WIDE = max(7, len(NAME_A), len(NAME_B))
CONT = set(sys.argv[8].split())                     # folders that contain projects
enc = dict(encoding='utf-8', errors='surrogateescape')
out = open(1, 'w', closefd=False, encoding='utf-8', errors='replace')
new, stat, nlink, ndir = [], {}, 0, 0
for l in open(log, newline='\n', **enc):
    m = re.match(r'([<>ch.*][fdLDS]\S{9}) (.*)\n?$', l)
    if not m: continue
    c, p = m.groups()
    if c[0] in '<>' and c[1] == 'f':
        if '+' in c: new.append(p)
        else: stat[p] = 1 if c[3] == 's' else 2     # 1=different 2=date only
    elif c.startswith('cL'): nlink += 1
    elif c.startswith('cd+'): ndir += 1
# same size: compare by checksum (-n = writes nothing)
doubt = [p for p in stat if stat[p] == 2]
cmp_ok = True
if doubt:
    raw = [re.sub(rb'\\#(\d{3})', lambda m: bytes([int(m.group(1), 8)]),
                  p.encode('utf-8', 'surrogateescape')) for p in doubt]
    import shlex
    cmd = ['rsync', '-n', '-tcs', '--itemize-changes', '--from0', '--files-from=-']
    if SH and DH:                                   # both remote: runs on the source host
        cmd += ['-e', 'ssh -o BatchMode=yes -o ConnectTimeout=8', SP, DP if SH == DH else DH + ':' + DP]
        cmd = ['ssh', '-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', SH, ' '.join(map(shlex.quote, cmd))]
    else: cmd += [(SH and SH + ':') + SP, (DH and DH + ':') + DP]
    r = subprocess.run(cmd, input=b'\0'.join(raw),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    cmp_ok = r.returncode == 0
    if r.returncode:
        out.write('WARNING: content comparison incomplete (rc=%d), "date only" is not reliable\n' % r.returncode)
    for l in r.stdout.decode('utf-8', 'surrogateescape').split('\n'):
        if l[:3] in ('<fc', '>fc') and l[12:] in stat: stat[l[12:]] = 1
class N:
    def __init__(s): s.n = [0, 0, 0]; s.d = {}; s.f = {}
root = N()
def add(p, i):
    n = root; n.n[i] += 1; s = p.split('/')
    for x in s[:-1]: n = n.d.setdefault(x, N()); n.n[i] += 1
    n.f[s[-1]] = i
for p in new: add(p, 0)
for p, i in stat.items(): add(p, i)
rows = []
def row(t, n): rows.append((t, [sum(n)] + n))
def one(i): return [int(i == k) for k in range(3)]
def children(n, pre, path):
    entries = []
    for k in sorted(n.d):
        x, name, q = n.d[k], k, path + [k]
        while not x.f and len(x.d) == 1:            # chain of folders with a single child
            k2 = next(iter(x.d)); x = x.d[k2]; name += '/' + k2; q = q + [k2]
        if sum(x.n) == 1 and x.f: entries.append((name + '/' + next(iter(x.f)), x.n, None, q))
        else: entries.append((name + '/', x.n, x, q))
    if len(n.f) <= 3: entries += [(k, one(n.f[k]), None, path) for k in sorted(n.f)]
    elif n.d: entries.append(('(files in this folder)', [list(n.f.values()).count(i) for i in range(3)], None, path))
    for j, (name, c, x, q) in enumerate(entries):
        last = j == len(entries) - 1
        row(pre + ('└── ' if last else '├── ') + name, c)
        level = len(q) - (2 if q and q[0] in CONT else 1)  # levels below the project
        # not expanded: beyond DEPTH, or all already identical (date only)
        if x and level < depth and c[0] + c[1]: children(x, pre + ('    ' if last else '│   '), q)
row(SP, root.n)
children(root, '', [])
w = min(70, max(len(t) for t, _ in rows))
fmt = lambda v: format(v, ',') if v else '-'

# ---- interactive tree (only if the terminal allows it) ----
class V:                                            # one entry (row) of the tree
    __slots__ = ('name', 'c', 'x', 'q', 'st', 'parent', 'depth', 'is_open', 'children')
    def __init__(s, name, c, x, q, st, parent):
        s.name, s.c, s.x, s.q, s.st, s.parent = name, c, x, q, st, parent
        s.depth = parent.depth + 1 if parent else 0
        s.is_open, s.children = False, None         # children are created on first open

def open_node(v):
    if not v.x: return
    v.is_open = True
    if v.children is not None: return
    v.children = []
    for k in sorted(v.x.d):
        x, name = v.x.d[k], k
        while not x.f and len(x.d) == 1:            # same rule as the static summary
            k2 = next(iter(x.d)); x = x.d[k2]; name += '/' + k2
        if sum(x.n) == 1 and x.f:
            f, i = next(iter(x.f.items()))
            v.children.append(V(name + '/' + f, None, None, v.q + name + '/' + f, i, v))
        else: v.children.append(V(name + '/', x.n, x, v.q + name + '/', None, v))
    for k in sorted(v.x.f): v.children.append(V(k, None, None, v.q + k, v.x.f[k], v))

def visible(v):                                     # rows on screen, top to bottom
    r, stack = [], [v]
    while stack:
        v = stack.pop(); r.append(v)
        if v.is_open: stack.extend(reversed(v.children))
    return r

# ---- reading and comparing the two versions of a file (read only, all in memory) ----
LIMIT = 1 << 20                                     # maximum bytes read per side

class Side:                                         # one of the two versions
    def __init__(s, who):
        s.who, s.state, s.msg = who, 'ok', ''       # state: ok, missing, error
        s.data, s.tot, s.mtime, s.trunc, s.cut = b'', 0, 0, False, False
    def fill(s, data, size, mtime, part):
        s.data, s.mtime = data, mtime
        s.trunc = len(data) < size or (len(data) == LIMIT and size < LIMIT)
        s.tot = max(size, len(data))
        s.bin = b'\0' in data or data[:5] == b'%PDF-' or \
            len(re.findall(rb'[\x01-\x07\x0e-\x1a\x1c-\x1f]', data)) * 10 > len(data)
        if s.trunc and not s.bin:                   # drop the line broken by the cut
            k = data.find(b'\n') + 1 if part == 'end' else data.rfind(b'\n') + 1
            rest = data[k:] if part == 'end' else data[:k]
            if k and len(rest) * 2 > len(data): s.data = rest
            else: s.cut = True

def raw_path(p):                                    # name as in the rsync log -> real bytes
    return re.sub(rb'\\#(\d{3})', lambda m: bytes([int(m.group(1), 8) & 255]), p.encode('utf-8', 'surrogateescape'))

def read_local(who, p, part):
    import os, stat as st_
    s = Side(who)
    try:
        fd = os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with open(fd, 'rb') as f:
            i = os.fstat(fd)
            if not st_.S_ISREG(i.st_mode): raise OSError(0, 'not a regular file')
            if part == 'end' and i.st_size > LIMIT: f.seek(i.st_size - LIMIT)
            s.fill(f.read(LIMIT), i.st_size, i.st_mtime, part)
    except (FileNotFoundError, NotADirectoryError): s.state = 'missing'
    except OSError as e: s.state, s.msg = 'error', e.strerror or str(e)
    return s

def read_remote(who, host, p, part):
    import shlex
    s = Side(who)
    # surrogateescape: non UTF-8 names also arrive byte by byte, quoted
    q = shlex.quote(p.decode('utf-8', 'surrogateescape'))
    cmd = ('export LC_ALL=C; echo @@GRYNC@@; stat -c "%%s %%Y %%F" -- %s || exit 0; '
           'if [ -f %s ] && [ ! -L %s ]; then %s -c %d -- %s; fi'
           % (q, q, q, 'tail' if part == 'end' else 'head', LIMIT, q)).encode('utf-8', 'surrogateescape')
    try:
        # own session: ssh has no terminal to prompt on, and Ctrl-C stops it only from here
        c = subprocess.Popen(['ssh', '-n', '-T', '-x', '-a', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8',
                              '-o', 'ServerAliveInterval=5', '-o', 'ServerAliveCountMax=3',
                              '-o', 'ControlMaster=no', '-o', 'ControlPath=none', host, cmd],
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
    except OSError as x: s.state, s.msg = 'error', 'ssh: %s' % x.strerror; return s
    try: o, e = c.communicate()
    except BaseException: c.kill(); c.wait(); raise
    rc = c.returncode
    e = e.decode('utf-8', 'surrogateescape').strip()
    last_line = e.split('\n')[-1]; short = last_line.rsplit(': ', 1)[-1]
    _, mark, o = o.partition(b'@@GRYNC@@\n')
    head, _, data = o.partition(b'\n')
    m = re.match(rb'(\d+) (-?\d+) (.*)', head)
    if not mark or (rc and not m): s.state, s.msg = 'error', 'ssh rc=%d %s' % (rc, last_line)
    elif not m:
        if 'No such file' in e or 'Not a directory' in e: s.state = 'missing'
        else: s.state, s.msg = 'error', short or 'stat failed'
    elif not m.group(3).startswith(b'regular'):
        s.state, s.msg = 'error', 'not a regular file (%s)' % m.group(3).decode('ascii', 'replace')
    elif rc: s.state, s.msg = 'error', short or 'read failed, rc=%d' % rc
    else: s.fill(data, int(m.group(1)), int(m.group(2)), part)
    return s

def json_pretty(t):                                 # indentation only: values, order and duplicates stay as they were
    import json
    try: json.loads(t)
    except (ValueError, RecursionError): return None
    r, depth, prev = [], 0, ''
    for k in re.findall(r'"[^"\\]*(?:\\.[^"\\]*)*"|[{}\[\],:]|[^\s{}\[\],:"]+', t):
        if k in '}]':
            depth -= 1
            if prev not in ('{', '['): r.append('\n' + '  ' * depth)
        elif prev in ('{', '[', ','): r.append('\n' + '  ' * depth)
        r.append(': ' if k == ':' else k)
        if k in '{[': depth += 1
        prev = k
    return ''.join(r)

def align(a, b):                                    # [(mark, left line, right line)], aligned by diff
    import tempfile
    with tempfile.TemporaryFile() as fa, tempfile.TemporaryFile() as fb:       # unnamed files: they vanish on their own
        for f, x in ((fa, a), (fb, b)):
            f.write(''.join(y + '\n' for y in x).encode('utf-8', 'surrogateescape')); f.flush()
        fd = fa.fileno(), fb.fileno()
        d = subprocess.run(['diff', '-a', '/dev/fd/%d' % fd[0], '/dev/fd/%d' % fd[1]], pass_fds=fd,
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if d.returncode > 1: raise OSError(0, 'diff: ' + d.stderr.decode('utf-8', 'replace').strip())
    r, i, j = [], 0, 0
    for m in re.finditer(rb'^(\d+)(?:,(\d+))?([acd])(\d+)(?:,(\d+))?$', d.stdout, re.M):
        x, x2, y, y2 = int(m.group(1)), int(m.group(2) or m.group(1)), int(m.group(4)), int(m.group(5) or m.group(4))
        if m.group(3) != b'a': x -= 1               # with a the left line is the one before, with d the right one
        if m.group(3) != b'd': y -= 1
        if m.group(3) == b'a': x2 = x
        if m.group(3) == b'd': y2 = y
        while i < x: r.append((' ', a[i], b[j])); i += 1; j += 1
        while i < x2 and j < y2: r.append(('|', a[i], b[j])); i += 1; j += 1
        while i < x2: r.append(('<', a[i], '')); i += 1
        while j < y2: r.append(('>', '', b[j])); j += 1
    return r + [(' ', x, y) for x, y in zip(a[i:], b[j:])]

def compare(v):                                     # -> sides, rows, result, JSON indented
    part = 'end' if re.search(r'\.(log|out|err)(\.\d+)?$|/logs?/[^/]*$', v.q) else 'start'
    p = raw_path(v.q[len(SP):])
    A, B = sides = [read_remote(who, h, d.encode('utf-8', 'surrogateescape') + p, part) if h else
                   read_local(who, d.encode('utf-8', 'surrogateescape') + p, part)
                   for who, h, d in ((NAME_A, SH, SP), (NAME_B, DH, DP))]
    good = [l for l in sides if l.state == 'ok']
    for l in sides:
        l.part = part
        if l.state == 'error': result = '%s not readable: %s' % (l.who, l.msg)
    binary, js, rows = any(l.bin for l in good), False, []
    same = len(good) == 2 and (A.data == B.data and not A.trunc and not B.trunc or
                               v.st == 2 and cmp_ok and A.trunc and A.tot == B.tot and A.data == B.data)
    if good and not binary:
        t = [l.data.decode('utf-8', 'surrogateescape') for l in good]
        if not any(l.trunc for l in good) and any(len(r) > 500 for x in t for r in x.split('\n')):
            f = [json_pretty(x.lstrip('\ufeff')) for x in t]
            if None not in f: t, js = f, True
        t = [x.split('\n') for x in t]
        for x in t:
            if x[-1] == '': x.pop()
        if len(good) == 1 or same: rows = [(None, x, '') for x in t[0]]         # a single column
        else: rows = align(*t)
    if any(l.state == 'error' for l in sides): pass
    elif B.state == 'missing': result = 'does not exist ' + ON_B if good else 'the file no longer exists on either side'
    elif A.state == 'missing': result = 'no longer exists %s, only %s' % (ON_A, ON_B)
    elif same: result = 'identical content'
    elif binary or any(r[0] != ' ' for r in rows): result = 'different content'
    elif A.trunc or B.trunc: result = 'the part shown is the same, the rest ' + ('is different' if A.tot != B.tot or v.st == 1 else 'was not checked')
    else: result = 'they differ only in line breaks' + (' or in JSON whitespace' if js else ' at the end of the file')
    if binary: result += ' (binary file: content not shown)'
    return sides, rows, result, js

def interactive():
    import os, time
    if not (os.isatty(0) and os.isatty(1)): return
    try:
        import curses, locale, signal, unicodedata
        curses.setupterm(os.environ.get('TERM') or 'dumb', 1)
        if not (curses.tigetstr('cup') and curses.tigetstr('clear')): return
    except Exception: return                        # no curses or unsuitable TERM
    try: locale.setlocale(locale.LC_ALL, '')
    except locale.Error: pass
    for loc in ('C.UTF-8', 'en_US.UTF-8'):          # the summary is in UTF-8 anyway
        if locale.nl_langinfo(locale.CODESET).upper() in ('UTF-8', 'UTF8'): break
        try: locale.setlocale(locale.LC_CTYPE, loc)
        except locale.Error: pass
    utf = locale.nl_langinfo(locale.CODESET).upper() in ('UTF-8', 'UTF8')
    CLOSED, OPENED, ELLIPSIS = ('▸ ', '▾ ', '…') if utf else ('+ ', '- ', '~')
    os.environ.setdefault('ESCDELAY', '100')        # Esc responds at once
    for k in ('LINES', 'COLUMNS'): os.environ.pop(k, None)

    def cwidth(ch):
        if unicodedata.combining(ch): return 0
        return 2 if unicodedata.east_asian_width(ch) in 'WF' else 1
    def clean(s):                                   # unprintable characters -> ?
        return ''.join('?' if unicodedata.category(ch)[0] == 'C' or not (utf or ch < '\x7f') else ch for ch in s)
    def clip(s, w):                                 # shorten to w columns
        if sum(map(cwidth, s)) <= w: return s
        r, n = '', 0
        for ch in s:
            n += cwidth(ch)
            if n > w - 1: break
            r += ch
        return r + ELLIPSIS if w > 0 else ''

    top_node = V(SP, root.n, root, SP, None, None)
    open_node(top_node)
    for v in top_node.children:
        if v.name[:-1] in CONT: open_node(v)
    stop = [0]                                      # signal received
    COL = [('total', 10), ('new', 10), ('different', 10), ('date only', 12)]
    STATE = ['new', 'different', 'date only']

    # ---- the two versions of a file, as text in the normal terminal ----
    def escape(m):
        ch = m.group(); n = ord(ch)
        if n < 32 or n == 127: return ch if ch == '\t' else '^' + chr(n ^ 64)
        if 0xdc80 <= n <= 0xdcff: return '<%02X>' % (n - 0xdc00)       # non UTF-8 byte
        return '<U+%04X>' % n if not utf or unicodedata.category(ch) in ('Cc', 'Cf', 'Cs', 'Co', 'Cn', 'Zl', 'Zp') else ch
    def printable(s):                               # no control character reaches the terminal
        return re.sub(r'[^\x20-\x7e]', escape, s).expandtabs(4)
    def wrap(s, w):                                 # wrap every w columns, cutting nothing
        r = ['']; n = 0
        if re.match('[\x20-\u02ff]*$', s): return [s[i:i + w] for i in range(0, len(s), w)] or r
        for ch in s:
            n += cwidth(ch)
            if n > w: r.append(''); n = cwidth(ch)
            r[-1] += ch
        return r
    def size(n):
        if n < 1024: return '%d B' % n
        return '%.1f KB' % (n / 1024) if n < 1 << 20 else '%.1f MB' % (n / (1 << 20))

    def style(name, *arg):                          # terminal sequence, empty if unknown
        s = curses.tigetstr(name) or b''
        return re.sub(rb'\$<[^>]*>', b'', curses.tparm(s, *arg) if arg and s else s).decode('latin-1')

    def page(v):
        RESET, BOLD, INV = style('sgr0'), style('bold'), style('rev')
        COLOR = {'<': 2, '|': 3, '>': 1} if curses.tigetnum('colors') >= 8 else {}
        out.write('\nloading… (Ctrl-C cancels)\n' if utf else '\nloading... (Ctrl-C cancels)\n'); out.flush()
        sides, rows, result, js = compare(v)
        only = False; differ = any(r[0] and r[0] != ' ' for r in rows)

        def text():                                 # (how far we are, screen line), one at a time
            W = os.get_terminal_size(1).columns
            head = [(BOLD, printable(v.q)), (BOLD, result)]
            for l in sides:
                if l.state != 'ok': head.append(('', '%-*s %s' % (WIDE, l.who, 'does not exist' if l.state == 'missing' else 'not readable'))); continue
                head.append(('', '%-*s %s  %s' % (WIDE, l.who, size(l.tot), time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(l.mtime)))))
                if l.trunc and not l.bin:
                    head.append((BOLD + INV, '[TRUNC] %s: %s %s of %s%s' % (l.who, 'last' if l.part == 'end' else 'first', size(len(l.data)),
                                                                            size(l.tot), ', with one line cut' if l.cut else '')))
            if differ and any(l.trunc and l.part == 'end' for l in sides) and sides[0].tot != sides[1].tot:
                head.append(('', 'the two parts start at different points of the file: the first lines may look different only because of this'))
            if js: head.append(('', 'single-line JSON: indented here to make it readable'))
            if differ: head.append(('', '%s left, %s right:  | changed  < only %s  > only %s' % (NAME_A, NAME_B, ON_A, ON_B)))
            for a, s in head:
                for x in wrap(printable(s), W - 1): yield 0, a + x + RESET
            yield 0, '-' * (W - 1)
            skipped = 0
            for n, (g, a, b) in enumerate(rows + [('end', '', '')], 1):
                if only and g == ' ': skipped += 1; continue
                if skipped: yield n, '--- %s identical lines ---' % fmt(skipped); skipped = 0
                if g == 'end': break
                W = os.get_terminal_size(1).columns
                w = max(2, (W - 4) // 2 if g else W - 1)
                a, b = wrap(printable(a), w), wrap(printable(b), w) if g else []
                m = max(len(a), len(b))
                for i in range(m):
                    x, y = a[i] if i < len(a) else '', b[i] if i < len(b) else ''
                    if g: x += ' ' * (w - sum(map(cwidth, x))) + ' %s ' % g + y
                    yield n - 1 + (i + 1) / m, style('setaf', COLOR[g]) + x + RESET if g in COLOR else x

        stream, done, pos = text(), False, 0
        left = os.get_terminal_size(1).lines - 1
        while True:
            while left > 0 and not done:
                try: pos, x = next(stream)
                except StopIteration: done = True; break
                out.write(x + '\n'); left -= 1
            s = '-- end --' if done else '-- %d%% -- Space next page, Enter next line,' % min(99, 100 * pos // max(1, len(rows)))
            s = clip(s + (' d %s,' % ('show all' if only else 'differences only') if differ else '') + ' Ctrl-D back to the tree',
                       os.get_terminal_size(1).columns - 1)
            out.write(INV + s + RESET); out.flush()
            k = os.read(0, 1)
            out.write('\r' + ' ' * len(s) + '\r')
            if k in (b'', b'\x04', b'q'): return
            if k == b' ': left = os.get_terminal_size(1).lines - 1
            elif k == b'\n': left = 1
            elif k == b'd' and differ:
                only = not only; stream, done = text(), False
                out.write('\n'); left = os.get_terminal_size(1).lines - 1

    def view(scr, v):                               # suspend the tree, show the file, resume the tree
        import termios, tty
        def interrupt(n, _):                        # Ctrl-C goes back to the tree, other signals quit everything
            signal.signal(signal.SIGINT, signal.SIG_IGN)
            if n != signal.SIGINT: stop[0] = n
            raise KeyboardInterrupt
        curses.def_prog_mode(); curses.endwin()
        mode = termios.tcgetattr(0)
        before = {s: signal.getsignal(s) for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)}
        try:
            tty.setcbreak(0)
            m = termios.tcgetattr(0); m[6][termios.VSUSP] = b'\0'; termios.tcsetattr(0, termios.TCSANOW, m)   # no Ctrl-Z here
            for s in before: signal.signal(s, interrupt)
            try: page(v)
            except Exception as e:
                out.write('cannot show it: %s\npress any key to go back to the tree' % printable(str(e))); out.flush(); os.read(0, 1)
        except KeyboardInterrupt: pass
        finally:
            for s in before: signal.signal(s, before[s])
            try: out.write(style('sgr0') + '\n'); out.flush(); termios.tcsetattr(0, termios.TCSAFLUSH, mode)
            except (OSError, termios.error): pass   # terminal gone: the tree will notice
            curses.reset_prog_mode(); scr.clearok(True); scr.refresh()

    def loop(scr):
        curses.noecho(); curses.cbreak(); scr.keypad(True); scr.timeout(500)
        try: curses.curs_set(0)
        except curses.error: pass
        colors = [0, 0, 0]
        try:
            curses.start_color(); curses.use_default_colors()
            curses.init_pair(1, curses.COLOR_GREEN, -1); curses.init_pair(2, curses.COLOR_YELLOW, -1)
            colors = [curses.color_pair(1), curses.color_pair(2), 0]
        except curses.error: pass
        try: curses.mousemask(curses.ALL_MOUSE_EVENTS | WHEEL_DOWN); curses.mouseinterval(0)
        except curses.error: pass
        curses.flushinp()                           # drop keys pressed during the dry run
        rows, cur, top, empties = visible(top_node), 0, 0, 0
        while not stop[0]:
            H, W = scr.getmaxyx()
            v = rows[cur]
            # full path at the bottom: wraps if it does not fit on one line
            full = clean(v.q) + ('  [%s]' % STATE[v.st] if v.st is not None else '')
            pr, r, n = [], '', 0
            for ch in full:
                if n + cwidth(ch) > max(2, W - 1): pr.append(r); r, n = '', 0
                r += ch; n += cwidth(ch)
            pr.append(r); pr = pr[:max(1, H - 4)]
            avail = max(1, H - 2 - len(pr))         # rows available for the tree
            top = max(0, min(top, cur, len(rows) - avail))
            if cur >= top + avail: top = cur - avail + 1
            # narrow terminal: drop total first, then date only, etc.
            cols = [(i, t, w) for i, (t, w) in enumerate(COL)]
            for drop in (0, 3, 2, 1):
                if W - sum(w for _, _, w in cols) >= 20: break
                cols = [c for c in cols if c[0] != drop]
            wn = min(W - 1 - sum(w for _, _, w in cols), 100)

            def put(y, x, s, a=0):
                if 0 <= y < H and 0 <= x < W - 1 and s:
                    try: scr.addstr(y, x, clip(s, W - 1 - x), a)
                    except curses.error: pass       # window changed in the meantime
            scr.erase()
            put(0, 0, clip('to update ' + ON_B, wn), curses.A_BOLD)
            x = wn
            for i, t, w in cols: put(0, x, t.rjust(w), curses.A_BOLD); x += w
            for y, u in enumerate(rows[top:top + avail], 1):
                sel = curses.A_REVERSE if top + y - 1 == cur else 0
                if sel: put(y, 0, ' ' * (W - 1), sel)
                s = '  ' * min(u.depth, max(0, wn // 2 - 8)) + ((OPENED if u.is_open else CLOSED) if u.x else '  ')
                a = sel or (colors[u.st] if u.st is not None else 0)
                put(y, 0, clip(s + clean(u.name), wn), a)
                x = wn
                for i, _, w in cols:
                    if u.x: s = fmt(sum(u.c) if i == 0 else u.c[i - 1])
                    else: s = STATE[u.st] if i == u.st + 1 else ''
                    put(y, x, s.rjust(w), sel or (colors[i - 1] if i and s != '-' else 0))
                    x += w
            for y, s in enumerate(pr): put(H - 1 - len(pr) + y, 0, s, curses.A_BOLD)
            put(H - 1, 0, '%d/%d  q quit  Enter open/close  e open all  c close all  %s PgUp PgDn'
                  % (cur + 1, len(rows), '←→↑↓' if utf else 'arrows'))
            scr.refresh()

            t0 = time.time(); k = scr.getch()
            while k == -1 and not stop[0]:
                # terminal gone: getch returns at once, without waiting
                empties = empties + 1 if time.time() - t0 < 0.05 else 0
                if empties > 50: return
                t0 = time.time(); k = scr.getch()
            empties = 0
            if stop[0]: return
            if k == 27:                             # Esc alone, or unrecognised sequence
                scr.timeout(0); seq = ''
                while len(seq) < 16:
                    c = scr.getch()
                    if c == -1: break
                    seq += chr(c) if c < 256 else ' '
                scr.timeout(500)
                if not seq: return
                k = {'[A': curses.KEY_UP, 'OA': curses.KEY_UP, '[B': curses.KEY_DOWN, 'OB': curses.KEY_DOWN,
                     '[C': curses.KEY_RIGHT, 'OC': curses.KEY_RIGHT, '[D': curses.KEY_LEFT, 'OD': curses.KEY_LEFT,
                     '[H': curses.KEY_HOME, 'OH': curses.KEY_HOME, '[1~': curses.KEY_HOME, '[7~': curses.KEY_HOME,
                     '[F': curses.KEY_END, 'OF': curses.KEY_END, '[4~': curses.KEY_END, '[8~': curses.KEY_END}.get(seq, 0)
            toggle = False                          # open/close the current node
            if k in (ord('q'), ord('Q')): return
            elif k in (curses.KEY_UP, ord('k')): cur -= 1
            elif k in (curses.KEY_DOWN, ord('j')): cur += 1
            elif k == curses.KEY_PPAGE: cur -= avail; top -= avail
            elif k == curses.KEY_NPAGE: cur += avail; top += avail
            elif k == curses.KEY_HOME: cur = 0
            elif k == curses.KEY_END: cur = len(rows) - 1
            elif k in (10, 13, 32, curses.KEY_ENTER): toggle = True
            elif k == curses.KEY_RIGHT: toggle = not v.is_open
            elif k == curses.KEY_LEFT:
                if v.is_open: toggle = True
                elif v.parent: cur = rows.index(v.parent)
            elif k == ord('e') and v.x:
                stack = [v]
                while stack:
                    u = stack.pop(); open_node(u); stack.extend(f for f in u.children if f.x)
                rows = visible(top_node)
            elif k == ord('c'):
                while v.depth > 1: v = v.parent     # the cursor stays on the first-level branch
                stack = [top_node]
                while stack:
                    u = stack.pop(); u.is_open = False
                    stack.extend(f for f in u.children or () if f.x)
                top_node.is_open = True
                rows = visible(top_node); cur = rows.index(v)
            elif k == curses.KEY_MOUSE:
                try: _, _, y, _, b = curses.getmouse()
                except curses.error: continue
                if b & (curses.BUTTON1_PRESSED | curses.BUTTON1_CLICKED):
                    if 1 <= y <= avail and top + y - 1 < len(rows):
                        cur = top + y - 1; v = rows[cur]; toggle = True
                elif b & curses.BUTTON4_PRESSED: cur -= 3; top -= 3                  # wheel up
                elif b & WHEEL_DOWN: cur += 3; top += 3
            if toggle and v.x:
                if v.is_open: v.is_open = False
                else: open_node(v)
                rows = visible(top_node)
            elif toggle: view(scr, v)
            cur = max(0, min(cur, len(rows) - 1))

    # wheel down: button 5 with ncurses 6; ncurses 5 lacks it and reports it this way
    WHEEL_DOWN = 0x200000 if curses.REPORT_MOUSE_POSITION != 0x8000000 else 0x8000000
    old = {}
    failure = None
    try:
        for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            old[s] = signal.signal(s, lambda n, _: stop.__setitem__(0, n))
        try:
            scr = curses.initscr()
            try: loop(scr)
            finally:
                try: scr.keypad(False); curses.echo(); curses.nocbreak()
                finally: curses.endwin()
        except Exception as e: failure = e
    finally:
        for s in old: signal.signal(s, old[s])
    if stop[0] in (signal.SIGTERM, signal.SIGHUP): os.kill(os.getpid(), stop[0])
    if failure: sys.stderr.write('interactive tree stopped: %r\n' % failure)

if tui and (new or stat): interactive()

out.write(' ' * w + '%10s%10s%10s%12s\n' % ('total', 'new', 'different', 'date only'))
for t, c in rows:
    if len(t) > w: t = t[:w - 1] + '…'
    out.write(t.ljust(w) + '%10s%10s%10s%12s\n' % tuple(map(fmt, c)))
out.write('\nnew = do not exist ' + ON_B + '; different = overwritten with other content; date only = content already identical\n')
out.write('also: %d new folders, %d new or changed links\n' % (ndir, nlink))
PY
}

echo "${SH:+$SH:}$SP  ->  ${DH:+$DH:}$DP"
echo "== DRY RUN =="
run_rsync -n > "$DRY" 2>&1
RC=$?; echo "rsync rc=$RC"
check_rc "$RC" "$DRY" "DRY RUN"; R=$?
[ "$R" = 1 ] && exit 2
[ "$R" = 23 ] && [ "$GO" = 1 ] && { echo "stop: fix the warnings before the real copy"; exit 2; }

BAD=$(grep -E "^[<>ch.*]" "$DRY" | grep -E "$PROTECTED")
if [ -n "$BAD" ] && [ "$GO" = 0 ]; then echo "warning: $(wc -l <<<"$BAD") protected files in the list, go would stop here"
elif [ -n "$BAD" ]; then echo "== STOP: protected files in the list =="; echo "$BAD"; exit 3; fi
show_tree "$DRY" || echo "summary failed, see $DRY"
echo "full log: $DRY"
echo "files to transfer: $(grep -cE '^[<>]f' "$DRY")"
[ "$GO" = 1 ] || { echo "(dry run only; for the real copy: $0$(printf ' %q' "${ARG[@]}") go)"; exit 0; }

echo "== REAL COPY =="
run_rsync > "$REAL" 2>&1
RC=$?; echo "rsync rc=$RC"
check_rc "$RC" "$REAL" "REAL COPY"; R=$?
[ "$R" = 1 ] && exit 4
echo "files transferred: $(grep -cE '^[<>]f' "$REAL")"
echo "done, log: $REAL"
