#!/bin/bash
# maravento.com
#
################################################################################
#
# smbwatch -- shared folder size monitor for smbstack
# FILE: tools/smbwatch.sh
#
# USAGE:
# COMMAND                            ACTION
# sudo bash smbwatch.sh --install    Ask for the keys, enable and start the service
# sudo bash smbwatch.sh --uninstall  Confirm removal of the service and keys
# sudo bash smbwatch.sh --start      Start the service
# sudo bash smbwatch.sh --stop       Stop the service
# sudo bash smbwatch.sh --status     Report whether the watcher runs
#
# LOG: /var/log/smbwatch.log
#
################################################################################

set -uo pipefail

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
log_file="/var/log/smbwatch.log"
log() {
    local log_msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$log_msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then
        echo "$log_msg" >&2
    else
        echo "$log_msg"
    fi
}

# dependencies
if ! command -v awk >/dev/null 2>&1; then
    log "ERROR: awk is not installed -abort"
    exit 1
fi
for dep_pkg in inotify-tools procps coreutils findutils systemd util-linux sed grep; do
    if [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" != *"ok installed"* ]]; then
        log "ERROR: dependency '$dep_pkg' is not installed -abort"
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

script_dir="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
script_path="$script_dir/$(basename "$0")"
smbstack_env="/etc/smbstack/smbstack.env"
run_dir="/run"
mkdir -p "$run_dir"
pid_file="$run_dir/smbstack-smbwatch.pid"
state_file="$run_dir/smbstack-smbwatch.state"
service_name="smbwatch.service"
service_file="/etc/systemd/system/$service_name"

# validation - use canonical validators directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'
UH_ENTRY_NAME='^[A-Za-z0-9]([A-Za-z0-9 ._-]*[A-Za-z0-9_-])?$'

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

# SERVICE
# Write the systemd unit. A crash restarts in 10 seconds; repeated failures
# space the retries up to 5 minutes, so a missing mount does not fill the log.
write_service() {
    local service_tmp
    service_tmp=$(mktemp "${service_file}.XXXXXX") || return 1
    if cat > "$service_tmp" <<EOF && chmod 644 "$service_tmp" && chown root:root "$service_tmp" \
        && mv -fT -- "$service_tmp" "$service_file"
[Unit]
Description=SMBStack shared folder watcher
After=local-fs.target remote-fs.target
StartLimitIntervalSec=0

[Service]
Type=forking
PIDFile=$pid_file
ExecStart=$script_path --daemon
Restart=always
RestartSec=10
RestartSteps=5
RestartMaxDelaySec=300
TimeoutStartSec=120
StandardOutput=null
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
    then
        systemctl daemon-reload
    else
        rm -f -- "$service_tmp"
        return 1
    fi
}

# $! only captures the PID of the last stage of the "inotifywait | while read"
# pipeline (the subshell), not inotifywait itself. Guard against that PID
# being alive on its own (or reused by an unrelated process) by also
# confirming a real inotifywait process exists in the same process group.
is_smbwatch_running() {
    local watch_pid="$1" process_group
    kill -0 "$watch_pid" 2>/dev/null || return 1
    process_group=$(ps -o pgid= -p "$watch_pid" 2>/dev/null | tr -d ' ')
    [ -n "$process_group" ] && pgrep -g "$process_group" -x inotifywait >/dev/null 2>&1
}

# wait for the mounted path
wait_mounted_path() {
    local target_path="$1" max_attempts="${2:-12}" attempt=1

    while (( attempt <= max_attempts )); do
        [ -d "$target_path" ] && return 0
        log "INFO: waiting for $(basename "$target_path") ($attempt/$max_attempts)"
        attempt=$((attempt + 1))
        sleep 5
    done

    return 1
}

set_env_var() {
    local env_key="$1" env_value="$2"
    local esc_val
    env_value=$(printf '%s' "$env_value" | tr -d '\r\n')
    esc_val=$(printf '%s' "$env_value" | sed -e 's/[\&|]/\\&/g')
    if grep -q "^${env_key}=" "$smbstack_env"; then
        sed -i "s|^${env_key}=.*|${env_key}=${esc_val}|" "$smbstack_env"
    else
        echo "${env_key}=${env_value}" >> "$smbstack_env"
    fi
}

# HANDLE NEW FILE
# Move a newly created file to the recycle folder when it exceeds the limit
handle_new_file() {
    local new_file="$1"

    [ ! -e "$new_file" ] && return

    local rel_path="${new_file#"$SHARED_PATH"/}"
    local watched_dir="$SHARED_PATH/${rel_path%%/*}"

    local dir_size
    dir_size=$(du -sb "$watched_dir" 2>/dev/null | awk '{print $1}')
    [[ "$dir_size" =~ $UH_UINT ]] || dir_size=0

    if [ "$dir_size" -ge "$size_limit" ]; then
        install -d -o root -g root -m 755 "$recycle_dir"
        local recycle_date
        recycle_date=$(date +%Y%m%d)
        local dest_path="$recycle_dir/$recycle_date"
        install -d -o root -g root -m 755 "$dest_path"

        if [ -f "$new_file" ]; then
            if ! mv -fT --backup=numbered -- "$new_file" \
                "$dest_path/$(basename "$new_file")"; then
                log "WARNING: cannot recycle $(basename "$new_file") -alert"
                return 1
            fi
            touch -h "$dest_path/$(basename "$new_file")"
            log "INFO: moved to recycle: $(basename "$new_file")"
        elif [ -d "$new_file" ] && [ -z "$(ls -A "$new_file")" ]; then
            if ! mv -fT --backup=numbered -- "$new_file" \
                "$dest_path/$(basename "$new_file")"; then
                log "WARNING: cannot recycle $(basename "$new_file") -alert"
                return 1
            fi
            touch -h "$dest_path/$(basename "$new_file")"
            log "INFO: moved empty dir to recycle: $(basename "$new_file")"
        fi
    fi
}

# SYSTEM NAME
# True when a root name is in WATCH_ROOT_SYSTEM; a trailing * matches a prefix
is_system_name() {
    local entry_name="$1" system_name
    for system_name in "${root_system[@]}"; do
        if [[ "$system_name" == *\* ]]; then
            [[ "$entry_name" == "${system_name%\*}"* ]] && return 0
        else
            [ "$entry_name" = "$system_name" ] && return 0
        fi
    done
    return 1
}

# HANDLE ROOT ENTRY
# Move a new entry of the shared root that is not in WATCH_ROOT_ALLOW
handle_root_entry() {
    local root_entry="$1" entry_name allowed_name dest_path
    entry_name="${root_entry##*/}"
    # the recycle bin itself is never moved
    [ "$entry_name" = .recycle ] && return
    # system folders of Windows, Linux, macOS and Android are never touched
    is_system_name "$entry_name" && return
    if (
        LC_ALL=C
        [[ "$entry_name" =~ $UH_ENTRY_NAME ]] \
            && (( ${#entry_name} <= 255 ))
    ); then
        for allowed_name in "${root_allow[@]}"; do
            [ "$entry_name" = "$allowed_name" ] && return
        done
    fi
    [ -e "$root_entry" ] || [ -L "$root_entry" ] || return

    dest_path="$recycle_dir/$(date +%Y%m%d)"
    install -d -o root -g root -m 755 "$recycle_dir" "$dest_path"
    if ! mv -fT --backup=numbered -- "$root_entry" "$dest_path/$entry_name"; then
        log "WARNING: cannot recycle $entry_name -alert"
        return 1
    fi
    # the weekly cleanup checks the date of every item inside the folder
    find -P "$dest_path/$entry_name" -exec touch -h -- {} + \
        || log "WARNING: cannot update dates of $entry_name -alert"
    log "INFO: moved from root to recycle: $entry_name"
}

# ------------------------------------------------------------------------------
# ENV
# ------------------------------------------------------------------------------

# PERMS
# Owner and mode of every .env this script reads
env_specs=("$smbstack_env root:www-data 640")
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
# Read known key=value pairs from a config file, without sourcing it
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/smbstackenv.sh"
env_keys='SHARED_PATH WATCH_LIMIT_GB WATCH_EXCLUDE WATCH_ROOT_ALLOW WATCH_ROOT_SYSTEM'

# LOAD
# Reads smbstack.env; a missing key is handled by the check below
load_smbstack_env "$smbstack_env" "$env_keys" || true

# KEY CHECK
# Deferred into a function, not run at top level: install creates the two
# WATCH keys, so a top-level check would abort before install could write
# them. stop and status do not need them either. Only start calls this.
#
# Collect every failure first, then decide -- a single abort reports them all
check_keys() {
    local key_errors key_error env_key allowed_name allow_rest allow_index
    local system_name system_rest system_index
    key_errors=()
    for env_key in SHARED_PATH WATCH_EXCLUDE WATCH_ROOT_SYSTEM; do
        if ! grep -q "^${env_key}=" "$smbstack_env"; then
            key_errors+=("$env_key missing line")
        elif [[ -z "${!env_key:-}" ]]; then
            key_errors+=("$env_key not set")
        fi
    done
    if ! grep -q "^WATCH_LIMIT_GB=" "$smbstack_env"; then
        key_errors+=("WATCH_LIMIT_GB missing line")
    elif [[ -z "${WATCH_LIMIT_GB:-}" ]]; then
        key_errors+=("WATCH_LIMIT_GB not set")
    elif ! [[ "$WATCH_LIMIT_GB" =~ $UH_UINT ]] \
         || [ "${#WATCH_LIMIT_GB}" -gt 5 ] \
         || [ "$WATCH_LIMIT_GB" -lt 1 ] \
         || [ "$WATCH_LIMIT_GB" -gt 10000 ]; then
        key_errors+=("WATCH_LIMIT_GB invalid GB, expected 1 to 10000")
    fi
    root_allow=()
    if [[ -n "${WATCH_ROOT_ALLOW:-}" ]]; then
        allow_rest="$WATCH_ROOT_ALLOW"
        allow_index=1
        while true; do
            allowed_name="${allow_rest%%,*}"
            if ! (
                LC_ALL=C
                [[ "$allowed_name" =~ $UH_ENTRY_NAME ]] \
                    && (( ${#allowed_name} <= 255 ))
            ); then
                key_errors+=("WATCH_ROOT_ALLOW entry $allow_index invalid name")
                break
            fi
            root_allow+=("$allowed_name")
            [[ "$allow_rest" == *,* ]] || break
            allow_rest="${allow_rest#*,}"
            allow_index=$((allow_index + 1))
        done
    fi
    # system names may be hidden or contain $; only a trailing * is a wildcard
    root_system=()
    if [[ -n "${WATCH_ROOT_SYSTEM:-}" ]]; then
        system_rest="$WATCH_ROOT_SYSTEM"
        system_index=1
        while true; do
            system_name="${system_rest%%,*}"
            if ! (
                LC_ALL=C
                [[ "$system_name" =~ ^[[:graph:]]([[:print:]]*[[:graph:]])?$ ]] \
                    && [[ "$system_name" != */* ]] \
                    && [[ "${system_name%\*}" != *\** ]] \
                    && [ -n "${system_name%\*}" ] \
                    && [ "$system_name" != . ] && [ "$system_name" != .. ] \
                    && (( ${#system_name} <= 255 ))
            ); then
                key_errors+=("WATCH_ROOT_SYSTEM entry $system_index invalid name")
                break
            fi
            root_system+=("$system_name")
            [[ "$system_rest" == *,* ]] || break
            system_rest="${system_rest#*,}"
            system_index=$((system_index + 1))
        done
    fi
    if (( ${#key_errors[@]} > 0 )); then
        for key_error in "${key_errors[@]}"; do
            log "WARNING: $key_error -alert"
        done
        log "ERROR: [1/2] ${#key_errors[@]} key(s) invalid in $(basename "$smbstack_env")"
        log "ERROR: [2/2] run '$(basename "$0") --install' first -abort"
        exit 1
    fi
}

# ------------------------------------------------------------------------------
# INSTALL
# ------------------------------------------------------------------------------

lock_watch_config() {
    local config_lock="/var/lock/smbstack-smbwatch-config.lock"
    if [[ -L "$config_lock" ]] \
        || ! (umask 077; : >> "$config_lock") \
        || ! { exec 202>>"$config_lock"; }; then
        log "ERROR: cannot open SMBwatch config lock -abort"
        exit 1
    fi
    local lock_status=0
    flock -n -E 75 202 || lock_status=$?
    if (( lock_status != 0 )); then
        if [[ "${1:-}" == start && "$lock_status" == 75 ]]; then
            printf '%s INFO: SMBwatch configuration busy -skip\n' \
                "$(date '+%Y-%m-%d %H:%M:%S')" >&2
            exit 75
        fi
        log "ERROR: cannot acquire SMBwatch config lock -abort"
        exit 1
    fi
}

# The only action that writes a key. It asks the operator, writes both WATCH
# keys into smbstack.env, writes the systemd unit and then enables and starts
# it. A .env is written by an installer or by the administrator, never by
# a script in normal operation.
install_module() {
    local input_limit input_exclude watch_header_added

    if [ ! -t 0 ]; then
        log "ERROR: installation requires answering questions -abort"
        exit 1
    fi

    while true; do
        read -rp "Enter watch limit per folder in GB [10]: " input_limit
        input_limit="${input_limit:-10}"
        if [[ "$input_limit" =~ $UH_UINT ]] \
           && [ "${#input_limit}" -le 5 ] \
           && [ "$input_limit" -ge 1 ] \
           && [ "$input_limit" -le 10000 ]; then
            WATCH_LIMIT_GB="$input_limit"
            break
        fi
        log "INFO: enter a valid number between 1 and 10000 -retry"
    done

    while true; do
        if ! read -rp "Enter folders to exclude from watch limit (comma-separated, or leave empty): " input_exclude; then
            log "ERROR: missing watch exclusions input -abort"
            exit 1
        fi
        if [[ "$input_exclude" == [[:space:]\"\']* || "$input_exclude" == *[[:space:]\"\'] ]]; then
            log "INFO: enter exclusions without outer quotes or spaces -retry"
            continue
        fi
        WATCH_EXCLUDE="${input_exclude:-NONE}"
        break
    done

    (
        lock_watch_config
        # first time either key is written: wrap them in a divider block, like
        # uhm.env does for its own sections
        watch_header_added=0
        if ! grep -q '^WATCH_LIMIT_GB=' "$smbstack_env" \
           && ! grep -q '^WATCH_EXCLUDE=' "$smbstack_env"; then
            {
                echo ""
                echo "# ============================================================================="
                echo "# SMBWATCH (added by smbwatch.sh --install)"
                echo "# ============================================================================="
            } >> "$smbstack_env"
            watch_header_added=1
        fi

        set_env_var "WATCH_LIMIT_GB" "$WATCH_LIMIT_GB"
        log "INFO: watch limit set to ${WATCH_LIMIT_GB} GB"
        set_env_var "WATCH_EXCLUDE" "$WATCH_EXCLUDE"
        if [ -n "$input_exclude" ]; then
            log "INFO: excluded folders: ${WATCH_EXCLUDE}"
        else
            log "INFO: no folders excluded"
        fi
        # default: DEMO from smbsetup.sh plus two samples of the format;
        # an existing line is kept
        if ! grep -q '^WATCH_ROOT_ALLOW=' "$smbstack_env"; then
            set_env_var "WATCH_ROOT_ALLOW" "DEMO,DEMO2,demo.url"
            log "INFO: root allow set to samples; edit $(basename "$smbstack_env")"
        fi
        # system folders that smbwatch never moves, measures or reports
        if ! grep -q '^WATCH_ROOT_SYSTEM=' "$smbstack_env"; then
            set_env_var "WATCH_ROOT_SYSTEM" '.Trash-*,System Volume Information,$RECYCLE.BIN,lost+found,.Trashes,.Spotlight-V100,.fseventsd,.TemporaryItems,LOST.DIR,.android_secure'
            log "INFO: system folders set; edit $(basename "$smbstack_env")"
        fi

        if [ "$watch_header_added" -eq 1 ]; then
            echo "# =============================================================================" >> "$smbstack_env"
        fi

        write_service || { log "ERROR: cannot write $service_name -abort"; exit 1; }
    ) || exit 1

    systemctl enable "$service_name" || { log "ERROR: cannot enable $service_name -abort"; exit 1; }
    # restart: a running watcher must load the new keys
    systemctl restart "$service_name" || { log "ERROR: $service_name failed to start -abort"; exit 1; }
    log "INFO: $service_name enabled and running"
}

# ------------------------------------------------------------------------------
# UNINSTALL
# ------------------------------------------------------------------------------

# Stops and removes the service and removes both WATCH keys, so a
# later install starts from a clean state.
uninstall_module() (
    lock_watch_config

    if [ -f "$service_file" ]; then
        systemctl disable --now "$service_name" || { log "ERROR: cannot stop $service_name -abort"; exit 1; }
        rm -f -- "$service_file" "$state_file"
        systemctl daemon-reload
        log "INFO: $service_name removed"
    fi

    # Both edits go to a temporary file published with one rename. An empty block
    # is removed whole; a block with operator lines keeps them.
    local env_tmp
    if ! env_tmp=$(mktemp "${smbstack_env}.XXXXXX"); then
        log "ERROR: cannot update $(basename "$smbstack_env") -abort"
        exit 1
    fi
    if ! { sed '/^WATCH_LIMIT_GB=/d; /^WATCH_EXCLUDE=/d; /^WATCH_ROOT_ALLOW=/d; /^WATCH_ROOT_SYSTEM=/d' "$smbstack_env" \
            | sed -z 's/\n\n# =*\n# SMBWATCH (added by smbwatch.sh --install)\n# =*\n# =*\n/\n/' > "$env_tmp" \
        && chown --reference="$smbstack_env" -- "$env_tmp" \
        && chmod --reference="$smbstack_env" -- "$env_tmp" \
        && mv -fT -- "$env_tmp" "$smbstack_env"; }; then
        rm -f -- "$env_tmp"
        log "ERROR: cannot update $(basename "$smbstack_env") -abort"
        exit 1
    fi
    log "INFO: WATCH keys removed from $(basename "$smbstack_env")"
)

# START
# Start the service
start() {
    if [ ! -f "$service_file" ]; then
        log "ERROR: smbwatch is not installed, run --install first -abort"
        exit 1
    fi
    if systemctl is-active --quiet "$service_name"; then
        log "INFO: smbwatch is already running"
        return 0
    fi
    systemctl start "$service_name" || { log "ERROR: $service_name failed to start -abort"; exit 1; }
    log "INFO: $service_name started"
}

# DAEMON
# Run by the service: launch inotifywait in background and write its pid file
run_daemon() (
    lock_watch_config start
    load_smbstack_env "$smbstack_env" "$env_keys" || true

    # prevent overlapping runs
    script_lock="/var/lock/$(basename "$0" .sh).lock"
    (umask 077; : >> "$script_lock")
    exec 200>"$script_lock"
    if ! flock -n 200; then
        log "ERROR: script $(basename "$0") is already running -abort"
        exit 1
    fi

    if [ -f "$pid_file" ] && is_smbwatch_running "$(cat "$pid_file")"; then
        log "ERROR: already running with PID $(cat "$pid_file") -abort"
        exit 1
    fi

    if [ ! -f "$log_file" ]; then
        touch "$log_file"
        chmod 640 "$log_file"
        chown root:root "$log_file"
    fi

    check_keys
    [ "$WATCH_EXCLUDE" = "NONE" ] && WATCH_EXCLUDE=""

    size_limit=$((WATCH_LIMIT_GB * 1024 * 1024 * 1024))

    # BUILD WATCH_DIR from SHARED_PATH first-level subdirs (excluding hidden dirs and excluded folders)
    if ! wait_mounted_path "$SHARED_PATH"; then
        log "ERROR: shared folder $(basename "$SHARED_PATH") unavailable; check mount -abort"
        exit 1
    fi

    recycle_dir="$SHARED_PATH/.recycle/smbwatch"
    watch_dirs=()
    IFS=',' read -ra exclude_list <<< "${WATCH_EXCLUDE:-}"
    while IFS= read -r -d '' shared_subdir; do
        dir_name="$(basename "$shared_subdir")"
        [[ "$dir_name" == .* ]] && continue
        is_system_name "$dir_name" && continue
        is_excluded=0
        for excluded_name in "${exclude_list[@]}"; do
            excluded_name="${excluded_name#"${excluded_name%%[![:space:]]*}"}" ; excluded_name="${excluded_name%"${excluded_name##*[![:space:]]}"}"
            [ "$dir_name" = "$excluded_name" ] && is_excluded=1 && break
        done
        [ "$is_excluded" -eq 1 ] && continue
        watch_dirs+=("$shared_subdir")
    done < <(find "$SHARED_PATH" -mindepth 1 -maxdepth 1 -type d -print0)

    if [ "${#watch_dirs[@]}" -eq 0 ]; then
        log "ERROR: no subdirectories found in $(basename "$SHARED_PATH") -abort"
        exit 1
    fi

    # Root guard: off while WATCH_ROOT_ALLOW is empty or missing
    root_path="${SHARED_PATH%/}"

    printf '%s\n' "${watch_dirs[@]}" > "$state_file"

    log "INFO: starting smbwatch"
    log "INFO: shared path: $SHARED_PATH"
    log "INFO: watch limit: ${WATCH_LIMIT_GB} GB per folder"
    for watch_dir in "${watch_dirs[@]}"; do
        log "INFO: watching $(basename "$watch_dir")"
    done
    log "INFO: excluded: ${WATCH_EXCLUDE:-none}"
    log "INFO: system names: ${#root_system[@]}"
    if (( ${#root_allow[@]} > 0 )); then
        log "INFO: root guard on: ${#root_allow[@]} allowed name(s)"
        # a typo in the list or a stray entry already present is only reported
        for allowed_name in "${root_allow[@]}"; do
            [ -e "$root_path/$allowed_name" ] \
                || log "WARNING: allowed but not in root: $allowed_name -alert"
        done
        while IFS= read -r -d '' root_entry; do
            entry_name="${root_entry##*/}"
            [ "$entry_name" = .recycle ] && continue
            is_system_name "$entry_name" && continue
            is_allowed=0
            for allowed_name in "${root_allow[@]}"; do
                [ "$entry_name" = "$allowed_name" ] && is_allowed=1 && break
            done
            [ "$is_allowed" -eq 1 ] \
                || log "WARNING: in root but not allowed: $entry_name -alert"
        done < <(find "$root_path" -mindepth 1 -maxdepth 1 -print0)
    else
        log "WARNING: WATCH_ROOT_ALLOW not set, root guard off -alert"
    fi
    log "INFO: recycle bin: .recycle/smbwatch"
    log "INFO: log: $log_file"

    # A file is handled on close_write or moved_to, never on create: create
    # fires the moment the transfer starts, so acting on it would measure the
    # folder and move the file while it is still being written. A file that
    # arrives by rename fires only moved_to, so a file moved in from another
    # folder would otherwise skip the limit. A directory only ever fires
    # create, and is recognized by the ISDIR flag.
    set -m
    # The root watcher is not recursive and shares the pipe, so --stop ends
    # both watchers with the same process group.
    {
        inotifywait -m -r -e create -e close_write -e moved_to --no-newline --timefmt %s --format '%T|%e|%w%f%0' "${watch_dirs[@]}" 202>&- 2>>"$log_file" &
        if (( ${#root_allow[@]} > 0 )); then
            inotifywait -m -e create -e close_write -e moved_to --no-newline --timefmt %s --format '%T|%e|%w%f%0' "$root_path" 202>&- 2>>"$log_file" &
        fi
        wait -n
        kill $(jobs -p) 2>/dev/null
    } 202>&- | while IFS='|' read -r -d '' event_time event_name new_file; do
        # a folder moved into the root counts too; below the root it does not
        if [[ "${new_file%/*}" == "$root_path" ]]; then
            handle_root_entry "$new_file"
            continue
        fi
        case "$event_name" in
            *ISDIR*)      [[ "$event_name" == CREATE* ]] || continue ;;
            CLOSE_WRITE*|MOVED_TO*) ;;
            *)            continue ;;
        esac
        # wait only while the event is recent, so the writer can finish
        (( EPOCHSECONDS - event_time > 1 )) || sleep 1
        handle_new_file "$new_file"
    done 202>&- &

    local watch_pid=$! attempt process_group
    for (( attempt=0; attempt<100; attempt++ )); do
        is_smbwatch_running "$watch_pid" && break
        sleep 0.02
    done
    if ! is_smbwatch_running "$watch_pid" || ! printf '%s\n' "$watch_pid" > "$pid_file"; then
        process_group=$(ps -o pgid= -p "$watch_pid" 2>/dev/null | tr -d ' ')
        [[ -z "$process_group" ]] || kill -- "-$process_group" 2>/dev/null || true
        rm -f -- "$pid_file" "$state_file"
        log "ERROR: SMBwatch startup failed -abort"
        exit 1
    fi
    set +m
    log "INFO: started with PID $watch_pid"
)

# STOP
# Stop the service; it stays off until --start or the next boot
stop() {
    if ! systemctl is-active --quiet "$service_name"; then
        # also cancels a pending automatic restart
        systemctl stop "$service_name" 2>/dev/null || true
        log "INFO: SMBwatch is not running"
        return 0
    fi
    systemctl stop "$service_name" || { log "ERROR: cannot stop $service_name -abort"; exit 1; }
    rm -f -- "$state_file"
    log "INFO: $service_name stopped"
}

# STATUS
# Report whether the watcher is running
status() {
    log "INFO: SMBwatch status..."
    if [ -f "$pid_file" ] && is_smbwatch_running "$(cat "$pid_file")"; then
        log "INFO: SMBwatch is RUNNING (PID $(cat "$pid_file"))"
        log "INFO: Watch limit: ${WATCH_LIMIT_GB:-not set} GB per folder"
        if [ -f "$state_file" ]; then
            while IFS= read -r watch_dir; do
                log "INFO: watching $(basename "$watch_dir")"
            done < "$state_file"
        else
            log "INFO: Watching: (unknown, state file missing)"
        fi
    else
        log "INFO: SMBwatch is STOPPED"
    fi
}

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: smbwatch start..."

case "${1:-}" in
    --install)   install_module ;;
    --uninstall)
        echo "This removes the SMBwatch service and WATCH keys from smbstack.env."
        echo "Caution: Do not modify smbstack.env until SMBwatch removal finishes."
        confirm=""
        if ! read -r -p "Confirm SMBwatch removal? [y/N]: " confirm && [[ -z "$confirm" ]]; then
            log "ERROR: SMBwatch removal needs a confirmation -abort"
            exit 1
        fi
        if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
            echo "SMBwatch removal cancelled."
            echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: smbwatch done"
            exit 0
        fi
        uninstall_module
        ;;
    --start)     start ;;
    --daemon)    run_daemon || exit "$?" ;;
    --unit)
        # called by smbsetup.sh --update to refresh the unit
        { write_service && systemctl enable "$service_name"; } \
            || { log "ERROR: cannot update $service_name -abort"; exit 1; }
        ;;
    --stop)      stop ;;
    --status)    status ;;
    *)         log "ERROR: invalid option -abort"; echo "Usage: $(basename "$0") {--install|--uninstall|--start|--stop|--status}"; exit 1 ;;
esac || exit 1

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

echo "$(date '+%Y-%m-%d %H:%M:%S') INFO: smbwatch done"
