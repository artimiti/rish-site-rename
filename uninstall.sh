#!/usr/bin/env bash
# Удаление мода «Переименовать сайт» для RISH.
set -euo pipefail
umask 077

RISH_HOME="/root/rish"
SCRIPTS_DIR="$RISH_HOME/scripts"
SITE_MANAGER="$SCRIPTS_DIR/site_manager.sh"
RENAME_SCRIPT="$SCRIPTS_DIR/site_rename.sh"
UNINSTALL_SCRIPT="$SCRIPTS_DIR/uninstall_site_rename.sh"
BACKUP_FILE="${SITE_MANAGER}.rish-site-rename.bak"

die() { printf 'Удаление прервано: %s\n' "$*" >&2; exit 1; }

[[ ${EUID:-$(id -u)} -eq 0 ]] || die "запустите удаление от root."
[[ -f "$SITE_MANAGER" ]] || die "не найден ${SITE_MANAGER}."
command -v python3 >/dev/null 2>&1 || die "не найден python3."

python3 - "$SITE_MANAGER" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    lines = f.readlines()

BEGIN = '# rish-site-rename begin'
END = '# rish-site-rename end'

out = []
inside = False
for line in lines:
    if BEGIN in line:
        inside = True
        continue
    if END in line:
        inside = False
        continue
    if not inside:
        out.append(line)

with open(path, 'w', encoding='utf-8') as f:
    f.writelines(out)
PY

bash -n "$SITE_MANAGER" || die "site_manager.sh не прошёл проверку синтаксиса после удаления блоков."

rm -f -- "$RENAME_SCRIPT"

printf 'Мод удалён, пункт «Переименовать сайт» убран из меню.\n'
if [[ -f "$BACKUP_FILE" ]]; then
  rm -f -- "$BACKUP_FILE"
  printf 'Резервная копия удалена: %s\n' "$BACKUP_FILE"
fi

# Скрипт удаления удаляет и сам себя — последним действием.
[[ -f "$UNINSTALL_SCRIPT" ]] && rm -f -- "$UNINSTALL_SCRIPT"
exit 0
