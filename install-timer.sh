#!/usr/bin/env bash
#
# Richtet die naechtliche Sicherung als systemd-Timer ein.
#
#   bash install-timer.sh
#
# Standard: taeglich um 03:15 Uhr, mit bis zu 15 Minuten Streuung.
# Andere Zeit: BACKUP_TIME=02:00 bash install-timer.sh
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
USER_NAME="$(id -un)"
UNIT_DIR="/etc/systemd/system"
BACKUP_TIME="${BACKUP_TIME:-03:15}"

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

chmod +x "${SCRIPT_DIR}/backup.sh" "${SCRIPT_DIR}/restore.sh" "${SCRIPT_DIR}/install-timer.sh"

sudo tee "${UNIT_DIR}/nuc-backup.service" >/dev/null <<EOF
[Unit]
Description=Sicherung des NUC-Autoposter-Stacks
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
User=${USER_NAME}
Group=${USER_NAME}
WorkingDirectory=${SCRIPT_DIR}
ExecStart=/bin/bash ${SCRIPT_DIR}/backup.sh
Nice=15
IOSchedulingClass=idle

[Install]
WantedBy=multi-user.target
EOF

# Persistent=true holt die Sicherung nach, wenn der NUC zur geplanten Zeit aus war.
sudo tee "${UNIT_DIR}/nuc-backup.timer" >/dev/null <<EOF
[Unit]
Description=Naechtliche Sicherung des NUC-Autoposter-Stacks

[Timer]
OnCalendar=*-*-* ${BACKUP_TIME}:00
RandomizedDelaySec=15min
Persistent=true
Unit=nuc-backup.service

[Install]
WantedBy=timers.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now nuc-backup.timer

log "Timer eingerichtet:"
systemctl list-timers 'nuc-backup.timer' --no-pager || true
echo
echo "Sofort einmal sichern:   sudo systemctl start nuc-backup.service"
echo "Protokoll ansehen:       journalctl -u nuc-backup.service -n 50"
echo "Abschalten:              sudo systemctl disable --now nuc-backup.timer"
