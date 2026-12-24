# ServerBackub — Sicherung des NUC

Sicherungsskripte für den FeTroc-Autoposter-Stack auf dem NUC
([`Fetroc`](https://github.com/Arduinoeinsteiger/Fetroc)).

> ⚠️ **Dieses Repository ist öffentlich.** Hier liegen ausschließlich Skripte.
> Die Sicherungen selbst dürfen hier **niemals** landen — sie enthalten den
> `N8N_ENCRYPTION_KEY`, den Cloudflare-Tunnel-Token und sämtliche Plattform-Tokens.
> Die `.gitignore` schließt `backups/` und alle Archive aus. Vor jedem Commit
> trotzdem kurz `git status` prüfen.

---

## Was gesichert wird

| Inhalt | Warum |
|--------|-------|
| n8n-Datenvolumen | Workflows, Credentials, Ausführungshistorie — nicht wiederherstellbar |
| Portainer-Volumen | Admin-Konto und Einstellungen |
| `.env` | Verschlüsselungsschlüssel und alle Tokens |
| `cloudflared/` | Tunnel-Credentials, falls lokal verwaltet |

Nicht gesichert wird, was ohnehin im Git liegt: Compose-Datei, Installationsskripte
und die Workflows als JSON. Die holt ein `git clone` zurück.

---

## Einrichten

```bash
git clone https://github.com/Arduinoeinsteiger/ServerBackub.git
cd ServerBackub
cp backup.conf.example backup.conf
nano backup.conf          # STACK_DIR und BACKUP_DIR anpassen
```

`BACKUP_DIR` möglichst auf eine zweite Platte oder einen Netzwerkspeicher legen.
Eine Sicherung auf derselben Platte hilft beim Plattendefekt nicht.

---

## Sicherungsaufträge

Jeder Auftrag ist eine eigene Konfiguration unter `jobs/`. Zwei sind vorbereitet:

| Auftrag | Ziel | Inhalt |
|---------|------|--------|
| `desktop` | `~/Schreibtisch/NUC-Sicherungen` auf dem NUC | nur Systemzustand (`MODE="snapshot"`) |
| `usb` | `/mnt/usb/NUC-Sicherungen` | nur Systemzustand (`MODE="snapshot"`) |

```bash
cp jobs/desktop.conf.example jobs/desktop.conf
cp jobs/usb.conf.example jobs/usb.conf
nano jobs/usb.conf                       # Einhängepunkt des Sticks prüfen

JOB=desktop bash install-timer.sh
JOB=usb BACKUP_TIME=04:00 bash install-timer.sh
```

Das legt `nuc-backup@desktop.timer` und `nuc-backup@usb.timer` an. Standard ist
täglich 03:15 Uhr mit bis zu 15 Minuten Streuung; `Persistent=true` holt den Lauf
nach, wenn der NUC zur geplanten Zeit aus war.

Steckt kein Stick, endet der `usb`-Auftrag ohne Fehler — ein nächtlicher Auftrag
soll nicht jedes Mal rot werden, nur weil gerade nichts angeschlossen ist. Dafür
sorgt `REQUIRE_MOUNT`.

### `MODE` — was ein Auftrag sichert

| Wert | Inhalt |
|------|--------|
| `data` | n8n-Volumen, Portainer-Volumen, `.env`, `cloudflared/` |
| `snapshot` | nur der Systemzustand als Btrfs-/LVM-Schnappschuss |
| `both` | beides |

> ⚠️ `MODE="snapshot"` setzt **Btrfs oder LVM** voraus. Auf einem gewöhnlichen
> ext4 ohne LVM sind keine Schnappschüsse möglich — der Auftrag bricht dann mit
> einem Fehler ab, statt Erfolg zu melden und nichts zu sichern. Vorher prüfen:
>
> ```bash
> bash snapshot.sh --detect
> ```
>
> Im Schnappschuss stecken die Docker-Volumen nur so mit drin, wie sie im
> laufenden Betrieb auf der Platte lagen. Für einen sauber angehaltenen Stand der
> n8n-Datenbank zusätzlich einen Auftrag mit `MODE="data"` oder `MODE="both"`.

---

## Sichern

```bash
bash backup.sh
```

Das Skript hält n8n für die Dauer der Sicherung an — eine SQLite-Datei im laufenden
Betrieb zu kopieren kann einen halb geschriebenen Stand erwischen — und startet es
danach wieder. Es schreibt `nuc-JJJJMMTT-HHMMSS.tar.gz` samt Prüfsumme und räumt
Sicherungen über `KEEP` hinaus ab.

Im Archiv liegt ein `MANIFEST.txt` mit Zeitpunkt, Host, Volumennamen und dem
Container-Zustand — im Ernstfall weiß man sonst nicht, woher ein Archiv stammt.

---

## Zurücksichern

```bash
bash restore.sh backups/nuc-20261224-031500.tar.gz
```

Das Skript prüft die Prüfsumme, zeigt das Manifest, fragt nach und stoppt dann den
Stack, bevor es die Volumen überschreibt. Die bisherige `.env` wird als
`.env.vor-restore-<zeitstempel>` beiseitegelegt.

Ohne Rückfrage (für Skripte): `FORCE=1 bash restore.sh <archiv>`

### Warum die Reihenfolge wichtig ist

n8n legt den Verschlüsselungsschlüssel **zweimal** ab: in der Umgebung und im
Volumen unter `/home/node/.n8n/config`. Weichen beide voneinander ab, startet n8n
gar nicht mehr und meldet `Mismatching encryption keys` — sichtbar nur im
Container-Log, von außen sieht man bloß eine Restart-Schleife.

Deshalb sichert `restore.sh` erst zurück und startet danach. Hängt n8n trotzdem:

```bash
docker logs --tail 30 n8n | grep -i encryption
```

Dann den `N8N_ENCRYPTION_KEY` aus der mitgesicherten `.env` übernehmen und
`docker compose up -d` erneut ausführen.

---

## Umzug auf eine andere Maschine

Sicherung dort einspielen, wo der Stack neu aufgesetzt wird:

```bash
git clone https://github.com/Arduinoeinsteiger/Fetroc.git
cd Fetroc
# Archiv entpacken, Schlüssel aus der gesicherten .env lesen, dann:
N8N_ENCRYPTION_KEY=<alter-key> bash install.sh
```

Ausführlich in [`DEPLOY.md`](https://github.com/Arduinoeinsteiger/Fetroc/blob/main/DEPLOY.md)
im Fetroc-Repo.

---

## Dateien

| Datei | Zweck |
|-------|-------|
| `backup.sh` | Sicherung erstellen, alte abräumen |
| `restore.sh` | Sicherung zurückspielen |
| `snapshot.sh` | Systemschnappschuss (Btrfs/LVM), `--detect` meldet nur den Befund |
| `install-timer.sh` | systemd-Timer je Auftrag |
| `backup.conf.example` | Vorlage für Pfade und Aufbewahrung |
| `jobs/desktop.conf.example` | Auftrag „desktop" |
| `jobs/usb.conf.example` | Auftrag „usb" |

---

## Wie groß werden die Sicherungen?

Gemessen an einem Stack mit den vier Workflows und ohne Ausführungshistorie:

| Inhalt | roh | im Archiv |
|--------|-----|-----------|
| n8n-Volumen | 7,9 MB | 598 KB |
| Portainer-Volumen | 76 KB | 2,9 KB |
| `.env` | 3,8 KB | 3,7 KB |
| **Archiv gesamt** | | **580 KB** |

Eine Datensicherung bleibt also klein; auch mit Ausführungshistorie sind es eher
Megabyte als Gigabyte. 30 Stück davon passen auf jeden Stick.

Ein **Systemschnappschuss mit Export** ist etwas völlig anderes: Da wird die ganze
Platte geschrieben, also zweistellige Gigabyte. Dafür muss der Stick entsprechend
groß sein.
