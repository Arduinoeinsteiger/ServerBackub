#!/usr/bin/env bash
#
# Systemschnappschuss des NUC - Btrfs oder LVM, je nachdem was eingerichtet ist.
#
#   bash snapshot.sh --detect          # nur nachsehen, nichts anlegen
#   bash snapshot.sh                   # Schnappschuss anlegen
#   bash snapshot.sh --export /mnt/usb # Schnappschuss anlegen und dorthin exportieren
#
# Der Unterschied zu backup.sh: dort gehen die Docker-Daten ins Archiv, hier
# geht es um den gesamten Systemzustand - Pakete, Konfiguration unter /etc,
# systemd-Units, alles. Ein Schnappschuss ist in Sekunden da und kostet
# zunaechst kaum Platz, weil nur Aenderungen geschrieben werden.
#
# Wichtig: Ein Schnappschuss auf derselben Platte ersetzt keine Sicherung.
# Er hilft gegen "kaputtkonfiguriert", nicht gegen einen Plattendefekt.
# Dafuer --export auf einen USB-Datentraeger oder Netzwerkspeicher.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
[ -f "${SCRIPT_DIR}/snapshot.conf" ] && . "${SCRIPT_DIR}/snapshot.conf"

# Welcher Einhaengepunkt gesichert wird.
TARGET_MOUNT="${TARGET_MOUNT:-/}"
# Wohin Btrfs-Schnappschuesse gelegt werden.
BTRFS_SNAP_DIR="${BTRFS_SNAP_DIR:-/.snapshots}"
# Groesse des LVM-Schnappschuss-Bereichs. Laeuft er voll, wird er ungueltig.
LVM_SNAP_SIZE="${LVM_SNAP_SIZE:-10G}"
# Wie viele Schnappschuesse aufbewahrt werden.
KEEP_SNAPSHOTS="${KEEP_SNAPSHOTS:-7}"

STAMP="$(date +%Y%m%d-%H%M%S)"
SNAP_NAME="nuc-${STAMP}"

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\n\033[1;33m!! %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mXX %s\033[0m\n' "$*" >&2; exit 1; }

MODE="create"
EXPORT_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --detect) MODE="detect" ;;
    --export) EXPORT_DIR="${2:-}"; shift ;;
    --help|-h)
      sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) die "Unbekannte Option: $1" ;;
  esac
  shift
done

command -v findmnt >/dev/null 2>&1 || die "findmnt fehlt (Paket util-linux)."

FSTYPE="$(findmnt -no FSTYPE "$TARGET_MOUNT")"
SOURCE="$(findmnt -no SOURCE "$TARGET_MOUNT")"
# Bei Btrfs haengt oft "[/subvolume]" am Geraet.
SOURCE_DEV="${SOURCE%%[*}"

# LVM erkennen: das Geraet muss ein Logical Volume sein, nicht nur ein
# Mapper-Eintrag - verschluesselte Partitionen sehen sonst gleich aus.
LVM_LV=""
LVM_VG=""
if command -v lvs >/dev/null 2>&1; then
  if LV_INFO="$(sudo lvs --noheadings -o lv_name,vg_name --select "lv_path=${SOURCE_DEV}" 2>/dev/null)"; then
    LVM_LV="$(echo "$LV_INFO" | awk '{print $1}')"
    LVM_VG="$(echo "$LV_INFO" | awk '{print $2}')"
  fi
fi

METHOD="keine"
if [ "$FSTYPE" = "btrfs" ]; then
  METHOD="btrfs"
elif [ -n "$LVM_LV" ] && [ -n "$LVM_VG" ]; then
  METHOD="lvm"
fi

cat <<EOF

Dateisystem-Befund fuer ${TARGET_MOUNT}
---------------------------------------
  Dateisystem:   ${FSTYPE}
  Geraet:        ${SOURCE}
  LVM:           ${LVM_VG:+${LVM_VG}/${LVM_LV}}${LVM_VG:-nicht im Einsatz}
  Verfahren:     ${METHOD}
EOF

if [ "$METHOD" = "lvm" ]; then
  FREE="$(sudo vgs --noheadings -o vg_free --units g "$LVM_VG" 2>/dev/null | tr -d ' ' || echo unbekannt)"
  echo "  Freier Platz in der Gruppe: ${FREE} (benoetigt: ${LVM_SNAP_SIZE})"
fi
echo

if [ "$METHOD" = "keine" ]; then
  cat <<'EOF'
Auf diesem System sind keine Schnappschuesse moeglich.

Btrfs und LVM koennen einen Zustand einfrieren, ohne alles zu kopieren -
ein gewoehnliches ext4 auf einer nackten Partition kann das nicht. Drei Wege:

  1. Beim naechsten Neuaufsetzen Btrfs waehlen oder LVM einrichten.
  2. Dateiebene statt Schnappschuss: bash backup.sh sichert die Docker-Daten,
     was den Autoposter vollstaendig wiederherstellbar macht.
  3. Fuer das ganze System ein Abbild im ausgeschalteten Zustand ziehen,
     z. B. mit Clonezilla von einem USB-Stick.
EOF
  exit 3
fi

if [ "$MODE" = "detect" ]; then
  echo "Nur Befund angefordert - es wurde nichts angelegt."
  exit 0
fi

# --- Schnappschuss anlegen ---------------------------------------------------
case "$METHOD" in
  btrfs)
    sudo mkdir -p "$BTRFS_SNAP_DIR"
    DEST="${BTRFS_SNAP_DIR}/${SNAP_NAME}"
    log "Btrfs-Schnappschuss wird angelegt: ${DEST}"
    # -r: schreibgeschuetzt. Nur so laesst er sich spaeter per btrfs send
    # exportieren, und niemand veraendert versehentlich den Sicherungsstand.
    sudo btrfs subvolume snapshot -r "$TARGET_MOUNT" "$DEST"
    ;;
  lvm)
    log "LVM-Schnappschuss wird angelegt: ${LVM_VG}/${SNAP_NAME} (${LVM_SNAP_SIZE})"
    sudo lvcreate -s -n "$SNAP_NAME" -L "$LVM_SNAP_SIZE" "${LVM_VG}/${LVM_LV}"
    DEST="/dev/${LVM_VG}/${SNAP_NAME}"
    ;;
esac

# --- Optional exportieren ----------------------------------------------------
if [ -n "$EXPORT_DIR" ]; then
  [ -d "$EXPORT_DIR" ] || die "Exportziel nicht gefunden: ${EXPORT_DIR}"
  mountpoint -q "$EXPORT_DIR" \
    || warn "${EXPORT_DIR} ist kein eigener Einhaengepunkt - liegt der Export wirklich extern?"

  OUT="${EXPORT_DIR}/${SNAP_NAME}.img.gz"
  log "Export nach ${OUT} - das dauert, hier wird wirklich alles kopiert ..."
  case "$METHOD" in
    btrfs)
      sudo btrfs send "$DEST" | gzip -1 | sudo tee "$OUT" >/dev/null
      ;;
    lvm)
      sudo dd if="$DEST" bs=4M status=progress | gzip -1 | sudo tee "$OUT" >/dev/null
      ;;
  esac
  ( cd "$EXPORT_DIR" && sha256sum "$(basename "$OUT")" | sudo tee "$(basename "$OUT").sha256" >/dev/null )
  sync
  log "Export fertig: $(du -h "$OUT" | cut -f1)"
fi

# --- Alte Schnappschuesse abraeumen ------------------------------------------
case "$METHOD" in
  btrfs)
    mapfile -t OLD < <(sudo btrfs subvolume list -o "$BTRFS_SNAP_DIR" 2>/dev/null \
      | awk '{print $NF}' | grep -E 'nuc-[0-9]{8}-[0-9]{6}$' | sort | head -n -"${KEEP_SNAPSHOTS}")
    for s in "${OLD[@]:-}"; do
      [ -n "$s" ] || continue
      log "Alter Schnappschuss wird entfernt: ${s}"
      sudo btrfs subvolume delete "/${s}" || warn "Konnte ${s} nicht entfernen."
    done
    ;;
  lvm)
    mapfile -t OLD < <(sudo lvs --noheadings -o lv_name "$LVM_VG" 2>/dev/null \
      | tr -d ' ' | grep -E '^nuc-[0-9]{8}-[0-9]{6}$' | sort | head -n -"${KEEP_SNAPSHOTS}")
    for s in "${OLD[@]:-}"; do
      [ -n "$s" ] || continue
      log "Alter Schnappschuss wird entfernt: ${LVM_VG}/${s}"
      sudo lvremove -f "${LVM_VG}/${s}" || warn "Konnte ${s} nicht entfernen."
    done
    ;;
esac

cat <<EOF

============================================================
 Schnappschuss fertig.

   Verfahren:  ${METHOD}
   Name:       ${SNAP_NAME}
   Ort:        ${DEST}
${EXPORT_DIR:+   Export:     ${EXPORT_DIR}/${SNAP_NAME}.img.gz}

 Ein Schnappschuss auf derselben Platte schuetzt nicht vor einem
 Plattendefekt. Fuer den Ernstfall zusaetzlich exportieren:
   bash snapshot.sh --export /mnt/usb
============================================================
EOF
