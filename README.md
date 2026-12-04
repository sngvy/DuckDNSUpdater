# DuckDNSUpdater

## Описание

Автоматическое обновление DNS-записей A и AAAA нескольких доменов DuckDNS через официальный API каждые 5 минут. Повторный запуск позволяет добавлять домены и менять их настройки.

Поддерживаемые системы: Linux; curl, flock, cron.

## Установка

```bash
sudo bash -c 's=$(curl -fsSL https://raw.githubusercontent.com/sngvy/DuckDNSUpdater/main/DuckDNSUpdater.sh) && [[ -n $s ]] && bash <(printf "%s\n" "$s")'
```

## Настройка

- **Домен:** имя без `.duckdns.org`.
- **Токен:** ключ доступа DuckDNS.
- **Режим:** `ipv4` — A, `ipv6` — AAAA, `dual` — обе записи.

## Удаление

```bash
sudo bash -c 's=$(curl -fsSL https://raw.githubusercontent.com/sngvy/DuckDNSUpdater/main/DuckDNSUpdater.sh) && [[ -n $s ]] && bash <(printf "%s\n" "$s") --uninstall'
```

Удаляются настройки всех доменов, добавленных установщиком.

## Файлы и службы

При запуске через указанную команду sudo используется домашний каталог root.

| Путь | Назначение |
|---|---|
| `/root/duckdns/duck.sh` | Обновление DNS-записей |
| `/root/duckdns/domains/` | Настройки доменов |
| `/root/duckdns/duck.log` | Журнал работы |

| Служба | Назначение |
|---|---|
| `crontab root` | Обновление каждые 5 минут |

## Диагностика

```bash
# Проверка расписания
sudo crontab -l

# Последние записи журнала
sudo bash -c 'tail -n 30 "$HOME/duckdns/duck.log"'
```

Ручное обслуживание:

```bash
# Ручное обновление DNS-записей
sudo bash -c 'bash "$HOME/duckdns/duck.sh" update'
```
