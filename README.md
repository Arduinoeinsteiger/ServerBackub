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

Nächtliche Sicherung einschalten:

```bash
bash install-timer.sh
```

Standard ist täglich 03:15 Uhr mit bis zu 15 Minuten Streuung. Andere Zeit:
`BACKUP_TIME=02:00 bash install-timer.sh`. Durch `Persistent=true` holt systemd
den Lauf nach, wenn der NUC zur geplanten Zeit aus war.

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
| `install-timer.sh` | systemd-Timer für die nächtliche Sicherung |
| `backup.conf.example` | Vorlage für Pfade und Aufbewahrung |
