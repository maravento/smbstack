#!/bin/bash
# maravento.com
#
################################################################################
#
# smbbk -- configuration backup for smbstack
# FILE: tools/smbbk.sh
#
# USAGE:
# COMMAND                         ACTION
# sudo bash smbbk.sh              Create a backup now
# sudo bash smbbk.sh --install    Register the @monthly cron entry
# sudo bash smbbk.sh --uninstall  Remove the cron entry (keeps archives)
# sudo bash smbbk.sh --restore    Restore a backup chosen from the list
#
# LOG: /var/log/smbstack.log
#
################################################################################

set -euo pipefail

# root check
if [ "$(command -p id -u)" != "0" ]; then
    echo "$(command -p date '+%Y-%m-%d %H:%M:%S') ERROR: This script must be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

# path for cron
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# logging
log_file="/var/log/smbstack.log"
log() {
    local log_msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$log_msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then
        echo "$log_msg" >&2
    else
        echo "$log_msg"
    fi
}

# prevent overlapping runs
script_lock="/var/lock/$(basename "$0" .sh).lock"
(umask 077; : >> "$script_lock") || {
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
    exit 1
}
exec 200>"$script_lock"
if ! flock -n 200; then
    log "ERROR: script $(basename "$0") is already running -abort"
    exit 1
fi

# dependencies
for dep_pkg in zip unzip iproute2 libc-bin coreutils findutils util-linux cron diffutils grep; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" != *"ok installed"* ]]; then
        log "ERROR: dependency '$dep_pkg' is not installed -abort"
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

# validation - integer only; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'

smbstack_env="/etc/smbstack/smbstack.env"
installed_path="/etc/smbstack/tools/$(basename "$0")"
restore_tmp=""

# temp file for user/group snapshot -- always cleaned up on exit
tmp_users_file=$(mktemp /tmp/tmp.XXXXXXXXXX)
chmod 600 "$tmp_users_file"
trap 'rm -f "$tmp_users_file"' EXIT

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# CRON_D
# Replace one task; retain other project tasks and serialize writers.
cron_d_set() (
    local match="$1" line="$2"
    local cron_file="/etc/cron.d/smbstack"
    local cron_tmp cron_status

    [ -n "$match" ] || return 1
    [ ! -L "$cron_file" ] || return 1
    [ ! -e "$cron_file" ] || [ -f "$cron_file" ] || return 1
    [ ! -L "${cron_file}.lock" ] || return 1
    (umask 077; : >> "${cron_file}.lock") || return 1
    exec 201>"${cron_file}.lock" || return 1
    flock -x 201 || return 1
    if [ -e "${cron_file}.update-disabled" ] && [ "${UPDATE_CRON_OWNER:-}" != "$$" ]; then
        return 1
    fi

    cron_tmp=$(mktemp "${cron_file}.XXXXXX") || return 1
    trap 'rm -f -- "$cron_tmp"' EXIT
    if [ -f "$cron_file" ]; then
        grep -vF -- "$match" "$cron_file" > "$cron_tmp" || {
            cron_status=$?
            [ "$cron_status" -eq 1 ] || return 1
        }
    fi
    if [ -n "$line" ]; then
        printf '%s\n' "$line" >> "$cron_tmp" || return 1
    fi
    if [ -s "$cron_tmp" ]; then
        chmod 644 "$cron_tmp" && chown root:root "$cron_tmp" || return 1
        mv -fT -- "$cron_tmp" "$cron_file" || return 1
    else
        rm -f -- "$cron_file" || return 1
    fi
)

# Monthly is the floor, not a recommendation: it exists so an untouched
# system still has a recent copy. Run it by hand before any change.
register_cron() {
    # Deploy self first: the cron entry must point at a path that exists,
    # whether this ran from the repo or from its final location.
    local script_path
    script_path="$(readlink -f "$0")"
    if [ "$script_path" != "$installed_path" ]; then
        if ! mkdir -p "$(dirname "$installed_path")"; then
            log "ERROR: cannot create $(dirname "$installed_path") -abort"
            exit 1
        fi
        install -m 644 -o root -g root "$(dirname "$script_path")/smbstackenv.sh" "$(dirname "$installed_path")/smbstackenv.sh" \
            || { log "ERROR: cannot deploy smbstackenv.sh -abort"; exit 1; }
        cmp -s -- "$(dirname "$script_path")/smbstackenv.sh" "$(dirname "$installed_path")/smbstackenv.sh" \
            || { log "ERROR: src and dst do not match: smbstackenv.sh -abort"; exit 1; }
        install -m 750 -o root -g root "$script_path" "$installed_path" \
            || { log "ERROR: cannot deploy $(basename "$installed_path") -abort"; exit 1; }
        cmp -s -- "$script_path" "$installed_path" \
            || { log "ERROR: src and dst do not match: $(basename "$installed_path") -abort"; exit 1; }
        log "INFO: deployed to $installed_path"
    fi

    cron_d_set "$installed_path" "@monthly root $installed_path" || { log "ERROR: cannot write project cron -abort"; return 1; }
    log "INFO: smbbk backup cron registered, runs @monthly"
}

deregister_cron() {
    cron_d_set "$installed_path" "" || { log "ERROR: cannot write project cron -abort"; return 1; }
    log "INFO: smbbk backup cron removed, archives kept"
}

# Keep only the last 3 backups. --restore calls it at the end, so a failed
# restore never loses the chosen backup.
prune_backups() {
    if [[ "$(readlink -m -- "$backup_dir")" != "$backup_dir" ]]; then
        log "ERROR: BACKUP_DIR must be $backup_dir -abort"
        exit 1
    fi
    backup_pattern=".*/smbbk_[0-9]{8}_[0-9]{6}[.]zip"
    retention_ok=1
    find "$backup_dir" -mindepth 1 -maxdepth 1 -regextype posix-extended \
        \( ! -type f -o ! -regex "$backup_pattern" \) -exec rm -rf -- {} + || retention_ok=0
    find "$backup_dir" -mindepth 1 -maxdepth 1 -regextype posix-extended \
        -type f -regex "$backup_pattern" -print0 |
        sort -z | head -z -n -3 | xargs -0 -r rm -f -- || retention_ok=0
    (( retention_ok )) || log "WARNING: backup retention incomplete -alert"
}

do_backup() {
    if ! install -d -m 700 -o root -g root "$backup_dir"; then
        log "ERROR: cannot create BACKUP_DIR from $(basename "$smbstack_env") -abort"
        exit 1
    fi

    # user/group snapshot -- essential config, not covered by any file backup.
    # getent failures are tolerated so a missing user/group doesn't abort the
    # whole backup under set -e.
    for user_entry in smbguest "${LOCAL_USER:-}"; do
        [ -n "$user_entry" ] || continue
        getent passwd "$user_entry" || true
    done > "$tmp_users_file"

    for group_entry in sambashare adm; do
        getent group "$group_entry" || true
    done >> "$tmp_users_file"

    # Project files and relevant system configuration are listed explicitly
    # so the project state can be restored.
    backup_list=()
    for backup_item in \
        /var/www/smbstack \
        /etc/smbstack \
        /etc/samba/smb.conf \
        /var/lib/samba/private \
        /etc/apache2/sites-available/smbweb.conf \
        /etc/apache2/ports.conf \
        /etc/rsyslog.d/49-fullaudit.conf \
        /etc/rsyslog.conf \
        /etc/logrotate.d/samba \
        /etc/logrotate.d/smbwatch \
        /etc/logrotate.d/smbstack \
        /etc/logrotate.d/rsyslog \
        /lib/systemd/system/smbd.service \
        /etc/systemd/system/smbwatch.service \
        /etc/cron.d/smbstack \
        "$tmp_users_file"
    do
        if [ -e "$backup_item" ]; then
            backup_list+=("$backup_item")
        else
            log "INFO: $(basename "$backup_item") not present"
        fi
    done

    if (( ${#backup_list[@]} == 0 )); then
        log "ERROR: cannot find SMBStack installation paths -abort"
        exit 1
    fi

    # Build under a .part name so zip always starts from nothing, and so a failed
    # run can only ever delete its own work. The archive takes its final name once
    # zip has succeeded, which also keeps the retention glob from seeing a partial.
    while [[ -e "$backup_zip" || -L "$backup_zip" \
          || -e "${backup_zip}.part" || -L "${backup_zip}.part" ]]; do
        sleep 1
        backup_zip="${backup_dir}/smbbk_$(date +%Y%m%d_%H%M%S).zip"
    done
    backup_part="${backup_zip}.part"
    trap 'rm -f -- "$backup_part"; log "ERROR: backup interrupted -abort"; exit 130' INT
    if (
        umask 077
        if [[ -t 2 ]] && zip_output=$(mktemp); then
            printf 'Compressing' >&2
            # fd 200 is closed here so the orphan sleep cannot keep the lock after the script exits
            while sleep 1; do printf '.' >&2; done 200>&- &
            progress_pid=$!
            trap '
                kill "$progress_pid" 2>/dev/null || true
                wait "$progress_pid" 2>/dev/null || true
                printf "\n" >&2
                cat -- "$zip_output" >&2
                rm -f -- "$zip_output"
            ' EXIT
            zip -MM -r -q -y "$backup_part" "${backup_list[@]}" >"$zip_output" 2>&1
        else
            zip -MM -r -q -y "$backup_part" "${backup_list[@]}"
        fi
    ); then
        trap - INT
        chmod 600 "$backup_part"
        if ! mv -fT -- "$backup_part" "$backup_zip"; then
            rm -f "$backup_part"
            log "ERROR: cannot rename to $(basename "$backup_zip") -abort"
            exit 1
        fi
        log "INFO: backup written to $(basename "$backup_zip")"
    else
        zip_status=$?
        trap - INT
        rm -f "$backup_part"
        log "ERROR: zip failed ($zip_status): $(basename "$backup_zip") -abort"
        exit 1
    fi
}

# keep_port <apache site> <env file> <env key>
# ports.conf is not restored: use the current port that Apache listens on
keep_port() {
    local site="$1" env_file="$2" env_key="$3" port
    for port in \
        "$(sed -nE 's/^[[:space:]]*<VirtualHost[[:space:]]+[^>]*:([0-9]+)>.*/\1/p' "$site" 2>/dev/null | head -n 1)" \
        "$(sed -n "s/^${env_key}=//p" "$env_file" 2>/dev/null | head -n 1)"; do
        [[ "$port" =~ $UH_UINT ]] || continue
        grep -qE "^[[:space:]]*Listen[[:space:]]+([^[:space:]]+:)?${port}([[:space:]]|$)" \
            /etc/apache2/ports.conf 2>/dev/null || continue
        if [ -f "${stage}${site}" ]; then
            sed -i -E "0,/^[[:space:]]*<VirtualHost/s/^([[:space:]]*<VirtualHost[[:space:]]+[^>]*:)[0-9]+>/\1${port}>/" \
                "${stage}${site}" || return 1
        fi
        sed -i "s/^${env_key}=.*/${env_key}=${port}/" "${stage}${env_file}" || return 1
        printf -v "$env_key" '%s' "$port"
        return 0
    done
    return 0
}


# Restore one backup chosen from the list. A new backup is made first.
do_restore() {
    local copies=() entries=() copy_name stamp choice confirm entry copy_index stage
    local allowed restore_item restore_check watch_active=0

    if [[ ! -t 0 ]]; then
        log "ERROR: restore needs an interactive terminal -abort"
        exit 1
    fi
    if [ ! -f /etc/smbstack/tools/smbwatch.sh ]; then
        log "ERROR: smbstack is not installed; run smbsetup.sh -abort"
        exit 1
    fi
    # The installer lock: an update in progress also pauses the cron
    (umask 077; : >> /var/lock/smbsetup.lock)
    exec 204>>/var/lock/smbsetup.lock
    if ! flock -n 204; then
        log "ERROR: smbsetup.sh is running; try again later -abort"
        exit 1
    fi
    mapfile -t copies < <(find "$backup_dir" -mindepth 1 -maxdepth 1 -type f -regextype posix-extended \
        -regex '.*/smbbk_[0-9]{8}_[0-9]{6}[.]zip' 2>/dev/null | sort -r)
    if (( ${#copies[@]} == 0 )); then
        log "ERROR: no backups found in $backup_dir -abort"
        exit 1
    fi

    echo ""
    echo "==== SMBStack Restore ===="
    for copy_index in "${!copies[@]}"; do
        copy_name="$(basename "${copies[$copy_index]}")"
        echo "$((copy_index + 1))) ${copy_name:6:4}-${copy_name:10:2}-${copy_name:12:2} ${copy_name:15:2}:${copy_name:17:2}:${copy_name:19:2}"
    done
    while true; do
        read -r -p "Select backup [Enter cancels]: " choice || {
            log "ERROR: cannot read backup selection -abort"
            exit 1
        }
        if [ -z "$choice" ]; then
            log "INFO: restore cancelled"
            return 0
        fi
        if [[ "$choice" =~ $UH_UINT ]] && (( ${#choice} <= 3 )) && (( choice >= 1 && choice <= ${#copies[@]} )); then
            break
        fi
        log "INFO: invalid backup selection -retry"
    done
    copy_name="$(basename "${copies[choice - 1]}")"
    stamp="${copy_name:6:4}-${copy_name:10:2}-${copy_name:12:2} ${copy_name:15:2}:${copy_name:17:2}:${copy_name:19:2}"

    # Work on a copy: the new backup can remove the oldest one by retention
    restore_tmp="$(mktemp -d /var/tmp/smbbk-restore.XXXXXX)" || {
        log "ERROR: cannot create the restore folder -abort"
        exit 1
    }
    trap 'rm -rf -- "$restore_tmp"; rm -f -- "$tmp_users_file"' EXIT
    stage="${restore_tmp}/stage"
    if ! cp -- "${copies[choice - 1]}" "${restore_tmp}/copy.zip"; then
        log "ERROR: cannot copy $copy_name -abort"
        exit 1
    fi
    if ! unzip -tq "${restore_tmp}/copy.zip" >/dev/null 2>&1; then
        log "ERROR: backup $copy_name is damaged -abort"
        exit 1
    fi
    # Entries a backup may hold; anything else stops the restore
    allowed='^(var/www/smbstack/.*|etc/smbstack/.*|etc/samba/smb\.conf|var/lib/samba/private/.*|etc/apache2/(sites-available/smbweb|ports)\.conf|etc/rsyslog\.d/(49-)?fullaudit\.conf|etc/rsyslog\.conf|etc/logrotate\.d/(samba|smbwatch|smbstack|rsyslog)|(usr/)?lib/systemd/system/smbd\.service|etc/systemd/system/smbwatch\.service|etc/cron\.d/smbstack|tmp/tmp\.[A-Za-z0-9]+)$'
    mapfile -t entries < <(unzip -Z1 "${restore_tmp}/copy.zip")
    for entry in "${entries[@]}"; do
        if [[ "$entry" =~ (^|/)\.\.(/|$) ]] || ! [[ "$entry" =~ $allowed ]]; then
            log "ERROR: [1/2] unexpected entry in backup: $entry"
            log "ERROR: [2/2] the restore was not started -abort"
            exit 1
        fi
    done
    if ! (umask 022; unzip -X -K -q "${restore_tmp}/copy.zip" -d "$stage"); then
        log "ERROR: cannot extract $copy_name -abort"
        exit 1
    fi
    if [ ! -f "${stage}${smbstack_env}" ]; then
        log "ERROR: smbstack.env missing from backup -abort"
        exit 1
    fi
    # With another BACKUP_DIR the next backups and updates would abort
    if ! (
        unset BACKUP_DIR
        load_smbstack_env "${stage}${smbstack_env}" 'BACKUP_DIR'
        [ "${BACKUP_DIR:-}" = "$backup_dir" ]
    ) >/dev/null 2>&1; then
        log "ERROR: [1/2] invalid smbstack.env in the backup"
        log "ERROR: [2/2] the restore was not started -abort"
        exit 1
    fi
    # The backup must match this server: user, shared folder and LAN address
    for restore_check in user folder address samba; do
        if ! (
            load_smbstack_env "${stage}${smbstack_env}" 'LOCAL_USER SHARED_PATH SMB_IFACE SERVER_IP'
            case "$restore_check" in
                user) id -- "$LOCAL_USER" && id smbguest ;;
                folder) [[ -n "$SHARED_PATH" && -d "$SHARED_PATH" ]] ;;
                address) ip -4 -o addr show dev "$SMB_IFACE" | grep -qF " ${SERVER_IP}/" ;;
                samba) testparm -s "${stage}/etc/samba/smb.conf" ;;
            esac
        ) >/dev/null 2>&1; then
            case "$restore_check" in
                user) log "ERROR: [1/2] the user of the backup does not exist here" ;;
                folder) log "ERROR: [1/2] the shared folder of the backup is not here" ;;
                address) log "ERROR: [1/2] the backup uses another LAN IP or interface" ;;
                samba) log "ERROR: [1/2] invalid smb.conf in the backup" ;;
            esac
            log "ERROR: [2/2] the restore was not started -abort"
            exit 1
        fi
    done
    # Not restored: Samba accounts and the size cache
    # find does not follow links: a linked folder in the backup is never emptied
    find "$stage" \( -path "${stage}/var/www/smbstack/.size_cache" \
        -o -path "${stage}/var/www/smbstack/.size_cache/*" \) -delete
    find "$stage" -path "${stage}${installed_path}" -delete
    # Older backups hold the audit rule under its previous name
    if [ -f "${stage}/etc/rsyslog.d/fullaudit.conf" ] \
        && ! mv -f "${stage}/etc/rsyslog.d/fullaudit.conf" "${stage}/etc/rsyslog.d/49-fullaudit.conf"; then
        log "ERROR: [1/2] cannot rename the audit rule of the backup"
        log "ERROR: [2/2] the restore was not started -abort"
        exit 1
    fi
    if ! keep_port /etc/apache2/sites-available/smbweb.conf "$smbstack_env" SMB_PANEL_PORT; then
        log "ERROR: [1/2] cannot keep the current port"
        log "ERROR: [2/2] the restore was not started -abort"
        exit 1
    fi

    echo ""
    echo "This replaces smb.conf, the SMBStack configuration and code and its web"
    echo "panel with the backup of $stamp."
    echo "Shared folders added to smb.conf after that date are lost."
    echo "smbwatch and its folder list return to that date."
    echo "Shared files and Samba passwords are not changed."
    echo "Samba restarts: open files are disconnected for a few seconds."
    echo "A new backup is made first."
    read -r -p "Type RESTORE to continue: " confirm || {
        log "ERROR: cannot read confirmation -abort"
        exit 1
    }
    if [ "$confirm" != "RESTORE" ]; then
        log "INFO: restore cancelled"
        return 0
    fi

    do_backup

    # Stopped before the lock: older versions of smbwatch.sh kept it while running
    if [ -e /etc/systemd/system/smbwatch.service ]; then
        if systemctl is-active --quiet smbwatch.service; then watch_active=1; fi
        if ! systemctl stop smbwatch.service || systemctl is-active --quiet smbwatch.service; then
            log "ERROR: cannot stop smbwatch.service -abort"
            exit 1
        fi
    fi
    # The same lock that smbwatch.sh and smbsetup.sh use
    (umask 077; : >> /var/lock/smbstack-smbwatch-config.lock)
    exec 202>>/var/lock/smbstack-smbwatch-config.lock
    if ! flock -w 10 202; then
        (( ! watch_active )) || systemctl start --no-block smbwatch.service || true
        log "ERROR: smbwatch is being configured; try again later -abort"
        exit 1
    fi

    # Checked here: smbreport may have created it during the confirmation
    [ ! -e /var/www/smbstack/web/smbreport.json ] \
        || find "$stage" -path "${stage}/var/www/smbstack/web/smbreport.json" -delete

    # Not restored, shared with other software: ports.conf, rsyslog.conf,
    # smbd.service and the samba and rsyslog rotation
    for restore_item in \
        /etc/smbstack \
        /var/www/smbstack \
        /etc/samba/smb.conf \
        /etc/apache2/sites-available/smbweb.conf \
        /etc/rsyslog.d/49-fullaudit.conf \
        /etc/logrotate.d/smbwatch \
        /etc/logrotate.d/smbstack \
        /etc/cron.d/smbstack \
        /etc/systemd/system/smbwatch.service
    do
        [ -e "${stage}${restore_item}" ] || continue
        if ! cp -a --remove-destination -T -- "${stage}${restore_item}" "$restore_item"; then
            log "ERROR: [1/2] cannot restore $(basename "$restore_item")"
            log "ERROR: [2/2] restore incomplete; run --restore again -abort"
            exit 1
        fi
    done

    # A failed update leaves apache2 stopped
    if [ -e /etc/cron.d/smbstack.update-disabled ] && systemctl is-enabled --quiet apache2; then
        systemctl start apache2 || log "WARNING: cannot start apache2 -alert"
    fi
    # A failed update leaves the project cron paused; the restored one replaces it
    if [ -e "${stage}/etc/cron.d/smbstack" ]; then
        rm -f -- /etc/cron.d/smbstack.update-disabled || log "WARNING: cannot clear paused cron -alert"
    fi
    systemctl daemon-reload || log "WARNING: cannot reload systemd units -alert"
    exec 202>&-
    systemctl restart smbd.service || true
    sleep 3
    if ! systemctl is-active --quiet smbd.service; then
        log "ERROR: [1/2] smbd does not start with this backup"
        log "ERROR: [2/2] run --restore with a known good backup -abort"
        exit 1
    fi
    # smbwatch is optional: its failure does not stop the project
    if [ -e /etc/systemd/system/smbwatch.service ]; then
        if grep -q '^WATCH_LIMIT_GB=' "$smbstack_env"; then
            systemctl enable smbwatch.service 2>/dev/null || true
            systemctl restart smbwatch.service || true
            sleep 3
            systemctl is-active --quiet smbwatch.service \
                || log "WARNING: smbwatch does not start; check smbwatch.log -alert"
        else
            log "WARNING: backup without smbwatch; run its --install -alert"
        fi
    fi
    systemctl restart rsyslog || log "WARNING: cannot restart rsyslog -alert"
    if systemctl is-active --quiet apache2; then
        systemctl reload apache2 || log "WARNING: cannot reload apache2 -alert"
    fi
    prune_backups
    log "INFO: restored the backup of $stamp"
}

# ------------------------------------------------------------------------------
# ENV
# ------------------------------------------------------------------------------

# PERMS
# Owner and mode of every .env this script reads
env_specs=("$smbstack_env root:www-data 640")
# --restore must work when this file is missing or damaged
if [ "${1:-}" = "--restore" ]; then env_specs=(); fi
for env_spec in "${env_specs[@]}"; do
    read -r env_path env_owner_want env_perms_want <<< "$env_spec"
    if [ ! -f "$env_path" ]; then
        log "ERROR: $(basename "$env_path") not found -abort"
        exit 1
    fi
    env_owner=$(stat -c '%U:%G' "$env_path" 2>/dev/null)
    env_perms=$(stat -c '%a' "$env_path" 2>/dev/null)
    if [[ "$env_owner" != "$env_owner_want" ]] \
       || [[ "$env_perms" != "$env_perms_want" ]]; then
        if chown "$env_owner_want" "$env_path" 2>/dev/null \
           && chmod "$env_perms_want" "$env_path" 2>/dev/null; then
            log "INFO: $(basename "$env_path") perms fixed -fixed"
        else
            log "ERROR: cannot fix $(basename "$env_path") perms -abort"
            exit 1
        fi
    fi
done
unset env_specs env_spec env_path env_owner_want env_perms_want
unset env_owner env_perms

# LOAD_CONF
if ! source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/smbstackenv.sh" 2>/dev/null; then
    log "ERROR: cannot load smbstackenv.sh -abort"
    exit 1
fi
env_keys='LOCAL_USER BACKUP_DIR'
unset BACKUP_DIR
# LOAD
if [ "${1:-}" = "--restore" ]; then
    BACKUP_DIR="/etc/bak/smbstack"
    # Empty when the file cannot be read; only recorded in the new backup
    LOCAL_USER="$(exec 2>/dev/null; log() { :; }
        load_smbstack_env "$smbstack_env" 'LOCAL_USER' && printf '%s' "${LOCAL_USER:-}")" || LOCAL_USER=""
else
    load_smbstack_env "$smbstack_env" "$env_keys" || { log "ERROR: cannot load smbstack.env -abort"; exit 1; }
fi

# KEY CHECK
key_errors=()
for env_key in LOCAL_USER; do
    if [ "${1:-}" = "--restore" ]; then break; fi
    if ! grep -q "^${env_key}=" "$smbstack_env"; then
        key_errors+=("$env_key missing line")
    elif [[ -z "${!env_key:-}" ]]; then
        key_errors+=("$env_key not set")
    fi
done
if (( ${#key_errors[@]} > 0 )); then
    for key_error in "${key_errors[@]}"; do
        log "WARNING: $key_error -alert"
    done
    log "ERROR: ${#key_errors[@]} key(s) invalid in $(basename "$smbstack_env") -abort"
    exit 1
fi
unset key_errors key_error env_key

backup_dir="/etc/bak/smbstack"
if [[ "${BACKUP_DIR:-}" != "$backup_dir" ]] \
   || [[ "$(readlink -m -- "$backup_dir")" != "$backup_dir" ]]; then
    log "ERROR: BACKUP_DIR must be $backup_dir -abort"
    exit 1
fi
backup_zip="${backup_dir}/smbbk_$(date +%Y%m%d_%H%M%S).zip"

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

case "${1:-}" in
    --install)
        log "INFO: smbbk start..."
        register_cron || exit 1
        log "INFO: smbbk done"
        exit 0
        ;;
    --uninstall)
        log "INFO: smbbk start..."
        deregister_cron || exit 1
        log "INFO: smbbk done"
        exit 0
        ;;
    --restore)
        log "INFO: smbbk start..."
        do_restore
        log "INFO: smbbk done"
        exit 0
        ;;
    "")
        log "INFO: smbbk start..."
        ;;
    *)
        log "ERROR: invalid option -abort"
        echo "Usage: $(basename "$0") [--install|--uninstall|--restore]"
        echo "Without arguments: create a backup"
        exit 1
        ;;
esac

# ------------------------------------------------------------------------------
# BACKUP
# ------------------------------------------------------------------------------

do_backup
prune_backups

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: smbbk done"
