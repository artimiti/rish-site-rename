#!/usr/bin/env bash
# Установка мода «Переименовать сайт» для RISH.
# Повторный запуск безопасен: скрипты обновляются, блоки в site_manager.sh не дублируются.
set -euo pipefail
umask 077

SRC_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RISH_HOME="/root/rish"
SCRIPTS_DIR="$RISH_HOME/scripts"
SITE_MANAGER="$SCRIPTS_DIR/site_manager.sh"
RENAME_SCRIPT="$SCRIPTS_DIR/site_rename.sh"
UNINSTALL_SCRIPT="$SCRIPTS_DIR/uninstall_site_rename.sh"
BACKUP_FILE="${SITE_MANAGER}.rish-site-rename.bak"

die() { printf 'Установка прервана: %s\n' "$*" >&2; exit 1; }

[[ ${EUID:-$(id -u)} -eq 0 ]] || die "запустите установку от root."
[[ -d "$SCRIPTS_DIR" ]] || die "каталог ${SCRIPTS_DIR} не найден. Установлен ли RISH?"
[[ -f "$SRC_DIR/site_rename.sh" ]] || die "рядом с install.sh нет файла site_rename.sh."
[[ -f "$SITE_MANAGER" ]] || die "не найден ${SITE_MANAGER}. Установлен ли RISH?"
command -v python3 >/dev/null 2>&1 || die "не найден python3 (нужен для установки и работы мода)."
command -v openssl >/dev/null 2>&1 || printf 'Предупреждение: openssl не найден, переименование сайтов с SSL работать не будет.\n' >&2

# 1. Скрипты мода
install -m 700 -- "$SRC_DIR/site_rename.sh" "$RENAME_SCRIPT"
if [[ -f "$SRC_DIR/uninstall.sh" ]]; then
  install -m 700 -- "$SRC_DIR/uninstall.sh" "$UNINSTALL_SCRIPT"
fi
# Удалить устаревший общий uninstall.sh предыдущих версий мода (только свой).
if [[ -f "$SCRIPTS_DIR/uninstall.sh" ]] &&
  grep -q 'Удаление мода «Переименовать сайт» для RISH' "$SCRIPTS_DIR/uninstall.sh"; then
  rm -f -- "$SCRIPTS_DIR/uninstall.sh"
fi

# 2. Резервная копия site_manager.sh (один раз, не перезаписывается)
if [[ ! -f "$BACKUP_FILE" ]]; then
  cp -p -- "$SITE_MANAGER" "$BACKUP_FILE"
fi

# 3. Патч меню и обработчика в site_manager.sh
python3 - "$SITE_MANAGER" <<'PY'
import sys

path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()

BEGIN = '# rish-site-rename begin'
END = '# rish-site-rename end'

# Удалить ранее добавленные блоки (идемпотентность)
lines = text.splitlines(keepends=True)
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
text = ''.join(out)

menu_block = (
    "  # rish-site-rename begin\n"
    "  if ((SM_SITE_AVAILABLE || SM_DELETE_AVAILABLE)); then\n"
    '    SM_MENU_ITEMS+=("Переименовать сайт")\n'
    "    SM_MENU_ACTIONS+=(rename_site)\n"
    "  fi\n"
    "  # rish-site-rename end\n"
)

menu_anchor = '  SM_MENU_ITEMS+=("${MSG[common.back]}")\n'
menu_count = text.count(menu_anchor)
if menu_count != 1:
    raise SystemExit(f"ожидался один якорь меню, найдено: {menu_count}")
text = text.replace(menu_anchor, menu_block + menu_anchor, 1)

handler_block = (
    "      # rish-site-rename begin\n"
    "      rename_site)\n"
    "        ((SM_SITE_AVAILABLE || SM_DELETE_AVAILABLE)) || continue\n"
    '        if bash "${RISH_HOME}/scripts/site_rename.sh" "$SM_SITE_DIRECTORY" "$SM_SITE_NAME"; then\n'
    "          return 0\n"
    "        fi\n"
    "        ;;\n"
    "      # rish-site-rename end\n"
)

# Обработчик actions в site_manager_main: первый case после default_action="$action"
default_anchor = '    default_action="$action"\n'
default_pos = text.find(default_anchor)
if default_pos == -1:
    raise SystemExit("не найден якорь default_action в site_manager.sh")
case_anchor = '    case "$action" in\n'
case_pos = text.find(case_anchor, default_pos)
if case_pos == -1:
    raise SystemExit("не найден case \"$action\" в site_manager_main")
insert_pos = case_pos + len(case_anchor)
if BEGIN in text[insert_pos:insert_pos + 2000]:
    raise SystemExit("блок обработчика уже присутствует")
text = text[:insert_pos] + handler_block + text[insert_pos:]

with open(path, 'w', encoding='utf-8') as f:
    f.write(text)
PY

if ! bash -n "$SITE_MANAGER"; then
  printf 'Ошибка: site_manager.sh не прошёл проверку синтаксиса, восстанавливаю из %s.\n' "$BACKUP_FILE" >&2
  cp -p -- "$BACKUP_FILE" "$SITE_MANAGER"
  exit 1
fi
if ! bash -n "$RENAME_SCRIPT"; then
  die "site_rename.sh не прошёл проверку синтаксиса."
fi

printf 'Готово.\n'
printf 'Мод установлен: /root/rish/scripts/site_rename.sh\n'
printf 'Пункт «Переименовать сайт» добавлен в F2 → «Управление сайтом» (перед «Назад»).\n'
printf 'Поддерживаются только сайты Joomla (каталог с configuration.php).\n'
printf 'Удаление: bash /root/rish/scripts/uninstall_site_rename.sh\n'
printf 'Резервная копия site_manager.sh: %s\n' "$BACKUP_FILE"
