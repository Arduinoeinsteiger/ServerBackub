#!/usr/bin/env bash
#
# Wiederherstellung einer Sicherung des NUC-Autoposter-Stacks.
#
#   bash restore.sh backups/nuc-20261224-031500.tar.gz
#   STACK_DIR=/pfad/zum/stack bash restore.sh <archiv>
#
# Das Skript ueberschreibt die Volumen. Es fragt vorher nach.
#
# Reihenfolge ist hier entscheidend: n8n legt den Verschluesselungsschluessel
# auch im Volumen ab. Wird erst gestartet und dann zurueckgesichert, passt der
# Schluessel in der .env nicht mehr zum Volumen und n8n startet nicht mehr
# ("Mismatching encryption keys"). Deshalb: stoppen, einspielen, starten.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
[ -f "${SCRIPT_DIR}/backup.conf" ] && . "${SCRIPT_DIR}/backup.conf"

STACK_DIR="${STACK_DIR:-$HOME/Fetroc}"

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\n\033[1;33m!! %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mXX %s\033[0m\n' "$*" >&2; exit 1; }

ARCHIVE="${1:-}"
[ -n "$ARCHIVE" ] || die "Kein Archiv angegeben. Aufruf: bash restore.sh <archiv.tar.gz>"
[ -f "$ARCHIVE" ] || die "Archiv nicht gefunden: ${ARCHIVE}"
ARCHIVE="$(cd "$(dirname "$ARCHIVE")" && pwd)/$(basename "$ARCHIVE")"

command -v docker >/dev/null 2>&1 || die "docker nicht gefunden."
[ -f "${STACK_DIR}/docker-compose.yml" ] \
  || die "Keine docker-compose.yml in ${STACK_DIR}. STACK_DIR setzen oder backup.conf anlegen."

# Pruefsumme kontrollieren, falls vorhanden.
if [ -f "${ARCHIVE}.sha256" ]; then
  log "Pruefsumme wird kontrolliert ..."
  ( cd "$(dirname "$ARCHIVE")" && sha256sum -c "$(basename "$ARCHIVE").sha256" ) \
    || die "Pruefsumme stimmt nicht - Archiv beschaedigt."
else
  warn "Keine .sha256-Datei neben dem Archiv - Integritaet ungeprueft."
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
tar xzf "$ARCHIVE" -C "$WORK"
SRC="$(find "$WORK" -maxdepth 1 -mindepth 1 -type d | head -1)"
[ -n "$SRC" ] || die "Archivinhalt unerwartet - kein Verzeichnis gefunden."

echo
echo "Inhalt der Sicherung:"
if [ -f "${SRC}/MANIFEST.txt" ]; then
  sed 's/^/  /' "${SRC}/MANIFEST.txt" | head -12
else
  warn "Kein MANIFEST.txt im Archiv."
fi
echo

cd "$STACK_DIR"

resolve_volume() {
  docker compose config --format json 2>/dev/null \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get('volumes',{}).get('$1',{}).get('name',''))" 2>/dev/null
}
N8N_VOL="$(resolve_volume n8n_data)"
PORTAINER_VOL="$(resolve_volume portainer_data)"
[ -n "$N8N_VOL" ] || die "n8n_data-Volume liess sich nicht aufloesen."

cat <<EOF
Ziel:
  Stack-Verzeichnis: ${STACK_DIR}
  n8n-Volume:        ${N8N_VOL}        (wird GELEERT und neu befuellt)
  Portainer-Volume:  ${PORTAINER_VOL:-fehlt}
  .env:              wird als .env.vor-restore gesichert und ersetzt

EOF

if [ "${FORCE:-}" != "1" ]; then
  read -rp "Wiederherstellung wirklich starten? (tippe JA): " ANSWER
  [ "$ANSWER" = "JA" ] || die "Abgebrochen."
fi

log "Stack wird angehalten ..."
docker compose down >/dev/null 2>&1 || warn "Stack liess sich nicht sauber stoppen."

log "n8n-Volumen wird zurueckgesichert ..."
docker run --rm -v "${N8N_VOL}:/data" -v "${SRC}:/src:ro" alpine \
  sh -c 'rm -rf /data/* /data/.[!.]* 2>/dev/null; tar xzf /src/n8n_data.tar.gz -C /data'

if [ -f "${SRC}/portainer_data.tar.gz" ] && [ -n "$PORTAINER_VOL" ]; then
  log "Portainer-Volumen wird zurueckgesichert ..."
  docker run --rm -v "${PORTAINER_VOL}:/data" -v "${SRC}:/src:ro" alpine \
    sh -c 'rm -rf /data/* /data/.[!.]* 2>/dev/null; tar xzf /src/portainer_data.tar.gz -C /data'
fi

if [ -f "${SRC}/env" ]; then
  if [ -f .env ]; then
    cp .env ".env.vor-restore-$(date +%Y%m%d-%H%M%S)"
    log "Bisherige .env gesichert."
  fi
  cp "${SRC}/env" .env
  chmod 600 .env
  log ".env zurueckgesichert."
else
  warn "Keine .env im Archiv - der bestehende Schluessel muss zum Volumen passen."
fi

if [ -f "${SRC}/cloudflared.tar.gz" ]; then
  log "cloudflared/ wird zurueckgesichert ..."
  tar xzf "${SRC}/cloudflared.tar.gz" -C .
fi

log "Stack wird gestartet ..."
docker compose up -d

echo
log "Kontrolle (bis n8n gesund ist, koennen 60 Sekunden vergehen):"
sleep 10
docker compose ps
echo
echo "Falls n8n in einer Restart-Schleife haengt:"
echo "  docker logs --tail 30 n8n | grep -i encryption"
echo "Passt der Schluessel nicht zum Volumen, den Wert aus der gesicherten"
echo ".env nach N8N_ENCRYPTION_KEY uebernehmen und 'docker compose up -d' erneut."
