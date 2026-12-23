# RISH Site Rename

Версия 1.0.0

Мод для [RISH](https://github.com/Delo-Design/rish) 2.x: переименование сайта **Joomla** прямо из меню управления сайтом.

## Что делает

Добавляет пункт **«Переименовать сайт»** в меню **F2 → «Управление сайтом»** (последним перед «Назад»).

Скрипт запрашивает новое имя (домен) сайта и выполняет:

- переименовывает каталог сайта `/var/www/<пользователь>/www/<старое_имя>` → `<новое_имя>`;
- обновляет vhost Apache `/etc/httpd/conf.d/<имя>.conf` и `/etc/httpd/conf.d/<имя>-ssl.conf`: `ServerName`, `ServerAlias`, `DocumentRoot`, пути логов, имена файлов конфигов;
- выпускает новый самоподписанный SSL-сертификат на новое имя (`/etc/pki/tls/certs/<новое_имя>.crt`, `/etc/pki/tls/private/<новое_имя>.key`) и прописывает его в SSL-vhost;
  (старые файлы сертификата и ключа не удаляются)
- обновляет пути `log_path` и `tmp_path` в `configuration.php` Joomla;
- очищает кэш Joomla (`cache/`);
- проверяет конфигурацию (`httpd -t`) и перезагружает Apache;
- при ошибке откатывает изменения.

## Чего мод НЕ делает

- Не переименовывает базу данных.
- Не заменяет внутренние ссылки в контенте и настройках (если в статьях/шаблоне прописаны абсолютные ссылки на старый домен, они останутся).
- Не поддерживает nginx и другие веб-серверы, кроме Apache/httpd в схеме RISH.
- Не поддерживает WordPress, OpenCart и другие CMS — только Joomla (сайт должен содержать `configuration.php`).
- Не меняет `hosts`/локальный DNS на компьютере пользователя — после переименования нужно обновить запись домена вручную (скрипт выводит напоминание).

## Требования

- RISH 2.x (`/root/rish/scripts/site_manager.sh`).
- Apache httpd с конфигами сайтов в `/etc/httpd/conf.d/<имя>.conf` и (при наличии SSL) `<имя>-ssl.conf`.
- `python3` (используется самим RISH), `openssl`.
- Запуск от **root**.

## Установка

### A. Из архива без Git (рекомендуется)

Одна команда от root; подходит и для первой установки, и для обновления:

```
workdir=$(mktemp -d) &&
curl -fsSL https://github.com/artimiti/rish-site-rename/archive/refs/tags/v1.0.0.tar.gz -o "$workdir/rsr.tar.gz" &&
tar -xzf "$workdir/rsr.tar.gz" --strip-components=1 -C "$workdir" &&
bash "$workdir/install.sh"
```

Если `curl` на сервере недоступен, скачайте архив релиза в браузере, перенесите на сервер и выполните `bash install.sh` из распакованной папки.

### B. Через Git

```
git clone --depth 1 --branch v1.0.0 https://github.com/artimiti/rish-site-rename.git
cd rish-site-rename
bash install.sh
```

Установщик:

- копирует `site_rename.sh` и `uninstall.sh` в `/root/rish/scripts/`;
- один раз создаёт резервную копию `/root/rish/scripts/site_manager.sh.rish-site-rename.bak`;
- вставляет пункт «Переименовать сайт» в `site_manager_build_menu` перед пунктом «Назад» и обработчик `rename_site` в `site_manager_main`;
- проверяет `site_manager.sh` через `bash -n`, при ошибке восстанавливает файл из резервной копии.

Повторный запуск безопасен: блоки не дублируются.

> **Важно:** обновление RISH перезаписывает `/root/rish/scripts/site_manager.sh`, поэтому после обновления RISH запустите `install.sh` мода ещё раз.

## Использование

1. В Midnight Commander откройте сайт и встаньте на его папку в `/var/www/<пользователь>/www`.
2. Нажмите `F2` → **Управление сайтом**.
3. Выберите **Переименовать сайт** (последний пункт перед «Назад»).
4. Введите новое имя/домен (например, `example-new.test`) и подтвердите.

После успешного переименования скрипт выводит новый URL. Обновите запись домена на своём ПК (`hosts` или локальный DNS) на новый адрес.

При необходимости скрипт можно запустить из консоли:

```
bash /root/rish/scripts/site_rename.sh /var/www/art/www example.test example-new.test
```

Необязательный флаг `--yes` пропускает подтверждение.

## Удаление

От root:

```
bash /root/rish/scripts/uninstall.sh
```

Скрипт убирает блоки мода из `site_manager.sh`, удаляет `site_rename.sh` и сам себя. Резервная копия `site_manager.sh.rish-site-rename.bak` остаётся.

## Лицензия

MIT
