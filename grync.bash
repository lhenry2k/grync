#!/bin/bash
# grync: confronta due cartelle con rsync, mostra il risultato ad albero e, solo con "go", copia.
#   ./grync.bash ORIGINE DESTINAZIONE        prova, sola lettura
#   ./grync.bash ORIGINE DESTINAZIONE go     copia vera (non cancella nulla nella destinazione)
#   ognuna e' una cartella locale oppure host:/percorso (anche host://percorso), anche tutte e due remote:
#   in quel caso rsync gira sull'host di origine, che deve poter entrare via ssh in quello di destinazione.
#   Si confronta il contenuto delle due cartelle. Come sempre non compaiono i file che esistono solo nella
#   destinazione, quelli che li' sono piu' recenti (-u) e quelli esclusi.
# Accanto allo script, fuori da git:
#   grync-exclude.txt  esclusioni di rsync (vedi grync-exclude.example.txt)
#   grync.conf         facoltativo, impostazioni locali (vedi grync.conf.example)
# A video esce solo il riepilogo ad albero; il log verboso di rsync resta in /tmp.
# In un terminale la prova apre un albero interattivo a tutto schermo (nodi che si aprono e chiudono);
# all'uscita stampa il riepilogo statico. Con "go" niente albero interattivo.
#   frecce o j/k, PagSu/PagGiu', Home/Fine, rotella  si spostano
#   Invio, Spazio o clic  apre/chiude     destra  apre     sinistra  chiude o va al padre
#   e  apre tutto sotto il nodo           c  chiude tutto  q, Esc o Ctrl-C  esce
# Su un file, Invio, Spazio, destra o clic mostra come testo le due versioni affiancate (a sinistra la
# origine, a destra la destinazione, via ssh se remota, sola lettura); Ctrl-D, q o Ctrl-C tornano all'albero.
#   Spazio pagina dopo, Invio riga dopo, d solo differenze o tutto;  | cambiata  < solo nell'origine  > solo nella destinazione
#   oltre 1 MB per lato legge solo l'inizio (la fine per i log) e lo segnala con [TRUNC]
#   (il mouse e' usato dall'albero: per selezionare testo di solito basta tenere Maiusc)
# NOTUI=1 ./grync.bash ... -> solo il riepilogo statico, come quando l'output non e' un terminale
# LIV=n ./grync.bash ...   -> livelli di cartelle nel riepilogo statico dentro ogni progetto (default 2)
set -u
QUI=$(dirname -- "$(readlink -f -- "$0")")
EXC=$QUI/grync-exclude.txt
STAMP=$(date +%F-%H%M)
DRY=/tmp/grync.$STAMP.dry.log
REAL=/tmp/grync.$STAMP.log
# valori che grync.conf puo' cambiare
PROT='config\.php|secrets\.php|\.env$'   # con questi nomi nell'elenco "go" si ferma (regex)
RADICE=                                  # cartella da cui partono le regole con / iniziale; vuoto = le due cartelle scelte
CONTENITORI=                             # sottocartelle di RADICE che contengono progetti, separate da spazi
[ -r "$QUI/grync.conf" ] && . "$QUI/grync.conf"
RADICE=${RADICE%/}
uso() { echo "uso: $0 ORIGINE DESTINAZIONE [go]   (cartella locale oppure host:/percorso)"; exit 1; }
leggi_dove() {  # $1=cartella o host:/percorso -> HOST (vuoto se locale) e DIR, assoluta e con / finale
  local v=$1
  [[ $v =~ ^ssh://([^/]+)(/.*)$ ]] && v="${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"
  if [[ $v =~ ^([A-Za-z0-9_][A-Za-z0-9_.@-]*):(/.*)$ ]]; then HOST=${BASH_REMATCH[1]}; DIR=${BASH_REMATCH[2]}
  elif [[ $v =~ ^[^/]+: ]]; then echo "percorso remoto non valido: $1 (serve host:/percorso assoluto)"; exit 1
  else HOST=; DIR=$(realpath -e -- "$v" 2>/dev/null) && [ -d "$DIR" ] || { echo "cartella inesistente: $1"; exit 1; }
  fi
  while [[ $DIR == *//* ]]; do DIR=${DIR//\/\//\/}; done
  DIR=${DIR%/}/
}
GO=0; ARG=("$@")
[ $# -gt 0 ] && [ "${!#}" = "go" ] && { GO=1; ARG=("${@:1:$#-1}"); }
case ${#ARG[@]} in
  2) leggi_dove "${ARG[0]}"; SH=$HOST; SP=$DIR
     leggi_dove "${ARG[1]}"; DH=$HOST; DP=$DIR
     [ "$SH:$SP" = "$DH:$DP" ] && { echo "origine e destinazione sono la stessa cartella"; exit 1; }
     [ "$GO" = 1 ] && [ "$DP" = / ] && { echo "non copio sulla radice /"; exit 1; } ;;
  *) uso ;;
esac
[ -r "$EXC" ] || { echo "manca $EXC (parti da grync-exclude.example.txt)"; exit 1; }
# con RADICE le regole partono da li': qui si riportano alla sottocartella scelta
SOTTO=/
if [ -n "$RADICE" ]; then
  case $SP in "$RADICE"/*) SOTTO=${SP#"$RADICE"} ;; *) case $DP in "$RADICE"/*) SOTTO=${DP#"$RADICE"} ;; *) SOTTO=- ;; esac ;; esac
fi
[ "$SP" = "$RADICE/" ] || [ "$DP" = "$RADICE/" ] || CONTENITORI=
REGOLE=$(P="$SOTTO" awk 'BEGIN{p=ENVIRON["P"]} /^[#;]/||/^$/{next} !/^\//{print;next} p!="-"&&index($0,p)==1{print "/" substr($0,length(p)+1)}' "$EXC")

OPTS=(-azurpogvxs --itemize-changes --exclude-from=-)
lancia() {  # $@=opzioni in piu': rsync origine -> destinazione, esclusioni da stdin
  local a c= ap="'" ap2="'\\''"
  if [ -n "$SH" ] && [ -n "$DH" ]; then
    local d="$DH:$DP"; [ "$SH" = "$DH" ] && d=$DP
    for a in rsync -e 'ssh -o BatchMode=yes -o ConnectTimeout=8' "$@" "${OPTS[@]}" "$SP" "$d"; do
      c+=" '${a//$ap/$ap2}'"
    done
    ssh -T -o BatchMode=yes -o ConnectTimeout=8 "$SH" "$c" <<<"$REGOLE"
  else
    rsync "$@" "${OPTS[@]}" "${SH:+$SH:}$SP" "${DH:+$DH:}$DP" <<<"$REGOLE"
  fi
}

check_rc() {  # $1=rc $2=log $3=fase
  case $1 in
    0|24) return 0 ;;
    23) echo "== $3: avvisi (rc=23, es. permessi negati) =="; grep -E '^rsync' "$2" | head -20; return 23 ;;
    *)  echo "== $3: ERRORE rc=$1 =="; grep -E '^rsync|^ssh' "$2" | head -20; return 1 ;;
  esac
}

albero() {  # $1=log della prova: albero interattivo (se possibile) e riepilogo statico, sola lettura
  local tui=0
  [ "$GO" = 0 ] && [ "${NOTUI:-0}" = 0 ] && [ -t 0 ] && [ -t 1 ] && tui=1
  # il programma arriva dal descrittore 3: stdin resta la tastiera
  python3 -I /dev/fd/3 "$1" "${LIV:-2}" "$tui" "$SH" "$SP" "$DH" "$DP" "$CONTENITORI" 3<<'PY'
import re, subprocess, sys
log, liv, tui = sys.argv[1], int(sys.argv[2]), sys.argv[3] == '1'
SH, SP, DH, DP = sys.argv[4:8]                      # host (vuoto = locale) e cartella di origine e destinazione
if SH == DH: CHI_A, CHI_B, SU_A, SU_B = 'ORIGINE', 'DESTINAZIONE', 'nell\'origine', 'nella destinazione'
else:
    CHI_A, SU_A = (SH.upper(), 'su ' + SH) if SH else ('QUI', 'qui')
    CHI_B, SU_B = (DH.upper(), 'su ' + DH) if DH else ('QUI', 'qui')
LARGO = max(7, len(CHI_A), len(CHI_B))
CONT = set(sys.argv[8].split())                     # cartelle che contengono progetti
enc = dict(encoding='utf-8', errors='surrogateescape')
out = open(1, 'w', closefd=False, encoding='utf-8', errors='replace')
nuovi, stat, nlink, ndir = [], {}, 0, 0
for l in open(log, newline='\n', **enc):
    m = re.match(r'([<>ch.*][fdLDS]\S{9}) (.*)\n?$', l)
    if not m: continue
    c, p = m.groups()
    if c[0] in '<>' and c[1] == 'f':
        if '+' in c: nuovi.append(p)
        else: stat[p] = 1 if c[3] == 's' else 2     # 1=diverso 2=solo data
    elif c.startswith('cL'): nlink += 1
    elif c.startswith('cd+'): ndir += 1
# stessa dimensione: confronto per checksum (-n = non scrive nulla)
dub = [p for p in stat if stat[p] == 2]
cfr_ok = True
if dub:
    raw = [re.sub(rb'\\#(\d{3})', lambda m: bytes([int(m.group(1), 8)]),
                  p.encode('utf-8', 'surrogateescape')) for p in dub]
    import shlex
    cmd = ['rsync', '-n', '-tcs', '--itemize-changes', '--from0', '--files-from=-']
    if SH and DH:                                   # tutte e due remote: gira sull'host di origine
        cmd += ['-e', 'ssh -o BatchMode=yes -o ConnectTimeout=8', SP, DP if SH == DH else DH + ':' + DP]
        cmd = ['ssh', '-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', SH, ' '.join(map(shlex.quote, cmd))]
    else: cmd += [(SH and SH + ':') + SP, (DH and DH + ':') + DP]
    r = subprocess.run(cmd, input=b'\0'.join(raw),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    cfr_ok = r.returncode == 0
    if r.returncode:
        out.write('ATTENZIONE: confronto dei contenuti incompleto (rc=%d), "solo data" non e\' affidabile\n' % r.returncode)
    for l in r.stdout.decode('utf-8', 'surrogateescape').split('\n'):
        if l[:3] in ('<fc', '>fc') and l[12:] in stat: stat[l[12:]] = 1
class N:
    def __init__(s): s.n = [0, 0, 0]; s.d = {}; s.f = {}
root = N()
def add(p, i):
    n = root; n.n[i] += 1; s = p.split('/')
    for x in s[:-1]: n = n.d.setdefault(x, N()); n.n[i] += 1
    n.f[s[-1]] = i
for p in nuovi: add(p, 0)
for p, i in stat.items(): add(p, i)
righe = []
def riga(t, n): righe.append((t, [sum(n)] + n))
def uno(i): return [int(i == k) for k in range(3)]
def figli(n, pre, path):
    voci = []
    for k in sorted(n.d):
        x, nome, q = n.d[k], k, path + [k]
        while not x.f and len(x.d) == 1:            # catena di cartelle con un solo figlio
            k2 = next(iter(x.d)); x = x.d[k2]; nome += '/' + k2; q = q + [k2]
        if sum(x.n) == 1 and x.f: voci.append((nome + '/' + next(iter(x.f)), x.n, None, q))
        else: voci.append((nome + '/', x.n, x, q))
    if len(n.f) <= 3: voci += [(k, uno(n.f[k]), None, path) for k in sorted(n.f)]
    elif n.d: voci.append(('(file nella cartella)', [list(n.f.values()).count(i) for i in range(3)], None, path))
    for j, (nome, c, x, q) in enumerate(voci):
        ult = j == len(voci) - 1
        riga(pre + ('└── ' if ult else '├── ') + nome, c)
        prof = len(q) - (2 if q and q[0] in CONT else 1)  # livelli sotto il progetto
        # non si apre: oltre LIV, o tutto gia' identico (solo data)
        if x and prof < liv and c[0] + c[1]: figli(x, pre + ('    ' if ult else '│   '), q)
riga(SP, root.n)
figli(root, '', [])
w = min(70, max(len(t) for t, _ in righe))
fmt = lambda v: format(v, ',').replace(',', '.') if v else '-'

# ---- albero interattivo (solo se il terminale lo permette) ----
class V:                                            # una voce (riga) dell'albero
    __slots__ = ('nome', 'c', 'x', 'q', 'st', 'padre', 'liv', 'aperto', 'figli')
    def __init__(s, nome, c, x, q, st, padre):
        s.nome, s.c, s.x, s.q, s.st, s.padre = nome, c, x, q, st, padre
        s.liv = padre.liv + 1 if padre else 0
        s.aperto, s.figli = False, None             # i figli si creano alla prima apertura

def apri(v):
    if not v.x: return
    v.aperto = True
    if v.figli is not None: return
    v.figli = []
    for k in sorted(v.x.d):
        x, nome = v.x.d[k], k
        while not x.f and len(x.d) == 1:            # stessa regola del riepilogo statico
            k2 = next(iter(x.d)); x = x.d[k2]; nome += '/' + k2
        if sum(x.n) == 1 and x.f:
            f, i = next(iter(x.f.items()))
            v.figli.append(V(nome + '/' + f, None, None, v.q + nome + '/' + f, i, v))
        else: v.figli.append(V(nome + '/', x.n, x, v.q + nome + '/', None, v))
    for k in sorted(v.x.f): v.figli.append(V(k, None, None, v.q + k, v.x.f[k], v))

def visibili(v):                                    # righe a video, dall'alto in basso
    r, pila = [], [v]
    while pila:
        v = pila.pop(); r.append(v)
        if v.aperto: pila.extend(reversed(v.figli))
    return r

# ---- lettura e confronto delle due versioni di un file (sola lettura, tutto in memoria) ----
TETTO = 1 << 20                                     # byte letti al massimo per lato

class Lato:                                         # una delle due versioni
    def __init__(s, chi):
        s.chi, s.stato, s.msg = chi, 'ok', ''       # stato: ok, manca, errore
        s.dati, s.tot, s.data, s.trunc, s.mozza = b'', 0, 0, False, False
    def riempi(s, dati, dim, data, parte):
        s.dati, s.data = dati, data
        s.trunc = len(dati) < dim or (len(dati) == TETTO and dim < TETTO)
        s.tot = max(dim, len(dati))
        s.bin = b'\0' in dati or dati[:5] == b'%PDF-' or \
            len(re.findall(rb'[\x01-\x07\x0e-\x1a\x1c-\x1f]', dati)) * 10 > len(dati)
        if s.trunc and not s.bin:                   # via la riga spezzata al bordo del taglio
            k = dati.find(b'\n') + 1 if parte == 'fine' else dati.rfind(b'\n') + 1
            resto = dati[k:] if parte == 'fine' else dati[:k]
            if k and len(resto) * 2 > len(dati): s.dati = resto
            else: s.mozza = True

def grezzo(p):                                      # nome come nel log di rsync -> byte veri
    return re.sub(rb'\\#(\d{3})', lambda m: bytes([int(m.group(1), 8) & 255]), p.encode('utf-8', 'surrogateescape'))

def leggi_qui(chi, p, parte):
    import os, stat as st_
    s = Lato(chi)
    try:
        fd = os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with open(fd, 'rb') as f:
            i = os.fstat(fd)
            if not st_.S_ISREG(i.st_mode): raise OSError(0, 'non e\' un file normale')
            if parte == 'fine' and i.st_size > TETTO: f.seek(i.st_size - TETTO)
            s.riempi(f.read(TETTO), i.st_size, i.st_mtime, parte)
    except (FileNotFoundError, NotADirectoryError): s.stato = 'manca'
    except OSError as e: s.stato, s.msg = 'errore', e.strerror or str(e)
    return s

def leggi_la(chi, host, p, parte):
    import shlex
    s = Lato(chi)
    # surrogateescape: anche i nomi non UTF-8 arrivano byte per byte, tra apici
    q = shlex.quote(p.decode('utf-8', 'surrogateescape'))
    cmd = ('export LC_ALL=C; echo @@GRYNC@@; stat -c "%%s %%Y %%F" -- %s || exit 0; '
           'if [ -f %s ] && [ ! -L %s ]; then %s -c %d -- %s; fi'
           % (q, q, q, 'tail' if parte == 'fine' else 'head', TETTO, q)).encode('utf-8', 'surrogateescape')
    try:
        # sessione propria: ssh non ha terminale a cui chiedere, e Ctrl-C lo ferma solo da qui
        c = subprocess.Popen(['ssh', '-n', '-T', '-x', '-a', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8',
                              '-o', 'ServerAliveInterval=5', '-o', 'ServerAliveCountMax=3',
                              '-o', 'ControlMaster=no', '-o', 'ControlPath=none', host, cmd],
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
    except OSError as x: s.stato, s.msg = 'errore', 'ssh: %s' % x.strerror; return s
    try: o, e = c.communicate()
    except BaseException: c.kill(); c.wait(); raise
    rc = c.returncode
    e = e.decode('utf-8', 'surrogateescape').strip()
    ultima = e.split('\n')[-1]; breve = ultima.rsplit(': ', 1)[-1]
    _, segno, o = o.partition(b'@@GRYNC@@\n')
    capo, _, dati = o.partition(b'\n')
    m = re.match(rb'(\d+) (-?\d+) (.*)', capo)
    if not segno or (rc and not m): s.stato, s.msg = 'errore', 'ssh rc=%d %s' % (rc, ultima)
    elif not m:
        if 'No such file' in e or 'Not a directory' in e: s.stato = 'manca'
        else: s.stato, s.msg = 'errore', breve or 'stat non riuscito'
    elif not m.group(3).startswith(b'regular'):
        s.stato, s.msg = 'errore', 'non e\' un file normale (%s)' % m.group(3).decode('ascii', 'replace')
    elif rc: s.stato, s.msg = 'errore', breve or 'lettura non riuscita, rc=%d' % rc
    else: s.riempi(dati, int(m.group(1)), int(m.group(2)), parte)
    return s

def json_a_capo(t):                                 # solo rientri: valori, ordine e doppioni restano com'erano
    import json
    try: json.loads(t)
    except (ValueError, RecursionError): return None
    r, liv, prec = [], 0, ''
    for k in re.findall(r'"[^"\\]*(?:\\.[^"\\]*)*"|[{}\[\],:]|[^\s{}\[\],:"]+', t):
        if k in '}]':
            liv -= 1
            if prec not in ('{', '['): r.append('\n' + '  ' * liv)
        elif prec in ('{', '[', ','): r.append('\n' + '  ' * liv)
        r.append(': ' if k == ':' else k)
        if k in '{[': liv += 1
        prec = k
    return ''.join(r)

def allinea(a, b):                                  # [(segno, riga qui, riga la')], allineate da diff
    import tempfile
    with tempfile.TemporaryFile() as fa, tempfile.TemporaryFile() as fb:       # file senza nome: spariscono da soli
        for f, x in ((fa, a), (fb, b)):
            f.write(''.join(y + '\n' for y in x).encode('utf-8', 'surrogateescape')); f.flush()
        fd = fa.fileno(), fb.fileno()
        d = subprocess.run(['diff', '-a', '/dev/fd/%d' % fd[0], '/dev/fd/%d' % fd[1]], pass_fds=fd,
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if d.returncode > 1: raise OSError(0, 'diff: ' + d.stderr.decode('utf-8', 'replace').strip())
    r, i, j = [], 0, 0
    for m in re.finditer(rb'^(\d+)(?:,(\d+))?([acd])(\d+)(?:,(\d+))?$', d.stdout, re.M):
        x, x2, y, y2 = int(m.group(1)), int(m.group(2) or m.group(1)), int(m.group(4)), int(m.group(5) or m.group(4))
        if m.group(3) != b'a': x -= 1               # con a la riga a sinistra e' quella prima, con d quella a destra
        if m.group(3) != b'd': y -= 1
        if m.group(3) == b'a': x2 = x
        if m.group(3) == b'd': y2 = y
        while i < x: r.append((' ', a[i], b[j])); i += 1; j += 1
        while i < x2 and j < y2: r.append(('|', a[i], b[j])); i += 1; j += 1
        while i < x2: r.append(('<', a[i], '')); i += 1
        while j < y2: r.append(('>', '', b[j])); j += 1
    return r + [(' ', x, y) for x, y in zip(a[i:], b[j:])]

def confronta(v):                                   # -> lati, righe, esito, JSON formattato
    parte = 'fine' if re.search(r'\.(log|out|err)(\.\d+)?$|/logs?/[^/]*$', v.q) else 'inizio'
    p = grezzo(v.q[len(SP):])
    A, B = lati = [leggi_la(chi, h, d.encode('utf-8', 'surrogateescape') + p, parte) if h else
                   leggi_qui(chi, d.encode('utf-8', 'surrogateescape') + p, parte)
                   for chi, h, d in ((CHI_A, SH, SP), (CHI_B, DH, DP))]
    ok = [l for l in lati if l.stato == 'ok']
    for l in lati:
        l.parte = parte
        if l.stato == 'errore': esito = '%s non leggibile: %s' % (l.chi, l.msg)
    binario, js, righe = any(l.bin for l in ok), False, []
    uguali = len(ok) == 2 and (A.dati == B.dati and not A.trunc and not B.trunc or
                               v.st == 2 and cfr_ok and A.trunc and A.tot == B.tot and A.dati == B.dati)
    if ok and not binario:
        t = [l.dati.decode('utf-8', 'surrogateescape') for l in ok]
        if not any(l.trunc for l in ok) and any(len(r) > 500 for x in t for r in x.split('\n')):
            f = [json_a_capo(x.lstrip('\ufeff')) for x in t]
            if None not in f: t, js = f, True
        t = [x.split('\n') for x in t]
        for x in t:
            if x[-1] == '': x.pop()
        if len(ok) == 1 or uguali: righe = [(None, x, '') for x in t[0]]        # una colonna sola
        else: righe = allinea(*t)
    if any(l.stato == 'errore' for l in lati): pass
    elif B.stato == 'manca': esito = 'non esiste ' + SU_B if ok else 'il file non esiste piu\' da nessuna parte'
    elif A.stato == 'manca': esito = 'non esiste piu\' %s, solo %s' % (SU_A, SU_B)
    elif uguali: esito = 'contenuto identico'
    elif binario or any(r[0] != ' ' for r in righe): esito = 'contenuto diverso'
    elif A.trunc or B.trunc: esito = 'parte mostrata uguale, il resto ' + ('e\' diverso' if A.tot != B.tot or v.st == 1 else 'non e\' verificato')
    else: esito = 'diversi solo negli a capo' + (' o negli spazi del JSON' if js else ' a fine file')
    if binario: esito += ' (file binario: contenuto non mostrato)'
    return lati, righe, esito, js

def interattivo():
    import os, time
    if not (os.isatty(0) and os.isatty(1)): return
    try:
        import curses, locale, signal, unicodedata
        curses.setupterm(os.environ.get('TERM') or 'dumb', 1)
        if not (curses.tigetstr('cup') and curses.tigetstr('clear')): return
    except Exception: return                        # niente curses o TERM non adatto
    try: locale.setlocale(locale.LC_ALL, '')
    except locale.Error: pass
    for loc in ('C.UTF-8', 'en_US.UTF-8'):          # il riepilogo e' comunque in UTF-8
        if locale.nl_langinfo(locale.CODESET).upper() in ('UTF-8', 'UTF8'): break
        try: locale.setlocale(locale.LC_CTYPE, loc)
        except locale.Error: pass
    utf = locale.nl_langinfo(locale.CODESET).upper() in ('UTF-8', 'UTF8')
    CHIUSO, APERTO, TAGLIO = ('▸ ', '▾ ', '…') if utf else ('+ ', '- ', '~')
    os.environ.setdefault('ESCDELAY', '100')        # Esc risponde subito
    for k in ('LINES', 'COLUMNS'): os.environ.pop(k, None)

    def larg(ch):
        if unicodedata.combining(ch): return 0
        return 2 if unicodedata.east_asian_width(ch) in 'WF' else 1
    def pulito(s):                                  # caratteri non mostrabili -> ?
        return ''.join('?' if unicodedata.category(ch)[0] == 'C' or not (utf or ch < '\x7f') else ch for ch in s)
    def taglia(s, w):                               # accorcia a w colonne
        if sum(map(larg, s)) <= w: return s
        r, n = '', 0
        for ch in s:
            n += larg(ch)
            if n > w - 1: break
            r += ch
        return r + TAGLIO if w > 0 else ''

    radice = V(SP, root.n, root, SP, None, None)
    apri(radice)
    for v in radice.figli:
        if v.nome[:-1] in CONT: apri(v)
    fine = [0]                                      # segnale ricevuto
    COL = [('totale', 10), ('nuovi', 10), ('diversi', 10), ('solo data', 12)]
    STATO = ['nuovo', 'diverso', 'solo data']

    # ---- le due versioni di un file, come testo nel terminale normale ----
    def codice(m):
        ch = m.group(); n = ord(ch)
        if n < 32 or n == 127: return ch if ch == '\t' else '^' + chr(n ^ 64)
        if 0xdc80 <= n <= 0xdcff: return '<%02X>' % (n - 0xdc00)       # byte non UTF-8
        return '<U+%04X>' % n if not utf or unicodedata.category(ch) in ('Cc', 'Cf', 'Cs', 'Co', 'Cn', 'Zl', 'Zp') else ch
    def mostra(s):                                  # nessun carattere di controllo arriva al terminale
        return re.sub(r'[^\x20-\x7e]', codice, s).expandtabs(4)
    def acapo(s, w):                                # a capo ogni w colonne, senza tagliare nulla
        r = ['']; n = 0
        if re.match('[\x20-\u02ff]*$', s): return [s[i:i + w] for i in range(0, len(s), w)] or r
        for ch in s:
            n += larg(ch)
            if n > w: r.append(''); n = larg(ch)
            r[-1] += ch
        return r
    def dim(n):
        if n < 1024: return '%d B' % n
        return ('%.1f KB' % (n / 1024) if n < 1 << 20 else '%.1f MB' % (n / (1 << 20))).replace('.', ',')

    def stile(nome, *arg):                          # sequenza del terminale, vuota se non la conosce
        s = curses.tigetstr(nome) or b''
        return re.sub(rb'\$<[^>]*>', b'', curses.tparm(s, *arg) if arg and s else s).decode('latin-1')

    def pagina(v):
        FINE, FORTE, INV = stile('sgr0'), stile('bold'), stile('rev')
        COLORE = {'<': 2, '|': 3, '>': 1} if curses.tigetnum('colors') >= 8 else {}
        out.write('\ncarico… (Ctrl-C annulla)\n' if utf else '\ncarico... (Ctrl-C annulla)\n'); out.flush()
        lati, righe, esito, js = confronta(v)
        solo = False; diverse = any(r[0] and r[0] != ' ' for r in righe)

        def testo():                                # (a che punto siamo, riga a video), una alla volta
            W = os.get_terminal_size(1).columns
            capo = [(FORTE, mostra(v.q)), (FORTE, esito)]
            for l in lati:
                if l.stato != 'ok': capo.append(('', '%-*s %s' % (LARGO, l.chi, 'non esiste' if l.stato == 'manca' else 'non leggibile'))); continue
                capo.append(('', '%-*s %s  %s' % (LARGO, l.chi, dim(l.tot), time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(l.data)))))
                if l.trunc and not l.bin:
                    capo.append((FORTE + INV, '[TRUNC] %s: %s %s su %s%s' % (l.chi, 'ultimi' if l.parte == 'fine' else 'primi', dim(len(l.dati)),
                                                                            dim(l.tot), ', con una riga tagliata' if l.mozza else '')))
            if diverse and any(l.trunc and l.parte == 'fine' for l in lati) and lati[0].tot != lati[1].tot:
                capo.append(('', 'le due parti partono da punti diversi del file: le prime righe possono sembrare diverse solo per questo'))
            if js: capo.append(('', 'JSON su una riga: formattato con rientri per leggerlo'))
            if diverse: capo.append(('', '%s a sinistra, %s a destra:  | cambiata  < solo %s  > solo %s' % (CHI_A, CHI_B, SU_A, SU_B)))
            for a, s in capo:
                for x in acapo(mostra(s), W - 1): yield 0, a + x + FINE
            yield 0, '-' * (W - 1)
            salt = 0
            for n, (g, a, b) in enumerate(righe + [('fine', '', '')], 1):
                if solo and g == ' ': salt += 1; continue
                if salt: yield n, '--- %s righe uguali ---' % fmt(salt); salt = 0
                if g == 'fine': break
                W = os.get_terminal_size(1).columns
                w = max(2, (W - 4) // 2 if g else W - 1)
                a, b = acapo(mostra(a), w), acapo(mostra(b), w) if g else []
                m = max(len(a), len(b))
                for i in range(m):
                    x, y = a[i] if i < len(a) else '', b[i] if i < len(b) else ''
                    if g: x += ' ' * (w - sum(map(larg, x))) + ' %s ' % g + y
                    yield n - 1 + (i + 1) / m, stile('setaf', COLORE[g]) + x + FINE if g in COLORE else x

        flusso, finito, punto = testo(), False, 0
        resta = os.get_terminal_size(1).lines - 1
        while True:
            while resta > 0 and not finito:
                try: punto, x = next(flusso)
                except StopIteration: finito = True; break
                out.write(x + '\n'); resta -= 1
            s = '-- fine --' if finito else '-- %d%% -- Spazio avanti, Invio riga,' % min(99, 100 * punto // max(1, len(righe)))
            s = taglia(s + (' d %s,' % ('tutto' if solo else 'solo differenze') if diverse else '') + ' Ctrl-D torna all\'albero',
                       os.get_terminal_size(1).columns - 1)
            out.write(INV + s + FINE); out.flush()
            k = os.read(0, 1)
            out.write('\r' + ' ' * len(s) + '\r')
            if k in (b'', b'\x04', b'q'): return
            if k == b' ': resta = os.get_terminal_size(1).lines - 1
            elif k == b'\n': resta = 1
            elif k == b'd' and diverse:
                solo = not solo; flusso, finito = testo(), False
                out.write('\n'); resta = os.get_terminal_size(1).lines - 1

    def guarda(scr, v):                             # sospende l'albero, mostra il file, riprende l'albero
        import termios, tty
        def basta(n, _):                            # Ctrl-C torna all'albero, gli altri segnali escono da tutto
            signal.signal(signal.SIGINT, signal.SIG_IGN)
            if n != signal.SIGINT: fine[0] = n
            raise KeyboardInterrupt
        curses.def_prog_mode(); curses.endwin()
        modo = termios.tcgetattr(0)
        prima = {s: signal.getsignal(s) for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)}
        try:
            tty.setcbreak(0)
            m = termios.tcgetattr(0); m[6][termios.VSUSP] = b'\0'; termios.tcsetattr(0, termios.TCSANOW, m)   # niente Ctrl-Z qui
            for s in prima: signal.signal(s, basta)
            try: pagina(v)
            except Exception as e:
                out.write('non riesco a mostrarlo: %s\nun tasto torna all\'albero' % mostra(str(e))); out.flush(); os.read(0, 1)
        except KeyboardInterrupt: pass
        finally:
            for s in prima: signal.signal(s, prima[s])
            try: out.write(stile('sgr0') + '\n'); out.flush(); termios.tcsetattr(0, termios.TCSAFLUSH, modo)
            except (OSError, termios.error): pass   # terminale sparito: se ne accorge l'albero
            curses.reset_prog_mode(); scr.clearok(True); scr.refresh()

    def ciclo(scr):
        curses.noecho(); curses.cbreak(); scr.keypad(True); scr.timeout(500)
        try: curses.curs_set(0)
        except curses.error: pass
        colori = [0, 0, 0]
        try:
            curses.start_color(); curses.use_default_colors()
            curses.init_pair(1, curses.COLOR_GREEN, -1); curses.init_pair(2, curses.COLOR_YELLOW, -1)
            colori = [curses.color_pair(1), curses.color_pair(2), 0]
        except curses.error: pass
        try: curses.mousemask(curses.ALL_MOUSE_EVENTS | ROTGIU); curses.mouseinterval(0)
        except curses.error: pass
        curses.flushinp()                           # via i tasti premuti durante la prova
        righe, cur, top, vuoti = visibili(radice), 0, 0, 0
        while not fine[0]:
            H, W = scr.getmaxyx()
            v = righe[cur]
            # percorso completo in basso: va a capo se non sta in una riga
            perc = pulito(v.q) + ('  [%s]' % STATO[v.st] if v.st is not None else '')
            pr, r, n = [], '', 0
            for ch in perc:
                if n + larg(ch) > max(2, W - 1): pr.append(r); r, n = '', 0
                r += ch; n += larg(ch)
            pr.append(r); pr = pr[:max(1, H - 4)]
            alt = max(1, H - 2 - len(pr))           # righe disponibili per l'albero
            top = max(0, min(top, cur, len(righe) - alt))
            if cur >= top + alt: top = cur - alt + 1
            # terminale stretto: si rinuncia prima a totale, poi a solo data, ecc.
            cols = [(i, t, w) for i, (t, w) in enumerate(COL)]
            for via in (0, 3, 2, 1):
                if W - sum(w for _, _, w in cols) >= 20: break
                cols = [c for c in cols if c[0] != via]
            wn = min(W - 1 - sum(w for _, _, w in cols), 100)

            def metti(y, x, s, a=0):
                if 0 <= y < H and 0 <= x < W - 1 and s:
                    try: scr.addstr(y, x, taglia(s, W - 1 - x), a)
                    except curses.error: pass       # finestra cambiata nel frattempo
            scr.erase()
            metti(0, 0, taglia('da copiare ' + SU_B, wn), curses.A_BOLD)
            x = wn
            for i, t, w in cols: metti(0, x, t.rjust(w), curses.A_BOLD); x += w
            for y, u in enumerate(righe[top:top + alt], 1):
                sel = curses.A_REVERSE if top + y - 1 == cur else 0
                if sel: metti(y, 0, ' ' * (W - 1), sel)
                s = '  ' * min(u.liv, max(0, wn // 2 - 8)) + ((APERTO if u.aperto else CHIUSO) if u.x else '  ')
                a = sel or (colori[u.st] if u.st is not None else 0)
                metti(y, 0, taglia(s + pulito(u.nome), wn), a)
                x = wn
                for i, _, w in cols:
                    if u.x: s = fmt(sum(u.c) if i == 0 else u.c[i - 1])
                    else: s = STATO[u.st] if i == u.st + 1 else ''
                    metti(y, x, s.rjust(w), sel or (colori[i - 1] if i and s != '-' else 0))
                    x += w
            for y, s in enumerate(pr): metti(H - 1 - len(pr) + y, 0, s, curses.A_BOLD)
            metti(H - 1, 0, '%d/%d  q esce  Invio apre/chiude  e apre tutto  c chiude tutto  %s PagSu PagGiù'
                  % (cur + 1, len(righe), '←→↑↓' if utf else 'frecce'))
            scr.refresh()

            t0 = time.time(); k = scr.getch()
            while k == -1 and not fine[0]:
                # terminale sparito: getch torna subito, senza aspettare
                vuoti = vuoti + 1 if time.time() - t0 < 0.05 else 0
                if vuoti > 50: return
                t0 = time.time(); k = scr.getch()
            vuoti = 0
            if fine[0]: return
            if k == 27:                             # Esc da solo, o sequenza non riconosciuta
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
            cambia = False                          # apri/chiudi il nodo corrente
            if k in (ord('q'), ord('Q')): return
            elif k in (curses.KEY_UP, ord('k')): cur -= 1
            elif k in (curses.KEY_DOWN, ord('j')): cur += 1
            elif k == curses.KEY_PPAGE: cur -= alt; top -= alt
            elif k == curses.KEY_NPAGE: cur += alt; top += alt
            elif k == curses.KEY_HOME: cur = 0
            elif k == curses.KEY_END: cur = len(righe) - 1
            elif k in (10, 13, 32, curses.KEY_ENTER): cambia = True
            elif k == curses.KEY_RIGHT: cambia = not v.aperto
            elif k == curses.KEY_LEFT:
                if v.aperto: cambia = True
                elif v.padre: cur = righe.index(v.padre)
            elif k == ord('e') and v.x:
                pila = [v]
                while pila:
                    u = pila.pop(); apri(u); pila.extend(f for f in u.figli if f.x)
                righe = visibili(radice)
            elif k == ord('c'):
                while v.liv > 1: v = v.padre        # il cursore resta sul ramo di primo livello
                pila = [radice]
                while pila:
                    u = pila.pop(); u.aperto = False
                    pila.extend(f for f in u.figli or () if f.x)
                radice.aperto = True
                righe = visibili(radice); cur = righe.index(v)
            elif k == curses.KEY_MOUSE:
                try: _, _, y, _, b = curses.getmouse()
                except curses.error: continue
                if b & (curses.BUTTON1_PRESSED | curses.BUTTON1_CLICKED):
                    if 1 <= y <= alt and top + y - 1 < len(righe):
                        cur = top + y - 1; v = righe[cur]; cambia = True
                elif b & curses.BUTTON4_PRESSED: cur -= 3; top -= 3                  # rotella su
                elif b & ROTGIU: cur += 3; top += 3
            if cambia and v.x:
                if v.aperto: v.aperto = False
                else: apri(v)
                righe = visibili(radice)
            elif cambia: guarda(scr, v)
            cur = max(0, min(cur, len(righe) - 1))

    # rotella giu': tasto 5 con ncurses 6; ncurses 5 non lo ha e la segnala cosi'
    ROTGIU = 0x200000 if curses.REPORT_MOUSE_POSITION != 0x8000000 else 0x8000000
    vecchi = {}
    errore = None
    try:
        for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            vecchi[s] = signal.signal(s, lambda n, _: fine.__setitem__(0, n))
        try:
            scr = curses.initscr()
            try: ciclo(scr)
            finally:
                try: scr.keypad(False); curses.echo(); curses.nocbreak()
                finally: curses.endwin()
        except Exception as e: errore = e
    finally:
        for s in vecchi: signal.signal(s, vecchi[s])
    if fine[0] in (signal.SIGTERM, signal.SIGHUP): os.kill(os.getpid(), fine[0])
    if errore: sys.stderr.write('albero interattivo interrotto: %r\n' % errore)

if tui and (nuovi or stat): interattivo()

out.write(' ' * w + '%10s%10s%10s%12s\n' % ('totale', 'nuovi', 'diversi', 'solo data'))
for t, c in righe:
    if len(t) > w: t = t[:w - 1] + '…'
    out.write(t.ljust(w) + '%10s%10s%10s%12s\n' % tuple(map(fmt, c)))
out.write('\nnuovi = non esistono ' + SU_B + '; diversi = sovrascritti con altro contenuto; solo data = contenuto gia\' identico\n')
out.write('in piu\': %d cartelle nuove, %d link nuovi o cambiati\n' % (ndir, nlink))
PY
}

echo "${SH:+$SH:}$SP  ->  ${DH:+$DH:}$DP"
echo "== PROVA =="
lancia -n > "$DRY" 2>&1
RC=$?; echo "rsync rc=$RC"
check_rc "$RC" "$DRY" PROVA; R=$?
[ "$R" = 1 ] && exit 2
[ "$R" = 23 ] && [ "$GO" = 1 ] && { echo "stop: risolvi gli avvisi prima del vero"; exit 2; }

BAD=$(grep -E "^[<>ch.*]" "$DRY" | grep -E "$PROT")
if [ -n "$BAD" ] && [ "$GO" = 0 ]; then echo "attenzione: $(wc -l <<<"$BAD") file protetti nell'elenco, con go mi fermerei"
elif [ -n "$BAD" ]; then echo "== STOP: file protetti nell'elenco =="; echo "$BAD"; exit 3; fi
albero "$DRY" || echo "riepilogo non riuscito, vedi $DRY"
echo "log completo: $DRY"
echo "file da trasferire: $(grep -cE '^[<>]f' "$DRY")"
[ "$GO" = 1 ] || { echo "(solo prova; per il vero: $0$(printf ' %q' "${ARG[@]}") go)"; exit 0; }

echo "== VERO =="
lancia > "$REAL" 2>&1
RC=$?; echo "rsync rc=$RC"
check_rc "$RC" "$REAL" VERO; R=$?
[ "$R" = 1 ] && exit 4
echo "file trasferiti: $(grep -cE '^[<>]f' "$REAL")"
echo "finito, log: $REAL"
