# grync

Confronta due cartelle con `rsync`, mostra che cosa verrebbe copiato in un albero da aprire e chiudere nel terminale e, solo se lo chiedi, copia. Le cartelle possono essere locali o remote via ssh, anche tutte e due.

![Albero con file nuovi, diversi e con solo la data cambiata](screenshots/albero.png)

## Uso

```bash
git clone https://github.com/lhenry2k/grync.git
cd grync
cp grync-exclude.example.txt grync-exclude.txt
./grync.bash /cartella/locale host:/cartella/remota
```

Questa è una prova: non scrive nulla nella destinazione. Per copiare davvero aggiungi `go` in fondo:

```bash
./grync.bash /cartella/locale host:/cartella/remota go
```

Ogni cartella può essere un percorso locale, `host:/percorso` o `host://percorso`. Se sono tutte e due remote, `rsync` gira sull'host di origine, che deve poter entrare via ssh in quello di destinazione.

## Che cosa significano le colonne

- **nuovi**: non esistono nella destinazione
- **diversi**: verrebbero sovrascritti con un altro contenuto
- **solo data**: contenuto già identico, verificato con checksum

## Le due versioni di un file

Invio su un file mostra le due versioni affiancate. Ctrl-D torna all'albero.

![Due versioni di un file affiancate](screenshots/confronto.png)

`d` mostra solo le differenze:

![Solo le righe diverse](screenshots/differenze.png)

Oltre 1 MB per lato si vede solo l'inizio, o la fine per i log, con `[TRUNC]` in evidenza.

## Tasti

| Tasto | Nell'albero |
|---|---|
| Frecce, `j` `k`, PagSu, PagGiù, Home, Fine | spostarsi |
| Invio, Spazio, clic | aprire o chiudere un nodo, aprire un file |
| Destra / sinistra | aprire / chiudere o andare al padre |
| `e` / `c` | aprire tutto sotto il nodo / chiudere tutto |
| `q`, Esc | uscire e stampare il riepilogo |

| Tasto | In un file |
|---|---|
| Spazio / Invio | pagina dopo / riga dopo |
| `d` | solo differenze o tutto |
| Ctrl-D, `q` | tornare all'albero |

## Impostazioni

- `grync-exclude.txt`: esclusioni, nella sintassi di `rsync --exclude-from`. Obbligatorio.
- `grync.conf`: facoltativo, vedi `grync.conf.example`. Definisce i nomi protetti che bloccano `go`, la cartella da cui partono le esclusioni e le cartelle che contengono progetti.
- `NOTUI=1`: solo il riepilogo statico. `LIV=n`: quanti livelli mostra.

I primi due file sono in `.gitignore`: possono rivelare nomi e percorsi privati.

## Da sapere

- Non cancella nulla nella destinazione.
- Non elenca i file che esistono solo nella destinazione, quelli che lì sono più recenti e quelli esclusi.
- Mantiene permessi, proprietario e gruppo per quanto l'utente ssh può impostarli.
- I log completi di rsync restano in `/tmp/grync.*.log`, con i nomi dei file.

## Requisiti

Bash, Python 3.6 o successivo con `curses`, `rsync`, `diff` e, per le cartelle remote, `ssh`.
