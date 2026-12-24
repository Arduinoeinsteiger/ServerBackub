#!/usr/bin/env bash
#
# Sicherung des NUC-Autoposter-Stacks.
#
#   bash backup.sh                      # Standardpfade, siehe backup.conf.example
#   STACK_DIR=/pfad/zum/stack bash backup.sh
#
# Gesichert wird alles, was eine Neuinstallation nicht wiederherstellen kann:
#   - n8n-Datenvolumen  (Workflows, Credentials, Ausfuehrungshistorie)
#   - Portainer-Volumen (Admin-Konto, Einstellungen)
#   - .env              (Schluessel und Tokens)
#   - cloudflared/      (Tunnel-Credentials, falls lokal verwaltet)
#
# Nicht gesichert wird, was im Git liegt: Compose-Datei, Skripte, Workflows
# als JSON. Die holt man sich mit einem Clone zurueck.
#
# ACHTUNG: Das Ergebnis enthaelt den N8N_ENCRYPTION_KEY und saemtliche Tokens.
# Entsprechend behandeln - nicht in ein Git-Repository, nicht ungeschuetzt teilen.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Konfiguration: backup.conf ueberschreibt die Standardwerte.
[ -f "${SCRIPT_DIR}/backup.conf" ] && . "${SCRIPT_DIR}/backup.conf"

# Verzeichnis des Autoposter-Stacks (dort liegen docker-compose.yml und .env).
STACK_DIR="${STACK_DIR:-$HOME/Fetroc}"
# Zielverzeichnis fuer die Archive.
BACKUP_DIR="${BACKUP_DIR:-${SCRIPT_DIR}/backups}"
# Wie viele Sicherungen aufbewahrt werden.
KEEP="${KEEP:-14}"

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\n\033[1;33m!! %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mXX %s\033[0m\n' "$*" >&2; exit 1; }

command -v docker >/dev/null 2>&1 || die "docker nicht gefunden."
[ -f "${STACK_DIR}/docker-compose.yml" ] \
  || die "Keine docker-compose.yml in ${STACK_DIR}. STACK_DIR setzen oder backup.conf anlegen."

cd "$STACK_DIR"

# Volumennamen aus Compose aufloesen statt zu raten: sie tragen den
# Projektordner als Praefix, und der heisst nicht ueberall gleich.
resolve_volume() {
  docker compose config --format json 2>/dev/null \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get('volumes',{}).get('$1',{}).get('name',''))" 2>/dev/null
}

N8N_VOL="$(resolve_volume n8n_data)"
PORTAINER_VOL="$(resolve_volume portainer_data)"
[ -n "$N8N_VOL" ] || die "n8n_data-Volume liess sich nicht aufloesen."

STAMP="$(date +%Y%m%d-%H%M%S)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
OUT_DIR="${WORK}/nuc-${STAMP}"
mkdir -p "$OUT_DIR"

mkdir -p "$BACKUP_DIR"
ARCHIVE="${BACKUP_DIR}/nuc-${STAMP}.tar.gz"

# n8n im laufenden Betrieb zu sichern kann eine halb geschriebene SQLite-Datei
# erwischen. Deshalb kurz anhalten und danach wieder starten.
N8N_WAS_RUNNING=0
if docker inspect -f '{{.State.Running}}' n8n 2>/dev/null | grep -q true; then
  N8N_WAS_RUNNING=1
  log "n8n wird fuer die Dauer der Sicherung angehalten ..."
  docker compose stop n8n >/dev/null 2>&1 || warn "n8n liess sich nicht anhalten."
fi
restart_n8n() {
  if [ "$N8N_WAS_RUNNING" = "1" ]; then
    log "n8n wird wieder gestartet ..."
    docker compose up -d n8n >/dev/null 2>&1 || warn "n8n liess sich nicht starten - bitte pruefen."
  fi
}
trap 'restart_n8n; rm -rf "$WORK"' EXIT

log "n8n-Volumen wird gesichert (${N8N_VOL}) ..."
docker run --rm -v "${N8N_VOL}:/data:ro" -v "${OUT_DIR}:/out" alpine \
  tar czf /out/n8n_data.tar.gz -C /data .

if [ -n "$PORTAINER_VOL" ] && docker volume inspect "$PORTAINER_VOL" >/dev/null 2>&1; then
  log "Portainer-Volumen wird gesichert (${PORTAINER_VOL}) ..."
  docker run --rm -v "${PORTAINER_VOL}:/data:ro" -v "${OUT_DIR}:/out" alpine \
    tar czf /out/portainer_data.tar.gz -C /data .
else
  warn "Portainer-Volumen nicht gefunden - wird uebersprungen."
fi

if [ -f .env ]; then
  log ".env wird gesichert ..."
  cp .env "${OUT_DIR}/env"
else
  warn "Keine .env gefunden - ohne sie fehlen Schluessel und Tokens."
fi

if [ -d cloudflared ]; then
  log "cloudflared/ wird gesichert ..."
  tar czf "${OUT_DIR}/cloudflared.tar.gz" cloudflared
fi

# Beilage fuer den Ernstfall: woher die Sicherung stammt und was lief.
{
  echo "Erstellt:        $(date -Iseconds)"
  echo "Host:            $(hostname)"
  echo "Stack-Pfad:      ${STACK_DIR}"
  echo "n8n-Volume:      ${N8N_VOL}"
  echo "Portainer-Volume:${PORTAINER_VOL:-fehlt}"
  echo "n8n-Version:     $(docker image inspect -f '{{index .RepoDigests 0}}' n8nio/n8n:latest 2>/dev/null || echo unbekannt)"
  echo
  echo "Container zum Zeitpunkt der Sicherung:"
  docker compose ps 2>/dev/null || true
} >"${OUT_DIR}/MANIFEST.txt"

restart_n8n
trap 'rm -rf "$WORK"' EXIT

log "Archiv wird gepackt ..."
tar czf "$ARCHIVE" -C "$WORK" "nuc-${STAMP}"
chmod 600 "$ARCHIVE"
( cd "$BACKUP_DIR" && sha256sum "$(basename "$ARCHIVE")" >"$(basename "$ARCHIVE").sha256" )

# Alte Sicherungen abraeumen, damit die Platte nicht volllaeuft.
mapfile -t OLD < <(ls -1t "${BACKUP_DIR}"/nuc-*.tar.gz 2>/dev/null | tail -n +$((KEEP + 1)))
if [ "${#OLD[@]}" -gt 0 ]; then
  log "${#OLD[@]} alte Sicherung(en) werden entfernt (KEEP=${KEEP}) ..."
  for f in "${OLD[@]}"; do
    rm -f "$f" "${f}.sha256"
  done
fi

SIZE="$(du -h "$ARCHIVE" | cut -f1)"
cat <<EOF

============================================================
 Sicherung fertig.

   Datei:   ${ARCHIVE}
   Groesse: ${SIZE}
   Pruefsumme: ${ARCHIVE}.sha256

 Enthalten: n8n-Volumen, Portainer-Volumen, .env, cloudflared/
 Vorhanden: $(ls -1 "${BACKUP_DIR}"/nuc-*.tar.gz 2>/dev/null | wc -l) Sicherung(en), es werden ${KEEP} aufbewahrt.

 WARNUNG: Das Archiv enthaelt den N8N_ENCRYPTION_KEY und alle Tokens.
 Nicht committen, nicht ungeschuetzt kopieren.

 Zuruecksichern: bash restore.sh ${ARCHIVE}
============================================================
EOF
