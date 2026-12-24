#!/usr/bin/env bash
#
# Richtet einen Sicherungsauftrag als systemd-Timer ein.
#
#   JOB=desktop bash install-timer.sh          # taeglich 03:15
#   JOB=usb BACKUP_TIME=04:00 bash install-timer.sh
#
# Jeder Auftrag braucht eine passende Datei jobs/<name>.conf.
# Angelegt werden Vorlagen-Units nuc-backup@<name>.service und .timer,
# sodass beliebig viele Auftraege nebeneinander laufen koennen.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
USER_NAME="$(id -un)"
UNIT_DIR="/etc/systemd/system"
JOB="${JOB:-desktop}"
BACKUP_TIME="${BACKUP_TIME:-03:15}"

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mXX %s\033[0m\n' "$*" >&2; exit 1; }

[ -f "${SCRIPT_DIR}/jobs/${JOB}.conf" ] \
  || die "jobs/${JOB}.conf fehlt. Vorlage kopieren: cp jobs/${JOB}.conf.example jobs/${JOB}.conf"

chmod +x "${SCRIPT_DIR}/backup.sh" "${SCRIPT_DIR}/restore.sh" \
         "${SCRIPT_DIR}/snapshot.sh" "${SCRIPT_DIR}/install-timer.sh"

# Vorlagen-Unit: %i ist der Auftragsname hinter dem @.
sudo tee "${UNIT_DIR}/nuc-backup@.service" >/dev/null <<EOF
[Unit]
Description=Sicherung des NUC-Autoposter-Stacks (Auftrag %i)
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
User=${USER_NAME}
Group=${USER_NAME}
WorkingDirectory=${SCRIPT_DIR}
ExecStart=/bin/bash ${SCRIPT_DIR}/backup.sh --config ${SCRIPT_DIR}/jobs/%i.conf
Nice=15
IOSchedulingClass=idle

[Install]
WantedBy=multi-user.target
EOF

# Persistent=true holt den Lauf nach, wenn der NUC zur geplanten Zeit aus war.
sudo tee "${UNIT_DIR}/nuc-backup@${JOB}.timer" >/dev/null <<EOF
[Unit]
Description=Sicherung des NUC-Autoposter-Stacks, Auftrag ${JOB}

[Timer]
OnCalendar=*-*-* ${BACKUP_TIME}:00
RandomizedDelaySec=15min
Persistent=true
Unit=nuc-backup@${JOB}.service

[Install]
WantedBy=timers.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now "nuc-backup@${JOB}.timer"

log "Auftrag '${JOB}' eingerichtet (${BACKUP_TIME} Uhr):"
systemctl list-timers 'nuc-backup@*' --no-pager || true
echo
echo "Sofort einmal sichern:   sudo systemctl start nuc-backup@${JOB}.service"
echo "Protokoll ansehen:       journalctl -u nuc-backup@${JOB}.service -n 50"
echo "Abschalten:              sudo systemctl disable --now nuc-backup@${JOB}.timer"
