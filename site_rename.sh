#!/usr/bin/env bash
# Переименование сайта Joomla в RISH.
# Меняет каталог сайта, vhost Apache, SSL-сертификат и пути в configuration.php.
# База данных и ссылки в контенте не изменяются.
set -euo pipefail
umask 077

RISH_HOME="${RISH_HOME:-/root/rish}"
CONF_DIR="/etc/httpd/conf.d"
CERT_DIR="/etc/pki/tls/certs"
KEY_DIR="/etc/pki/tls/private"

GREEN=$'\033[0;32m'
RED=$'\033[0;31m'
YELLOW=$'\033[0;33m'
WHITE=$'\033[0m'

fail() {
  printf -- "${RED}Ошибка:${WHITE} %s\n" "$*" >&2
  exit 1
}

info() {
  printf -- '%s\n' "$*"
}

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  fail "скрипт нужно запускать от root."
fi

if ! command -v python3 >/dev/null 2>&1; then
  fail "не найден python3."
fi
if ! command -v openssl >/dev/null 2>&1; then
  fail "не найден openssl."
fi
if ! command -v httpd >/dev/null 2>&1; then
  fail "не найден httpd."
fi

WWW_DIR="${1:-}"
OLD_NAME="${2:-}"
NEW_NAME="${3:-}"
ASSUME_YES=0
if [[ "${4:-}" == "--yes" || "$NEW_NAME" == "--yes" ]]; then
  if [[ "$NEW_NAME" == "--yes" ]]; then
    NEW_NAME=""
  fi
  ASSUME_YES=1
fi

if [[ -z "$WWW_DIR" || -z "$OLD_NAME" ]]; then
  fail "использование: $0 <каталог www> <старое имя> [новое имя] [--yes]"
fi

WWW_DIR="${WWW_DIR%/}"
[[ "$WWW_DIR" == /* && -d "$WWW_DIR" ]] || fail "каталог ${WWW_DIR} не найден."

is_site_name() {
  [[ "$1" =~ ^([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\.)+[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$ ]]
}

is_site_name "$OLD_NAME" || fail "некорректное имя сайта: ${OLD_NAME}."

OLD_DIR="${WWW_DIR}/${OLD_NAME}"
[[ -d "$OLD_DIR" && ! -L "$OLD_DIR" ]] || fail "папка сайта ${OLD_DIR} не найдена."

JOOMLA_OK=0
[[ -f "${OLD_DIR}/configuration.php" ]] && JOOMLA_OK=1

OLD_CONF="${CONF_DIR}/${OLD_NAME}.conf"
OLD_SSL_CONF="${CONF_DIR}/${OLD_NAME}-ssl.conf"
VHOST_OK=0
[[ -f "$OLD_CONF" ]] && VHOST_OK=1

mark_ok() { printf '  %b[✓]%b %s\n' "$GREEN" "$WHITE" "$*"; }
mark_bad() { printf '  %b[✗]%b %s\n' "$RED" "$WHITE" "$*"; }
mark_warn() { printf '  %b[—]%b %s\n' "$YELLOW" "$WHITE" "$*"; }

FATAL=0
SSL_OK=0
[[ -f "$OLD_SSL_CONF" ]] && SSL_OK=1

# Дополнительные алиасы vhost (кроме основного домена и www)
ALIASES=""
if (( VHOST_OK )); then
  ALIASES="$(awk 'tolower($1) == "serveralias" { $1 = ""; print }' "$OLD_CONF" 2>/dev/null |
    tr '\n' ' ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
fi
EXTRA_ALIASES=""
for al in $ALIASES; do
  alias_lc="${al,,}"
  if [[ "$alias_lc" != "$OLD_NAME" && "$alias_lc" != "www.${OLD_NAME}" ]]; then
    EXTRA_ALIASES+="${al} "
  fi
done
EXTRA_ALIASES="${EXTRA_ALIASES% }"

# Самоподписанный ли сейчас сертификат (эвристика по стандартному пути RISH)
SSL_SELF_SIGNED=1
if (( SSL_OK )) && [[ -f "${CERT_DIR}/${OLD_NAME}.crt" ]]; then
  cert_subject="$(LC_ALL=C openssl x509 -in "${CERT_DIR}/${OLD_NAME}.crt" -noout -subject 2>/dev/null || true)"
  cert_issuer="$(LC_ALL=C openssl x509 -in "${CERT_DIR}/${OLD_NAME}.crt" -noout -issuer 2>/dev/null || true)"
  cert_subject="${cert_subject#subject=}"
  cert_issuer="${cert_issuer#issuer=}"
  cert_subject="${cert_subject#Subject=}"
  cert_issuer="${cert_issuer#Issuer=}"
  if [[ -n "$cert_subject" && -n "$cert_issuer" && "$cert_subject" != "$cert_issuer" ]]; then
    SSL_SELF_SIGNED=0
  fi
fi

# Вводный экран: что будет сделано и что уже должно быть
clear 2>/dev/null || true
info "Переименование сайта Joomla"
info "  Текущий сайт: ${OLD_NAME}"
info "  Папка: ${OLD_DIR}"
info
info "Что будет сделано:"
info "  • папка сайта будет переименована под новое имя/домен"
if (( SSL_OK )); then
  info "  • обновлены Apache vhost: ${OLD_NAME}.conf и ${OLD_NAME}-ssl.conf"
  info "  • создан новый самоподписанный SSL-сертификат на новое имя и прописан в SSL-vhost"
else
  info "  • обновлён Apache vhost: ${OLD_NAME}.conf"
  info "  • SSL-vhost не найден — HTTPS настраиваться не будет"
fi
info "  • обновлены пути log_path и tmp_path в configuration.php"
info "  • очищен кэш Joomla"
info "  • проверка httpd -t и перезагрузка Apache"
info
info "Что должно уже быть:"
mark_ok "Запуск от root"
mark_ok "Команды python3, openssl, httpd доступны"
if [[ -d "$RISH_HOME" ]]; then
  mark_ok "RISH установлен (${RISH_HOME})"
else
  mark_bad "Каталог RISH не найден: ${RISH_HOME}"
  FATAL=1
fi
if (( JOOMLA_OK )); then
  mark_ok "Joomla: configuration.php найден"
else
  mark_bad "Joomla: configuration.php не найден в ${OLD_DIR}"
  FATAL=1
fi
if (( VHOST_OK )); then
  mark_ok "Apache vhost: ${OLD_CONF}"
else
  mark_bad "Apache vhost не найден: ${OLD_CONF}"
  FATAL=1
fi
if (( SSL_OK )); then
  mark_ok "SSL-vhost: ${OLD_SSL_CONF}"
  if (( SSL_SELF_SIGNED )); then
    info "        текущий сертификат самоподписанный — будет создан новый на новое имя"
  else
    info "        ${YELLOW}текущий сертификат не самоподписанный.${WHITE} Будет создан новый самоподписанный;"
    info "        настройки Certbot/Selectel для ${OLD_NAME} автоматически не переносятся."
  fi
else
  mark_warn "SSL-vhost не найден: ${OLD_SSL_CONF}"
  info "        HTTPS настроен не будет. Если нужен HTTPS — сначала:"
  info "        F2 → Управление сайтом → SSL-сертификаты →"
  info "        «Создать самоподписанный сертификат для всех алиасов»,"
  info "        затем повторить переименование."
fi
if [[ -n "$EXTRA_ALIASES" ]]; then
  mark_warn "В vhost есть дополнительные алиасы: ${EXTRA_ALIASES}"
  if (( SSL_OK )); then
    info "        Новый сертификат будет только на новое имя и www.новое_имя;"
    info "        остальные алиасы в сертификат не войдут."
  fi
fi
info
info "Не изменяется:"
info "  • база данных"
info "  • ссылки в контенте и настройках"
info "  • hosts/локальный DNS на вашем ПК (обновите вручную после переименования)"
info

if (( FATAL )); then
  fail "не выполнены обязательные условия (отмечены ✗). Изменения не вносились."
fi

while true; do
  if [[ -z "$NEW_NAME" ]]; then
    read -r -e -p "Новое имя/домен сайта: " NEW_NAME || fail "отменено."
    NEW_NAME="${NEW_NAME//[[:space:]]/}"
  fi
  if [[ -z "$NEW_NAME" ]]; then
    continue
  fi
  if ! is_site_name "$NEW_NAME"; then
    info "${RED}Некорректное имя.${WHITE} Используйте домен вида example.test."
    if [[ $ASSUME_YES -eq 1 || -n "${3:-}" ]]; then
      fail "некорректное новое имя: ${NEW_NAME}."
    fi
    NEW_NAME=""
    continue
  fi
  if [[ "$NEW_NAME" == "$OLD_NAME" ]]; then
    info "${YELLOW}Имя совпадает с текущим.${WHITE}"
    if [[ -n "${3:-}" ]]; then
      fail "новое имя совпадает со старым."
    fi
    NEW_NAME=""
    continue
  fi
  break
done

NEW_DIR="${WWW_DIR}/${NEW_NAME}"
NEW_CONF="${CONF_DIR}/${NEW_NAME}.conf"
NEW_SSL_CONF="${CONF_DIR}/${NEW_NAME}-ssl.conf"
NEW_CERT="${CERT_DIR}/${NEW_NAME}.crt"
NEW_KEY="${KEY_DIR}/${NEW_NAME}.key"

FATAL=0
SSL_OK=0
[[ -f "$OLD_SSL_CONF" ]] && SSL_OK=1

DIR_FREE=1
[[ ! -e "$NEW_DIR" && ! -L "$NEW_DIR" ]] || DIR_FREE=0
CONF_FREE=1
[[ ! -e "$NEW_CONF" ]] || CONF_FREE=0
if (( SSL_OK )) && [[ -e "$NEW_SSL_CONF" ]]; then
  CONF_FREE=0
fi

# Дополнительные алиасы vhost (кроме основного домена и www)
ALIASES=""
if (( VHOST_OK )); then
  ALIASES="$(awk 'tolower($1) == "serveralias" { $1 = ""; print }' "$OLD_CONF" 2>/dev/null |
    tr '\n' ' ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
fi
EXTRA_ALIASES=""
for al in $ALIASES; do
  alias_lc="${al,,}"
  if [[ "$alias_lc" != "$OLD_NAME" && "$alias_lc" != "www.${OLD_NAME}" ]]; then
    EXTRA_ALIASES+="${al} "
  fi
done
EXTRA_ALIASES="${EXTRA_ALIASES% }"

# Самоподписанный ли сейчас сертификат (эвристика по стандартному пути RISH)
SSL_SELF_SIGNED=1
if (( SSL_OK )) && [[ -f "${CERT_DIR}/${OLD_NAME}.crt" ]]; then
  cert_subject="$(LC_ALL=C openssl x509 -in "${CERT_DIR}/${OLD_NAME}.crt" -noout -subject 2>/dev/null || true)"
  cert_issuer="$(LC_ALL=C openssl x509 -in "${CERT_DIR}/${OLD_NAME}.crt" -noout -issuer 2>/dev/null || true)"
  cert_subject="${cert_subject#subject=}"
  cert_issuer="${cert_issuer#issuer=}"
  cert_subject="${cert_subject#Subject=}"
  cert_issuer="${cert_issuer#Issuer=}"
  if [[ -n "$cert_subject" && -n "$cert_issuer" && "$cert_subject" != "$cert_issuer" ]]; then
    SSL_SELF_SIGNED=0
  fi
fi

clear 2>/dev/null || true
info "Переименование сайта Joomla"
info "  ${OLD_NAME} → ${NEW_NAME}"
info "  Папка: ${OLD_DIR} → ${NEW_DIR}"
info
info "Проверка нового имени:"
if (( DIR_FREE )); then
  mark_ok "Папка ${NEW_DIR} ещё не существует"
else
  mark_bad "Папка ${NEW_DIR} уже существует"
  FATAL=1
fi
if (( CONF_FREE )); then
  mark_ok "Apache-конфиги для ${NEW_NAME} ещё не существуют"
else
  mark_bad "Apache-конфиги для ${NEW_NAME} уже существуют"
  FATAL=1
fi
if [[ -n "$EXTRA_ALIASES" ]]; then
  mark_warn "В vhost есть дополнительные алиасы: ${EXTRA_ALIASES}"
  if (( SSL_OK )); then
    info "        Новый сертификат будет только на ${NEW_NAME} и www.${NEW_NAME};"
    info "        остальные алиасы в сертификат не войдут."
  fi
fi
info

if (( FATAL )); then
  fail "не выполнены обязательные условия (отмечены ✗). Изменения не вносились."
fi

if [[ $ASSUME_YES -ne 1 ]]; then
  read -r -p "Переименовать ${OLD_NAME} → ${NEW_NAME}? [y/N] " answer || fail "отменено."
  if [[ ! "$answer" =~ ^[YyДд]$ ]]; then
    info "Отменено."
    exit 1
  fi
fi

# Повторная проверка непосредственно перед изменениями
[[ -d "$OLD_DIR" && ! -L "$OLD_DIR" && -f "${OLD_DIR}/configuration.php" ]] ||
  fail "сайт ${OLD_NAME} изменился перед запуском. Изменения не вносились."
[[ -f "$OLD_CONF" ]] || fail "конфиг ${OLD_CONF} изменился перед запуском."
[[ ! -e "$NEW_DIR" && ! -L "$NEW_DIR" ]] || fail "папка ${NEW_DIR} уже существует."
[[ ! -e "$NEW_CONF" ]] || fail "конфиг ${NEW_CONF} уже существует."
if [[ -f "$OLD_SSL_CONF" && -e "$NEW_SSL_CONF" ]]; then
  fail "конфиг ${NEW_SSL_CONF} уже существует."
fi
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/rish-site-rename.XXXXXX")"
MOVED=0
CONF_DONE=0
SSL_CONF_DONE=0
CERT_DONE=0
TARGET_CERT_BACKED=0
CONFIG_BACKED=0
BACKUP_OLD_CONF=""
BACKUP_OLD_SSL_CONF=""
BACKUP_CONFIG=""
ROLLED_BACK=0

rollback() {
  (( ROLLED_BACK == 0 )) || return 0
  ROLLED_BACK=1
  info "${YELLOW}Откат изменений...${WHITE}"
  rm -f -- "$NEW_CONF" "$NEW_SSL_CONF"
  if (( CERT_DONE )); then
    if (( TARGET_CERT_BACKED )); then
      if [[ -f "$WORK_DIR/target.crt" ]]; then
        cp -p -- "$WORK_DIR/target.crt" "$NEW_CERT"
      else
        rm -f -- "$NEW_CERT"
      fi
      if [[ -f "$WORK_DIR/target.key" ]]; then
        cp -p -- "$WORK_DIR/target.key" "$NEW_KEY"
      else
        rm -f -- "$NEW_KEY"
      fi
    else
      rm -f -- "$NEW_CERT" "$NEW_KEY"
    fi
  fi
  if [[ -f "$OLD_CONF" ]] && (( CONF_DONE )); then
    [[ -n "$BACKUP_OLD_CONF" && -f "$BACKUP_OLD_CONF" ]] && cp -p -- "$BACKUP_OLD_CONF" "$OLD_CONF"
  fi
  if [[ -f "$OLD_SSL_CONF" ]] && (( SSL_CONF_DONE )); then
    [[ -n "$BACKUP_OLD_SSL_CONF" && -f "$BACKUP_OLD_SSL_CONF" ]] && cp -p -- "$BACKUP_OLD_SSL_CONF" "$OLD_SSL_CONF"
  fi
  if (( CONFIG_BACKED )); then
    if [[ -n "$BACKUP_CONFIG" && -f "$BACKUP_CONFIG" ]]; then
      if [[ -d "$NEW_DIR" ]]; then
        cp -p -- "$BACKUP_CONFIG" "${NEW_DIR}/configuration.php" 2>/dev/null || true
      elif [[ -d "$OLD_DIR" ]]; then
        cp -p -- "$BACKUP_CONFIG" "${OLD_DIR}/configuration.php" 2>/dev/null || true
      fi
    fi
  fi
  if (( MOVED )) && [[ -d "$NEW_DIR" && ! -e "$OLD_DIR" ]]; then
    mv -- "$NEW_DIR" "$OLD_DIR" || true
  fi
  rm -rf -- "$WORK_DIR"
  if httpd -t >/dev/null 2>&1; then
    systemctl reload httpd >/dev/null 2>&1 || true
  fi
}

trap 'rollback' ERR
trap 'rm -rf -- "$WORK_DIR"' EXIT

# Резервные копии
cp -p -- "$OLD_CONF" "$WORK_DIR/old.conf"
BACKUP_OLD_CONF="$WORK_DIR/old.conf"
if [[ -f "$OLD_SSL_CONF" ]]; then
  cp -p -- "$OLD_SSL_CONF" "$WORK_DIR/old-ssl.conf"
  BACKUP_OLD_SSL_CONF="$WORK_DIR/old-ssl.conf"
fi
cp -p -- "${OLD_DIR}/configuration.php" "$WORK_DIR/configuration.php"
BACKUP_CONFIG="$WORK_DIR/configuration.php"

# 1. Переименовать каталог сайта
mv -- "$OLD_DIR" "$NEW_DIR"
MOVED=1

# 2. configuration.php: обновить пути к log_path/tmp_path
CONFIG_BACKED=1
python3 - "$NEW_DIR/configuration.php" "$OLD_DIR" "$NEW_DIR" <<'PY'
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, 'r', encoding='utf-8', errors='surrogateescape') as f:
    data = f.read()
updated = data.replace(old, new)
if updated != data:
    with open(path, 'w', encoding='utf-8', errors='surrogateescape') as f:
        f.write(updated)
PY

# 3. Сгенерировать новый сертификат (если у сайта есть SSL-vhost)
if [[ -f "$OLD_SSL_CONF" ]]; then
  if [[ -e "$NEW_CERT" ]]; then
    cp -p -- "$NEW_CERT" "$WORK_DIR/target.crt"
    TARGET_CERT_BACKED=1
  fi
  if [[ -e "$NEW_KEY" ]]; then
    cp -p -- "$NEW_KEY" "$WORK_DIR/target.key"
    TARGET_CERT_BACKED=1
  fi
  if ! openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
    -subj "/CN=${NEW_NAME}" \
    -addext "subjectAltName=DNS:${NEW_NAME},DNS:www.${NEW_NAME}" \
    -addext "basicConstraints=critical,CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature,keyEncipherment" \
    -addext "extendedKeyUsage=serverAuth" \
    -keyout "$NEW_KEY" -out "$NEW_CERT" >/dev/null 2>&1; then
    rollback
    trap - ERR
    fail "не удалось создать сертификат для ${NEW_NAME}."
  fi
  chmod 600 -- "$NEW_KEY"
  chmod 644 -- "$NEW_CERT"
  CERT_DONE=1
fi

# 4. Подготовить новые vhost-конфиги
python3 - "$OLD_CONF" "$NEW_CONF" "$OLD_NAME" "$NEW_NAME" "$OLD_DIR" "$NEW_DIR" "http" <<'PY'
import sys
src, dst, old, new, old_dir, new_dir, mode = sys.argv[1:8]
with open(src, 'r', encoding='utf-8', errors='surrogateescape') as f:
    data = f.read()
data = data.replace(old_dir, new_dir).replace(old, new)
with open(dst, 'w', encoding='utf-8', errors='surrogateescape') as f:
    f.write(data)
PY
chmod --reference="$OLD_CONF" "$NEW_CONF" 2>/dev/null || chmod 644 "$NEW_CONF"
chown root:root "$NEW_CONF" 2>/dev/null || true
CONF_DONE=1

if [[ -f "$OLD_SSL_CONF" ]]; then
  python3 - "$OLD_SSL_CONF" "$NEW_SSL_CONF" "$OLD_NAME" "$NEW_NAME" "$OLD_DIR" "$NEW_DIR" "$NEW_CERT" "$NEW_KEY" <<'PY'
import re, sys
src, dst, old, new, old_dir, new_dir, cert, key = sys.argv[1:9]
with open(src, 'r', encoding='utf-8', errors='surrogateescape') as f:
    data = f.read()
data = data.replace(old_dir, new_dir).replace(old, new)
data = re.sub(r'(?m)^(\s*SSLCertificateFile\s+).*$', lambda m: m.group(1) + cert, data)
data = re.sub(r'(?m)^(\s*SSLCertificateKeyFile\s+).*$', lambda m: m.group(1) + key, data)
data = re.sub(r'(?m)^\s*SSLCertificateChainFile\s+.*$\n?', '', data)
with open(dst, 'w', encoding='utf-8', errors='surrogateescape') as f:
    f.write(data)
PY
  chmod --reference="$OLD_SSL_CONF" "$NEW_SSL_CONF" 2>/dev/null || chmod 644 "$NEW_SSL_CONF"
  chown root:root "$NEW_SSL_CONF" 2>/dev/null || true
  SSL_CONF_DONE=1
fi

# 5. Удалить старые vhost-конфиги (их содержимое уже перенесено в новые)
rm -f -- "$OLD_CONF"
if [[ -f "$OLD_SSL_CONF" ]]; then
  rm -f -- "$OLD_SSL_CONF"
fi

# 6. Очистить кэш Joomla
if [[ -d "${NEW_DIR}/cache" ]]; then
  find "${NEW_DIR}/cache" -mindepth 1 ! -name index.html -delete 2>/dev/null || true
fi

# 7. Проверить конфигурацию Apache и перезагрузить его
if ! httpd -t; then
  rollback
  trap - ERR
  fail "проверка конфигурации Apache не прошла. Изменения отменены."
fi
if ! systemctl reload httpd; then
  rollback
  trap - ERR
  fail "не удалось перезагрузить Apache. Изменения отменены."
fi

trap - ERR
rm -rf -- "$WORK_DIR"
trap - EXIT

info
info "${GREEN}Готово.${WHITE} Сайт переименован:"
info "  ${YELLOW}${OLD_NAME}${WHITE} → ${GREEN}${NEW_NAME}${WHITE}"
info "  Папка: ${NEW_DIR}"
info "  URL: https://${NEW_NAME}/"
info
info "База данных не переименовывалась, ссылки в контенте не изменялись."
info "Не забудьте обновить соответствие домена ${NEW_NAME} на своём ПК (hosts/локальный DNS)."
