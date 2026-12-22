#!/bin/bash
# Главное меню: только при интерактивном запуске без аргументов.
if [[ $# == 0 && -t 0 ]]; then
    if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
        printf '\033[1;36m%s\n%s\033[0m\n%s\n\033[1;36m%s\033[0m\n\n' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' 'DuckDNSUpdater' 'Обновление DNS-записей DuckDNS' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━'
    else
        printf '%s\n' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' 'DuckDNSUpdater' 'Обновление DNS-записей DuckDNS' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' ''
    fi
    printf '%s\n' '  1. Установить / обновить' '  2. Удалить' '  0. Выход'
    read -r -p 'Выберите действие [0–2]: ' _ui_action || exit 1
    case "$_ui_action" in 1) ;; 2) set -- --uninstall ;; 0) exit 0 ;; *) printf '[ERROR] Неверный выбор.\n' >&2; exit 2 ;; esac
    unset _ui_action
fi
# DuckDNS: установка общего обновлятора для нескольких доменов.
set -euo pipefail
[[ $# == 0 || ( $# == 1 && $1 == --uninstall ) ]] || { echo 'Использование: DuckDNSUpdater.sh [--uninstall]' >&2; exit 2; }
umask 077
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cat > "$work/core.sh" <<'DUCKDNS_CORE'
#!/bin/bash
# Тихий запуск неинтерактивной операции. INSTALL_VERBOSE=1 — полный вывод.
# Рабочая команда остаётся на переднем плане; отдельный процесс только рисует спиннер.
run_with_progress() (
    trap - EXIT ERR
    progress_label=$1; shift
    progress_start=$SECONDS
    progress_log=''
    progress_pid=''
    progress_finish() {
        progress_rc=$?
        trap - EXIT INT TERM HUP
        if [[ -n $progress_pid ]]; then
            kill "$progress_pid" 2>/dev/null || :
            wait "$progress_pid" 2>/dev/null || :
            printf '\r\033[K'
        fi
        if ((progress_rc == 0)); then
            printf '[OK] %s (%s с)\n' "$progress_label" "$((SECONDS-progress_start))"
        else
            printf '[ERROR] %s (код %s)\n' "$progress_label" "$progress_rc" >&2
            [[ -z $progress_log ]] || cat -- "$progress_log" >&2 || :
        fi
        [[ -z $progress_log ]] || rm -f -- "$progress_log" || :
        exit "$progress_rc"
    }
    trap progress_finish EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    if [[ ${INSTALL_VERBOSE:-0} == 1 || ${SNOWY_INSTALL_VERBOSE:-0} == 1 ]] || ! progress_log=$(mktemp "${TMPDIR:-/tmp}/installer-progress.XXXXXXXX"); then
        printf '[INFO] %s...\n' "$progress_label"
        "$@" || exit "$?"
        exit 0
    fi
    if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
        progress_parent=$BASHPID
        (
            trap - EXIT ERR
            trap 'exit 0' INT TERM HUP
            frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
            i=0
            while kill -0 "$progress_parent" 2>/dev/null; do
                elapsed=$((SECONDS-progress_start))
                printf '\r\033[K\033[0;36m%s\033[0m %s [%02d:%02d]' "${frames[i]}" "$progress_label" "$((elapsed/60))" "$((elapsed%60))"
                i=$(((i+1)%${#frames[@]}))
                sleep 0.12
            done
        ) &
        progress_pid=$!
    else
        printf '[INFO] %s...\n' "$progress_label"
    fi
    "$@" > "$progress_log" 2>&1 || exit "$?"
    exit 0
)

# Managed by DuckDNS Updater v2
# Обновление A/AAAA через официальный API DuckDNS.
set -Eeuo pipefail
export LC_ALL=C PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 077
DIR="$HOME/duckdns"
S="$DIR/duck.sh"
DOMAINS="$DIR/domains"
LOG="$DIR/duck.log"
LOCK="$DIR/.lock"
MARK='# Managed by DuckDNS Updater v2'
B_CYAN='\033[1;36m'; B_GREEN='\033[1;32m'; B_YELLOW='\033[1;33m'; B_RED='\033[1;31m'; NC='\033[0m'
if [[ ! -t 1 || ${TERM:-dumb} == dumb || -n ${NO_COLOR+x} ]]; then
    B_CYAN=''; B_GREEN=''; B_YELLOW=''; B_RED=''; NC=''
fi
info(){ printf '%b\n' "${B_CYAN}[INFO]${NC} $*"; }
ok(){ printf '%b\n' "${B_GREEN}[OK]${NC} $*"; }
warn(){ printf '%b\n' "${B_YELLOW}[WARN]${NC} $*" >&2; }
die(){ printf '%b\n' "${B_RED}[ERROR]${NC} $*" >&2; exit 1; }
valid_domain(){ [[ $1 =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; }
valid_token(){ [[ $1 =~ ^[A-Za-z0-9_-]{16,128}$ ]]; }
valid_mode(){ [[ $1 == ipv4 || $1 == ipv6 || $1 == dual ]]; }
# Каталоги и файлы принадлежат текущему пользователю, ссылки не принимаются.
private_dir(){ local p=$1; [[ ! -L $p ]] || return 1; if [[ ! -e $p ]]; then mkdir -m 700 -- "$p" || return 1; fi; [[ -d $p && -O $p ]] || return 1; chmod 700 -- "$p"; }
safe_file(){ local p=$1; [[ ! -L $p ]] || return 1; [[ ! -e $p ]] || { [[ -f $p && -O $p ]] && [[ $(stat -c %h -- "$p") == 1 ]]; }; }
atomic(){ local from=$1 to=$2 mode=$3 tmp; safe_file "$to" || return 1; tmp=$(mktemp "${to}.tmp.XXXXXXXX") || return 1; if ! install -m "$mode" -- "$from" "$tmp" || ! mv -fT -- "$tmp" "$to"; then rm -f -- "$tmp"; return 1; fi; }
# Конфигурация является данными, а не исполняемым Bash-кодом.
read_config(){ local f=$1 line; TOKEN=''; MODE=''; safe_file "$f" && [[ -f $f ]] || return 1; chmod 600 -- "$f" || return 1
    while IFS= read -r line || [[ -n $line ]]; do
        case $line in TOKEN=*) [[ -z $TOKEN ]] || return 1; TOKEN=${line#TOKEN=};; MODE=*) [[ -z $MODE ]] || return 1; MODE=${line#MODE=};; ''|'#'*) ;; *) return 1;; esac
    done < "$f"
    valid_token "$TOKEN" && valid_mode "$MODE"
}
write_config(){ printf '# Учётные данные DuckDNS. Не исполнять как скрипт.\nTOKEN=%s\nMODE=%s\n' "$1" "$2" > "$3"; }
# Выбираем стабильный глобальный IPv6 на интерфейсе маршрута по умолчанию.
# При неоднозначном выборе не отправляем случайный адрес в DNS.
detect_ipv6(){ local route dev='' src='' i a prefix line; local -a words candidates=(); command -v ip >/dev/null || return 1
    route=$(ip -6 route get 2606:4700:4700::1111 2>/dev/null) || return 1
    read -ra words <<< "$route"
    for ((i=0;i+1<${#words[@]};i++)); do case ${words[i]} in dev) dev=${words[i+1]};; src) src=${words[i+1]};; esac; done
    [[ -n $dev && -n $src ]] || return 1
    local listing; listing=$(ip -6 -o addr show dev "$dev" scope global 2>/dev/null) || return 1
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        [[ " $line " != *' temporary '* && " $line " != *' tentative '* && " $line " != *' dadfailed '* && " $line " != *' deprecated '* && " $line " != *' preferred_lft 0sec '* ]] || continue
        read -ra words <<< "$line"
        for ((i=0;i+1<${#words[@]};i++)); do
            [[ ${words[i]} == inet6 ]] || continue; prefix=${words[i+1]}; a=${prefix%/*}; a=${a,,}
            # Адрес получен от ядра, исключаем ULA, link-local и документационные сети.
            [[ $a =~ ^[23][0-9a-f]{3}:[0-9a-f:]+$ && $a != 2001:db8:* && $a != 2001:db8 && $a != 3fff:* ]] || continue
            if [[ $a == "${src,,}" ]]; then printf '%s\n' "$a"; return 0; fi
            candidates+=("$a")
        done
    done <<< "$listing"
    ((${#candidates[@]}==1)) || return 1; printf '%s\n' "${candidates[0]}"
}
# Токен передаётся по stdin curl, не через argv, переменные окружения или журнал.
# Не читаем пользовательский curlrc, не используем прокси и не следуем редиректам.
api_update(){ local domain=$1 token=$2 address=$3 result parameter=ip; local -a family=()
    if [[ -z $address ]]; then family=(--ipv4); else parameter=ipv6; fi
    valid_domain "$domain" && valid_token "$token" || return 1
    [[ -z $address || $address =~ ^[0-9a-fA-F:]+$ ]] || return 1
    if ! result=$(printf 'url = "https://www.duckdns.org/update?domains=%s&token=%s&%s=%s"\n' "$domain" "$token" "$parameter" "$address" | curl -q --config - --silent --fail --proto '=https' --noproxy '*' "${family[@]}" --connect-timeout 8 --max-time 20 --max-filesize 1024 2>/dev/null); then
        API_ERROR='ошибка HTTPS/сети'; return 1
    fi
    case $result in OK|$'OK\r') API_ERROR=''; return 0;; KO|$'KO\r') API_ERROR='DuckDNS ответил KO';; *) API_ERROR='неожиданный ответ DuckDNS';; esac
    return 1
}
log_result(){ printf '%s [%s] %s.duckdns.org %s: %s\n' "$(date '+%F %T %z')" "$1" "$2" "$3" "$4" >> "$RESULTS"; }
update_domain(){ local d=$1 t=$2 m=$3 failed=0
    if [[ $m == ipv4 || $m == dual ]]; then
        if api_update "$d" "$t" ''; then log_result OK "$d" A 'OK'; else log_result ERROR "$d" A "$API_ERROR"; failed=1; fi
    fi
    if [[ $m == ipv6 || $m == dual ]]; then
        if [[ -z $IP6 ]]; then log_result ERROR "$d" AAAA 'нет однозначного стабильного глобального IPv6; запись не очищена'; failed=1
        elif api_update "$d" "$t" "$IP6"; then log_result OK "$d" AAAA 'OK'; else log_result ERROR "$d" AAAA "$API_ERROR"; failed=1; fi
    fi
    return "$failed"
}
# В журнале только результаты последнего прохода; файл не растёт бесконечно.
update_all(){ local f d failed=0 n=0; local -a files=(); shopt -s nullglob; files=("$DOMAINS"/*.conf); shopt -u nullglob
    RESULTS="$WORK/results"; : > "$RESULTS"; IP6=''; IP6=$(detect_ipv6) || IP6=''
    for f in "${files[@]}"; do d=${f##*/}; d=${d%.conf}; n=$((n+1))
        if ! valid_domain "$d" || ! read_config "$f"; then printf '%s [ERROR] Некорректный файл конфигурации домена\n' "$(date '+%F %T %z')" >> "$RESULTS"; failed=1; continue; fi
        update_domain "$d" "$TOKEN" "$MODE" || failed=1; unset TOKEN MODE
    done
    ((n>0)) || { printf '%s [ERROR] Нет настроенных доменов\n' "$(date '+%F %T %z')" >> "$RESULTS"; failed=1; }
    atomic "$RESULTS" "$LOG" 600 || die 'Не удалось сохранить журнал.'; cat "$RESULTS"; return "$failed"
}
cron_read(){ local out=$1; if crontab -l > "$out" 2> "$WORK/cron.err"; then return 0; fi; grep -qi 'no crontab' "$WORK/cron.err" || return 1; : > "$out"; }
cron_running(){ if command -v systemctl >/dev/null && { systemctl is-active --quiet cron.service || systemctl is-active --quiet crond.service; }; then return 0; fi; command -v pgrep >/dev/null && { pgrep -x cron >/dev/null || pgrep -x crond >/dev/null; }; }
# Не трогаем чужие команды, даже если они содержат похожее имя файла.
cron_edit(){ local line re='^[[:space:]]*\*/5[[:space:]]+\*[[:space:]]+\*[[:space:]]+\*[[:space:]]+\*[[:space:]]+' rest
    : > "$WORK/cron.new"
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line =~ ^[[:space:]]*# ]]; then :
        elif [[ $line =~ $re ]]; then
            rest=${line:${#BASH_REMATCH[0]}}
            if [[ $rest == '~/duckdns/duck.sh >/dev/null 2>&1' || $rest == "$S >/dev/null 2>&1" || $rest == "'$S' >/dev/null 2>&1" ]]; then continue; fi
        fi
        if [[ ! $line =~ ^[[:space:]]*# && ( $line == *'duckdns/duck.sh'* || $line == *'Managed by DuckDNS Updater'* ) ]]; then warn 'Найдено нестандартное задание DuckDNS; исправьте его вручную.'; return 1; fi
        printf '%s\n' "$line" >> "$WORK/cron.new"
    done < "$WORK/cron.old"
    if [[ ${1:-install} != uninstall ]]; then printf "*/5 * * * * '%s' >/dev/null 2>&1\n" "$S" >> "$WORK/cron.new"; fi
}
# Читаем известный старый формат как данные, не исполняя его.
legacy_read(){ local line d='' t='' n=0 seen_d=0 seen_t=0 signature='echo url="https://www.duckdns.org/update?domains=$DOMAIN&token=$TOKEN&ip=" | curl -o ~/duckdns/duck.log -K -'
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}
        case $line in
            '#!/bin/bash'|'') ;;
            DOMAIN=*)
                ((seen_d==0)) || return 1; seen_d=1
                d=${line#DOMAIN=}
                # Старые установки встречаются с FQDN и пропущенной открывающей кавычкой.
                case $d in
                    \"*\") d=${d#\"}; d=${d%\"} ;;
                    *\") d=${d%\"} ;;
                esac
                ;;
            TOKEN=\"*\") ((seen_t==0)) || return 1; seen_t=1; t=${line#TOKEN=\"}; t=${t%\"} ;;
            "$signature") n=$((n+1));;
            *) return 1;;
        esac
    done < "$S"
    d=${d,,}; d=${d%.duckdns.org}
    valid_domain "$d" && valid_token "$t" && ((seen_d==1 && seen_t==1 && n==1)) || return 1
    LEGACY_DOMAIN=$d; LEGACY_TOKEN=$t
}
BACKUP=''; TRANSACTION=0; CRON_CHANGED=0; CHANGED=()
backup_file(){ local f=$1 name=${1##*/}; safe_file "$f" || return 1; if [[ -f $f ]]; then cp -- "$f" "$BACKUP/$name" && chmod 600 "$BACKUP/$name" || return 1; fi; }
put(){ atomic "$1" "$2" "$3" || return 1; CHANGED+=("$2"); }
finish(){ local rc=$? f name mode; trap - EXIT; set +e
    if ((rc!=0 && TRANSACTION)); then
        if ((CRON_CHANGED)); then
            if cron_read "$WORK/cron.rollback"; then
                if cmp -s "$WORK/cron.rollback" "$WORK/cron.new"; then crontab "$BACKUP/crontab" || warn 'Не удалось восстановить crontab.'
                elif ! cmp -s "$WORK/cron.rollback" "$BACKUP/crontab"; then warn 'Crontab изменён параллельно; автоматический откат пропущен.'; fi
            else warn 'Не удалось прочитать crontab при откате.'; fi
        fi
        for f in "${CHANGED[@]}"; do name=${f##*/}; mode=600; [[ $f != "$S" ]] || mode=700
            if [[ -f $BACKUP/$name ]]; then atomic "$BACKUP/$name" "$f" "$mode" || warn "Не восстановлен $f"; else rm -f -- "$f" || warn "Не удалён $f"; fi
        done
        warn "Резервные копии: $BACKUP"
    fi
    rm -rf -- "$WORK"; exit "$rc"
}
install_main(){ local d input t m def=ipv4 old_token='' f old_file='' existing='' a
    if ! command -v crontab >/dev/null; then
        [[ $EUID == 0 ]] || die 'Нет crontab. Запустите установку с sudo или установите cron самостоятельно.'
        info 'Установка cron...'
        local unit
        if command -v apt-get >/dev/null; then
            DEBIAN_FRONTEND=noninteractive run_with_progress 'Обновление индексов APT' apt-get update -qq && DEBIAN_FRONTEND=noninteractive run_with_progress 'Установка cron' apt-get install -y --no-install-recommends cron || die 'Не удалось установить cron.'
            unit=cron.service
        elif command -v dnf >/dev/null; then
            run_with_progress 'Установка cron' dnf -y install cronie || die 'Не удалось установить cronie.'
            unit=crond.service
        else die 'Установите cron штатным способом.'; fi
        if command -v systemctl >/dev/null && [[ -d /run/systemd/system ]]; then
            run_with_progress 'Запуск cron' systemctl enable --now "$unit" || die 'Не удалось включить cron.'
            systemctl is-enabled --quiet "$unit" || die 'Автозапуск cron не подтверждён.'
        fi
    fi
    command -v crontab >/dev/null || die 'Не найдена команда crontab.'
    cron_running || die 'Служба cron/crond не запущена; сначала включите её.'
    # Экран установки.
    if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR+x} ]]; then
        printf '\033[1;36m%s\n%s\033[0m\n%s\n\033[1;36m%s\033[0m\n\n' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' 'DuckDNSUpdater' 'Обновление DNS-записей DuckDNS' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━'
    else
        printf '%s\n' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' 'DuckDNSUpdater' 'Обновление DNS-записей DuckDNS' '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' ''
    fi
    LEGACY_DOMAIN=''; LEGACY_TOKEN=''
    if [[ -e $S ]]; then
        # Закрываем доступ к прежнему скрипту, который мог содержать открытый токен.
        chmod 700 -- "$S" || die 'Не удалось защитить существующий updater.'
        if ! grep -Fxq "$MARK" "$S"; then legacy_read || die 'Нераспознанный старый duck.sh; не перезаписываю.'; info "Найдена старая настройка: $LEGACY_DOMAIN.duckdns.org"; fi
    fi
    local -a known=(); shopt -s nullglob; for f in "$DOMAINS"/*.conf; do a=${f##*/}; a=${a%.conf}; valid_domain "$a" && known+=("$a") || die 'Некорректное имя существующей конфигурации.'; done; shopt -u nullglob
    if ((${#known[@]})); then info "Настроенные домены: ${known[*]}"; fi
    if [[ -n $LEGACY_DOMAIN ]]; then existing=$LEGACY_DOMAIN; elif ((${#known[@]}==1)); then existing=${known[0]}; fi
    read -r -p "Домен DuckDNS (без .duckdns.org${existing:+; Enter = $existing}): " d || die 'Ввод прерван.'
    d=${d:-$existing}; d=${d,,}; d=${d%.duckdns.org}; valid_domain "$d" || die 'Некорректный домен DuckDNS.'
    f="$DOMAINS/$d.conf"; safe_file "$f" || die 'Небезопасный файл домена.'
    if [[ -f $f ]]; then read_config "$f" || die 'Некорректная конфигурация домена.'; old_token=$TOKEN; def=$MODE; unset TOKEN MODE
    elif [[ $d == "$LEGACY_DOMAIN" ]]; then old_token=$LEGACY_TOKEN; fi
    read -r -s -p "Токен DuckDNS${old_token:+ (Enter — сохранить)}: " input || die 'Ввод прерван.'; printf '\n'
    t=${input:-$old_token}; unset input old_token; valid_token "$t" || die 'Некорректный токен.'
    read -r -p "Режим [ipv4/ipv6/dual, Enter = $def]: " m || die 'Ввод прерван.'; m=${m:-$def}; valid_mode "$m" || die 'Некорректный режим.'
    if [[ $m != ipv4 ]] && ! command -v ip >/dev/null; then
        [[ $EUID == 0 ]] || die 'Для IPv6 требуется пакет iproute2.'
        if command -v apt-get >/dev/null; then
            DEBIAN_FRONTEND=noninteractive run_with_progress 'Обновление индексов APT' apt-get update -qq && DEBIAN_FRONTEND=noninteractive run_with_progress 'Установка iproute2' apt-get install -y --no-install-recommends iproute2 || die 'Не удалось установить iproute2.'
        elif command -v dnf >/dev/null; then run_with_progress 'Установка iproute' dnf -y install iproute || die 'Не удалось установить iproute.'
        else die 'Для IPv6 требуется команда ip.'; fi
        command -v ip >/dev/null || die 'Не найдена команда ip.'
    fi
    if [[ -n $LEGACY_DOMAIN && $LEGACY_DOMAIN != "$d" ]]; then old_file="$DOMAINS/$LEGACY_DOMAIN.conf"; safe_file "$old_file" || die 'Небезопасная конфигурация старого домена.'
        if [[ -e $old_file ]]; then read_config "$old_file" || die 'Некорректная конфигурация старого домена.'; [[ $TOKEN == "$LEGACY_TOKEN" && $MODE == ipv4 ]] || die 'Конфликт настроек старого домена; автоматическая миграция невозможна.'; unset TOKEN MODE; old_file=''; fi
    fi
    cron_read "$WORK/cron.old" && cron_edit || die 'Не удалось подготовить crontab.'
    private_dir "$DIR/backup" || die 'Небезопасный каталог резервных копий.'; BACKUP=$(mktemp -d "$DIR/backup/install.XXXXXXXX") || die 'Не удалось создать резервную копию.'
    backup_file "$S" && backup_file "$f" && backup_file "$LOG" && cp "$WORK/cron.old" "$BACKUP/crontab" || die 'Не удалось сохранить прежние настройки.'
    [[ -z $old_file ]] || backup_file "$old_file" || die 'Не удалось сохранить старый домен.'
    write_config "$t" "$m" "$WORK/new.conf"
    if [[ -n $old_file ]]; then write_config "$LEGACY_TOKEN" ipv4 "$WORK/legacy.conf"; fi
    unset LEGACY_TOKEN
    # Сначала проверяем доступность выбранного режима, затем реальный ответ API.
    IP6=''; if [[ $m != ipv4 ]]; then IP6=$(detect_ipv6) || die 'Нет однозначного стабильного глобального IPv6. Настройки не изменены.'; fi
    RESULTS="$WORK/results"; : > "$RESULTS"
    info "Проверка обновления $d.duckdns.org..."
    if ! run_with_progress "Проверка DNS $d.duckdns.org" update_domain "$d" "$t" "$m"; then cat "$RESULTS" >&2; die 'DuckDNS не подтвердил обновление; прежние локальные настройки сохранены. Уже успешно обновлённые DNS-записи не откатываются.'; fi
    unset t
    # Устанавливаем только проверенные настройки. Остальные домены не изменяются.
    TRANSACTION=1
    if [[ -n $old_file ]]; then put "$WORK/legacy.conf" "$old_file" 600 || die 'Ошибка миграции старого домена.'; fi
    put "$WORK/new.conf" "$f" 600 && put "$SELF" "$S" 700 && put "$RESULTS" "$LOG" 600 || die 'Ошибка записи файлов.'
    cron_read "$WORK/cron.check" && cmp -s "$WORK/cron.old" "$WORK/cron.check" || die 'Crontab изменился параллельно.'
    CRON_CHANGED=1; run_with_progress 'Установка расписания' crontab "$WORK/cron.new" || die 'Не удалось записать crontab.'
    cron_read "$WORK/cron.check" && cmp -s "$WORK/cron.new" "$WORK/cron.check" || die 'Проверка crontab не пройдена.'
    TRANSACTION=0; cat "$RESULTS"; ok 'DuckDNS настроен. Обновление каждые 5 минут.'
    rm -rf --one-file-system -- "$BACKUP" || die 'Не удалось удалить временную копию.'; info "Обновлятор: $S"; info "Журнал: $LOG"
}

uninstall_main(){
    local f d answer
    local -a files=()
    command -v crontab >/dev/null || die 'Нет crontab.'
    if [[ -e $S || -L $S ]]; then
        safe_file "$S" && { grep -Fxq "$MARK" "$S" || legacy_read; } || die 'Не подтверждена принадлежность duck.sh.'
        files+=("$S")
    fi
    shopt -s nullglob
    for f in "$DOMAINS"/*.conf; do
        d=${f##*/}; d=${d%.conf}
        valid_domain "$d" && safe_file "$f" && grep -Fxq '# Учётные данные DuckDNS. Не исполнять как скрипт.' "$f" || die "Не подтверждена принадлежность $f"
        files+=("$f")
    done
    shopt -u nullglob
    cron_read "$WORK/cron.old" && cron_edit uninstall || die 'Не удалось подготовить cron.'
    info 'Удаляются все локальные настройки доменов, обновлятор и его задание cron. Журнал, локальные токены и резервные копии удаляются. DNS-записи не изменяются.'
    read -r -p 'Подтвердите удаление всех настроенных доменов [y/N]: ' answer || die 'Ввод прерван.'
    [[ $answer == y || $answer == Y ]] || { info 'Удаление отменено.'; return 0; }
    private_dir "$DIR" && private_dir "$DIR/backup" || die 'Небезопасный каталог копий.'
    BACKUP=$(mktemp -d "$DIR/backup/uninstall.XXXXXXXX") || die 'Не удалось создать копию.'
    cp "$WORK/cron.old" "$BACKUP/crontab" || die 'Не удалось сохранить cron.'
    for f in "${files[@]}"; do backup_file "$f" || die "Не удалось сохранить $f"; done
    cron_read "$WORK/cron.check" && cmp -s "$WORK/cron.old" "$WORK/cron.check" || die 'Crontab изменился параллельно.'
    TRANSACTION=1; CRON_CHANGED=1
    crontab "$WORK/cron.new" && cron_read "$WORK/cron.check" && cmp -s "$WORK/cron.new" "$WORK/cron.check" || die 'Не удалось подтвердить cron.'
    for f in "${files[@]}"; do CHANGED+=("$f"); rm -- "$f" || die "Не удалось удалить $f"; done
    TRANSACTION=0
    shopt -s nullglob
    for f in "$LOG" "$LOG".[0-9]*; do
        [[ $f == "$LOG" || $f =~ \.([0-9]+)(\.gz)?$ ]] || continue
        safe_file "$f" && rm -f -- "$f" || die 'Не удалось удалить журнал.'
    done
    shopt -u nullglob
    [[ -d $DIR/backup && ! -L $DIR/backup && -O $DIR/backup ]] && ! mountpoint -q "$DIR/backup" && rm -rf --one-file-system -- "$DIR/backup" || die 'Не удалось удалить копии с токенами.'
    rmdir "$DOMAINS" 2>/dev/null || :
    # Новый updater использует стабильную блокировку каталога HOME, не удаляемого при деинсталляции.
    if [[ -f $LOCK ]]; then safe_file "$LOCK" && rm -- "$LOCK" || die 'Не удалось удалить старую блокировку.'; fi
    rmdir "$DIR" 2>/dev/null || warn 'Каталог содержит нераспознанные файлы; они сохранены.'
    ok 'DuckDNS и распознанные локальные данные удалены.'
}
main(){ local cmd=${1:-update} c
    # Путь cron заключён в одинарные кавычки; запрещаем специальные символы cron.
    [[ $HOME == /* && $HOME != *"'"* && $HOME != *%* && $HOME != *\\* && $HOME != *$'\n'* && $HOME != *$'\r'* ]] || die 'Неподдерживаемый путь HOME для cron.'
    for c in curl flock stat mktemp install mv grep; do command -v "$c" >/dev/null || die "Нет команды $c."; done
    [[ -d $HOME && ! -L $HOME && -O $HOME ]] || die 'Небезопасный HOME.'
    exec 9<"$HOME" || die 'Не удалось открыть блокировку HOME.'
    if [[ $cmd == install || $cmd == --uninstall ]]; then flock -w 120 9 || die 'Другой экземпляр занят.'; else flock -n 9 || exit 0; fi
    if [[ $cmd != --uninstall ]]; then private_dir "$DIR" && private_dir "$DOMAINS" || die 'Небезопасный каталог DuckDNS.'
    else for c in "$DIR" "$DOMAINS"; do [[ ! -e $c && ! -L $c ]] || { [[ -d $c && ! -L $c && -O $c ]] && ! mountpoint -q "$c"; } || die "Небезопасный каталог $c"; done; fi
    safe_file "$S" && safe_file "$LOG" && safe_file "$LOCK" || die 'Небезопасный файл DuckDNS.'
    # Совместимость с экземплярами старого updater, использовавшими .lock.
    if [[ -d $DIR && ( -e $LOCK || -e $S ) ]]; then
        exec 8>>"$LOCK"; chmod 600 "$LOCK"
        if [[ $cmd == install || $cmd == --uninstall ]]; then flock -w 120 8 || die 'Старый экземпляр занят.'; else flock -n 8 || exit 0; fi
    fi
    WORK=$(mktemp -d); trap finish EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
    SELF=$(readlink -f -- "${BASH_SOURCE[0]}") || die 'Не удалось определить путь updater.'
    case $cmd in install) install_main;; --uninstall) [[ $# == 1 ]] || die 'Лишние аргументы.'; uninstall_main;; update) update_all;; *) die 'Использование: duck.sh [update|--uninstall]';; esac
}
main "$@"
DUCKDNS_CORE
if [[ ${1:-} == --uninstall ]]; then bash "$work/core.sh" --uninstall; else bash "$work/core.sh" install; fi
