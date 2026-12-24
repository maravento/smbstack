#!/bin/bash
# maravento.com
#
################################################################################
#
# smbsetup -- installer for smbstack
# FILE: smbsetup.sh
#
# USAGE:
# COMMAND                            ACTION
# sudo bash smbsetup.sh --install    Fresh install
# sudo bash smbsetup.sh --update     Refresh code and permissions
# sudo bash smbsetup.sh --uninstall  Remove smbstack
# sudo bash smbsetup.sh --status     Report the current state
# sudo bash smbsetup.sh              Interactive menu
#
# LOG: smbsetup.log, in this script's directory
#
################################################################################

set -uo pipefail

# root check
if [ "$(id -u)" != "0" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: This script must be run as root -abort" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# REQUIREMENTS
# ------------------------------------------------------------------------------

prompt_smb_net_iface() {
    choose_lan_interface "${SMBSTACK_IFACE:-}"
    iface_answer="$lan_iface_answer"
    read_lan_ipv4 "$iface_answer"
    if [[ -t 0 && -z "${SMBSTACK_IFACE:-}" ]]; then
        select_setup_lan_settings "$iface_answer" || exit 1
    else
        check_static_lan "$iface_answer" "${lan_cidr_answer%/*}"
    fi
    local iface_cidr iface_only iface_prefix octet1 octet2 octet3 octet4 address_number mask_number network_number
    iface_cidr="$lan_cidr_answer"
    iface_only="${iface_cidr%/*}"
    iface_prefix="${iface_cidr#*/}"
    IFS=. read -r octet1 octet2 octet3 octet4 <<< "$iface_only"
    address_number=$(( (octet1 << 24) + (octet2 << 16) + (octet3 << 8) + octet4 ))
    mask_number=$(( 0xFFFFFFFF ^ ((1 << (32 - iface_prefix)) - 1) ))
    network_number=$(( address_number & mask_number ))
    net_answer="$(( (network_number >> 24) & 255 )).$(( (network_number >> 16) & 255 )).$(( (network_number >> 8) & 255 )).$(( network_number & 255 ))/$iface_prefix"
    info "Samba network: $net_answer ($iface_answer)"
}

check_requirements() {
    local network_command
    for network_command in ip timeout awk python3; do
        command -v "$network_command" >/dev/null 2>&1 \
            || abort "network command '$network_command' missing -abort"
    done
    case "$1" in
        install)
            check_already_installed
            confirm_install_replacements
            check_ipv4_interfaces
            check_internet
            lan_change_requested=false
            check_conflicts "web server" nginx lighttpd caddy
            check_conflicts "SMB server" ksmbd-tools
            check_conflicts "syslog" syslog-ng
            check_port tcp "$default_panel_port" "web interface"
            prompt_smb_net_iface
            return 0
            ;;
        update)
            [ -f "$smbstack_env" ] || abort "smbstack is not installed -abort"
            load_smbstack_env "$smbstack_env" "$env_keys" \
                || abort "cannot read smbstack.env -abort"
            local network_key
            for network_key in SMB_IFACE SERVER_IP; do
                [ -n "${!network_key:-}" ] \
                    || abort "$network_key not set -abort"
            done
            choose_lan_interface "${SMB_IFACE:-}"
            check_static_lan "${SMB_IFACE:-}" "${SERVER_IP:-}"
            local site_port
            if ! grep -q '^SMB_PANEL_PORT=' "$smbstack_env"; then
                SMB_PANEL_PORT="$default_panel_port"
            elif ! valid_port "${SMB_PANEL_PORT:-}"; then
                abort "SMB_PANEL_PORT invalid port -abort"
            fi
            site_port=$(panel_site_port)
            if [ -n "$site_port" ] && [ "$site_port" != "$SMB_PANEL_PORT" ]; then
                check_port tcp "$SMB_PANEL_PORT" "web interface"
            fi
            ;;
    esac
    check_ipv4_interfaces
    local package
    for package in "${apt_deps[@]}"; do
        if ! dpkg-query -W -f='${Status}' "$package" 2>/dev/null \
            | grep -q "ok installed"; then
            check_internet
            break
        fi
    done
}

# prevent overlapping runs
script_lock="/var/lock/$(basename "$0" .sh).lock"
(umask 077; : >> "$script_lock") || {
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: cannot open $(basename "$script_lock") -abort" >&2
    exit 1
}
exec 200>"$script_lock"
if ! flock -n 200; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') ERROR: script $(basename "$0") is already running -abort" >&2
    exit 1
fi

script_dir="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
log_file="${script_dir}/smbsetup.log"
{ > "$log_file"; } 2>/dev/null || true
log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') $1"
    echo "$msg" >> "$log_file" 2>/dev/null || true
    if [[ "$1" == ERROR:* ]]; then echo "$msg" >&2; else echo "$msg"; fi
}
info() { log "INFO: $*"; }
warn() { log "WARNING: $*"; }
err()  { log "ERROR: $*"; }
abort() { err "$*"; exit 1; }

# local_user detection
detect_local_user() {
    local uid_min uid_max
    local user uid best_user="" best_uid=999999

    uid_min=$(awk '/^UID_MIN/{print $2}' /etc/login.defs 2>/dev/null)
    uid_max=$(awk '/^UID_MAX/{print $2}' /etc/login.defs 2>/dev/null)
    uid_min=${uid_min:-1000}
    uid_max=${uid_max:-60000}

    while IFS=: read -r user _ uid _ _ _ shell; do
        [ "$user" = "root" ] && continue
        [ -z "$uid" ] && continue
        [ "$uid" -lt "$uid_min" ] && continue
        [ "$uid" -gt "$uid_max" ] && continue

        case "$shell" in
            */false|*/nologin) continue ;;
        esac

        id -nG "$user" 2>/dev/null | grep -qw sudo || continue

        if [ "$uid" -lt "$best_uid" ]; then
            best_uid="$uid"
            best_user="$user"
        fi
    done </etc/passwd

    [ -n "$best_user" ] || return 1
    echo "$best_user"
}

for dep_cmd in awk grep; do
    command -v "$dep_cmd" >/dev/null 2>&1 || abort "dependency '$dep_cmd' missing -abort"
done
if ! local_user=$(detect_local_user); then
    abort "no local user; create one with sudo access -abort"
fi

# dependencies
# Every package the deployed components need. Installed by install_deps
# in --install and --update.
apt_deps=(python3-yaml curl apache2 apache2-bin apache2-data apache2-doc apache2-utils libapache2-mod-php passwd libc-bin php php-cli logrotate acl openssl cron iproute2 sudo systemd util-linux zip unzip python3 inotify-tools procps coreutils findutils sed grep rsyslog samba samba-common samba-common-bin smbclient winbind cifs-utils diffutils)

# check ipv4 interfaces
list_ifaces() {
    ip -br link show 2>/dev/null | awk '$1 != "lo" {sub(/@.*/, "", $1); printf "%s %s\n", $1, ($2 == "UP") ? "UP" : "DOWN"}'
}

list_ipv4_ifaces() {
    local iface state
    while read -r iface state; do
        [ "$state" = UP ] || continue
        if ip -4 -o addr show dev "$iface" scope global 2>/dev/null \
            | awk '$4 != "" {found=1} END {exit !found}'; then
            printf '%s\n' "$iface"
        fi
    done < <(list_ifaces)
}

check_ipv4_interfaces() {
    local max_attempts=24 attempt=1

    while (( attempt <= max_attempts )); do
        if [ -n "$(list_ipv4_ifaces)" ]; then
            return 0
        fi
        if (( attempt == 1 )); then
            log "INFO: waiting for an interface with IPv4..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    log "ERROR: no interface with IPv4 -abort"
    exit 1
}

# check internet
check_internet() {
    local max_attempts=24 attempt=1

    while (( attempt <= max_attempts )); do
        if getent hosts www.google.com >/dev/null 2>&1; then
            return 0
        fi
        if (( attempt == 1 )); then
            log "INFO: waiting for internet..."
        fi
        attempt=$((attempt + 1))
        sleep 5
    done

    log "ERROR: no internet connection -abort"
    exit 1
}

check_static_lan() {
    case "$(lan_ipv4_condition "$1" "$2")" in
        static) return 0 ;;
        dynamic)
            log "ERROR: [1/2] LAN $1: $2 uses DHCP"
            log "ERROR: [2/2] configure a static LAN IPv4 -abort"
            ;;
        *)
            log "ERROR: [1/2] LAN $1: $2"
            log "ERROR: [2/2] cannot verify persistent static IPv4 -abort"
            ;;
    esac
    exit 1
}

# ------------------------------------------------------------------------------
# VARIABLES
# ------------------------------------------------------------------------------

acl_dir="$script_dir/acl"
conf_dir="$script_dir/conf"
tools_dir="$script_dir/tools"
web_dir="$script_dir/web"
smbstack_www="/var/www/smbstack"
smbstack_web="$smbstack_www/web"
smbstack_etc="/etc/smbstack"
smbstack_tools="$smbstack_etc/tools"
smbstack_acl="$smbstack_etc/acl"
smbstack_env="$smbstack_etc/smbstack.env"

# Panel port written to smbstack.env at install time
default_panel_port=3092

# validation - one variable per thing validated; use directly with =~
UH_UINT='^(0|[1-9][0-9]*)$'
UH_ENTRY_NAME='^[A-Za-z0-9]([A-Za-z0-9 ._-]*[A-Za-z0-9_-])?$'
UH_IPV4='^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])$'
UH_CIDR='^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9][0-9]|[0-9])/(3[0-2]|[12][0-9]|[0-9])$'

# ------------------------------------------------------------------------------
# FUNCTIONS
# ------------------------------------------------------------------------------

install_php_hardening() (
    local conf_dir="${1%/*}/conf.d" target staged
    [ -d "$conf_dir" ] || return 1
    target="$conf_dir/99-project-php-hardening.ini"
    staged=$(mktemp -- "$target.XXXXXXXX") || return 1
    trap 'rm -f -- "$staged"' EXIT
    cat > "$staged" <<'PHP_HARDENING' || return 1
expose_php = Off
display_errors = Off
display_startup_errors = Off
log_errors = On
allow_url_include = Off
enable_dl = Off
session.use_strict_mode = 1
session.use_only_cookies = 1
session.cookie_httponly = 1
session.upload_progress.enabled = 0
file_uploads = Off
upload_max_filesize = 2M
post_max_size = 8M
max_file_uploads = 20
PHP_HARDENING
    [ ! -L "$target" ] || return 1
    if [ -e "$target" ]; then
        [ -f "$target" ] || return 1
        if cmp -s -- "$staged" "$target" && [ "$(stat -c %a -- "$target")" = 644 ]; then
            return 0
        fi
        [ -f "$target.bak" ] || cp -p -- "$target" "$target.bak" || return 1
    fi
    chmod 0644 -- "$staged" && mv -fT -- "$staged" "$target"
)

# UPDATE CHECKS
# Check the files before an update, pause cron and services, and resume them
update_error() {
    if declare -F err >/dev/null; then
        err "$* -abort"
    else
        log "ERROR: $* -abort"
    fi
    exit 1
}

update_reset() {
    update_cron_file="$1"
    update_files=()
    update_jobs=()
    update_services=()
    update_stopped_services=()
    update_daemons=()
    update_copying=0
    update_cron_paused=0
    update_cron_existed=0
    update_cron_already_paused=0
}

update_file() {
    update_files+=("$1" "$2" "$3" "$4")
    case "$2" in *.sh|*.py|*.pl) update_jobs+=("$2") ;; esac
}

update_target() {
    update_files+=("" "$1" "${2:-644}" "${3:-root:root}")
}

update_preflight() {
    command -v python3 >/dev/null 2>&1 || update_error "python3 is required for update checks"
    local check_message
    if check_message=$(python3 - "${update_files[@]}" <<'UPDATE_PY'
import array, errno, fcntl, os, stat, sys, tempfile
items = [sys.argv[i:i + 4] for i in range(1, len(sys.argv), 4)]
space, probes = {}, set()
def fail(message):
    print(message)
    raise SystemExit(1)
def flags(path):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
        try:
            value = array.array('L', [0])
            try:
                fcntl.ioctl(fd, 0x80086601, value, True)
            except OSError as exc:
                if exc.errno not in (errno.ENOTTY, errno.EOPNOTSUPP, errno.EINVAL):
                    raise
            else:
                if value[0] & 0x30:
                    protection = []
                    if value[0] & 0x10:
                        protection.append('immutable')
                    if value[0] & 0x20:
                        protection.append('append-only')
                    fail(os.path.basename(path) + ' is ' + ' and '.join(protection))
        finally:
            os.close(fd)
    except OSError as exc:
        fail(exc.strerror.lower() + ': ' + os.path.basename(path))
for source, target, mode, owner in items:
    if source:
        try:
            st = os.lstat(source)
            if not stat.S_ISREG(st.st_mode):
                fail('source is not a file: ' + os.path.basename(source))
            with open(source, 'rb') as stream:
                stream.read(1)
        except OSError as exc:
            fail('cannot read source: ' + os.path.basename(source))
for source, target, mode, owner in items:
    target = os.path.abspath(target)
    directory = mode.startswith('d')
    try:
        parent = target if directory else os.path.dirname(target)
        if os.path.lexists(target):
            st = os.lstat(target)
            if (directory and not stat.S_ISDIR(st.st_mode)) or (not directory and not stat.S_ISREG(st.st_mode)):
                fail(('dst is not a folder: ' if directory else 'dst is not a file: ') + os.path.basename(target))
            flags(target)
            if not directory:
                fd = os.open(target, os.O_WRONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
                try:
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                finally:
                    os.close(fd)
        while not os.path.exists(parent):
            if os.path.lexists(parent):
                fail('folder is a symbolic link: ' + parent)
            parent = os.path.dirname(parent)
        if not os.path.isdir(parent):
            fail('not a folder: ' + parent)
        current = parent
        while current != '/':
            if os.path.islink(current):
                fail('folder is a symbolic link: ' + current)
            flags(current)
            current = os.path.dirname(current)
        fs = os.statvfs(parent)
        if fs.f_flag & os.ST_RDONLY:
            fail('filesystem is read-only: ' + parent)
        if parent not in probes:
            fd, probe = tempfile.mkstemp(prefix='update-check-', dir=parent)
            try:
                os.write(fd, b'update check\n')
                os.fsync(fd)
            finally:
                os.close(fd)
                os.unlink(probe)
            probes.add(parent)
        device = os.stat(parent).st_dev
        required = os.stat(source).st_size if source else 4096
        needed, available, label = space.get(device, (0, fs.f_bavail * fs.f_frsize, parent))
        space[device] = (needed + required + 4096, available, label)
        if fs.f_favail == 0:
            fail('no free inodes for dst: ' + os.path.basename(target))
    except OSError as exc:
        fail('cannot write dst: ' + os.path.basename(target))
for needed, available, label in space.values():
    if available < needed:
        fail('not enough space to update: ' + label)
UPDATE_PY
    ); then
        :
    else
        update_error "$check_message"
    fi
}

update_backup() {
    [ -f "$1" ] && [ -r "$1" ] || update_error "backup script not readable: $(basename "$1")"
    bash "$1" || update_error "backup failed: $(basename "$1")"
}

update_begin() {
    export UPDATE_CRON_OWNER="$$"
    trap 'update_cleanup "$?"' EXIT
    local disabled="${update_cron_file}.update-disabled"
    [ ! -L "${update_cron_file}.lock" ] || update_error "invalid cron lock: $update_cron_file"
    (umask 077; : >> "${update_cron_file}.lock") || update_error "cannot open cron lock: $update_cron_file"
    exec 203>"${update_cron_file}.lock" || update_error "cannot open cron lock: $update_cron_file"
    flock -n 203 || update_error "cron file is being changed: $(basename "$update_cron_file")"
    if [ -e "$disabled" ] || [ -L "$disabled" ]; then
        [ -f "$disabled" ] && [ ! -L "$disabled" ] || update_error "invalid paused cron: $(basename "$disabled")"
        [ ! -e "$update_cron_file" ] || update_error "both active and paused cron exist: $(basename "$update_cron_file")"
        update_cron_already_paused=1
        update_cron_paused=1
    elif [ -e "$update_cron_file" ]; then
        mv -T -- "$update_cron_file" "$disabled" || update_error "cannot pause cron: $update_cron_file"
        update_cron_existed=1
        update_cron_paused=1
    else
        (umask 077; set -C; : > "$disabled") || update_error "cannot pause cron: $update_cron_file"
        update_cron_paused=1
    fi
    exec 203>&-
}

update_pids() {
    python3 - "$1" <<'UPDATE_PIDS'
import os, sys
wanted = os.path.realpath(sys.argv[1])
for entry in os.scandir('/proc'):
    if not entry.name.isdigit() or int(entry.name) == os.getpid():
        continue
    try:
        with open(entry.path + '/cmdline', 'rb') as stream:
            args = [os.fsdecode(value) for value in stream.read().split(b'\0') if value]
        if args and any(os.path.realpath(value) == wanted for value in args if value.startswith('/')):
            print(entry.name)
    except (OSError, ValueError):
        continue
UPDATE_PIDS
}

update_wait() {
    local script="$1" pids attempt
    for attempt in {1..30}; do
        pids=$(update_pids "$script") || update_error "cannot inspect processes: $(basename "$script")"
        [ -z "$pids" ] && return 0
        sleep 1
    done
    update_error "process still running: $(basename "$script")"
}

update_stop_daemon() {
    local script="$1" pids
    pids=$(update_pids "$script") || update_error "cannot inspect processes: $(basename "$script")"
    if [ -n "$pids" ]; then
        update_daemons+=("$script")
        bash "$script" --stop || update_error "cannot stop daemon: $(basename "$script")"
        update_wait "$script"
    fi
}

update_stop_service() {
    local unit="$1" state load_state
    load_state=$(systemctl show -p LoadState --value "$unit") || update_error "cannot inspect service: $unit"
    [ "$load_state" != not-found ] || return 0
    state=$(systemctl show -p ActiveState --value "$unit") || update_error "cannot inspect service: $unit"
    case "$state" in
        active|reloading|activating|deactivating) update_services+=("$unit") ;;
        inactive|failed) ;;
        *)
            log "ERROR: [1/2] $unit state: $state"
            update_error "[2/2] unexpected service state"
            ;;
    esac
    update_stopped_services+=("$unit")
    systemctl stop "$unit" || update_error "cannot stop service: $unit"
    state=$(systemctl show -p ActiveState --value "$unit") || update_error "cannot inspect stopped: $unit"
    [[ "$state" = inactive || "$state" = failed ]] || {
        log "ERROR: [1/2] $unit state: $state"
        update_error "[2/2] $unit did not stop"
    }
}

update_wait_jobs() {
    local script unit state
    for script in "${update_jobs[@]}"; do
        update_wait "$script"
    done
    for unit in "${update_stopped_services[@]}"; do
        state=$(systemctl show -p ActiveState --value "$unit") || update_error "cannot inspect stopped: $unit"
        [[ "$state" = inactive || "$state" = failed ]] || update_error "service restarted in update: $unit"
    done
}

update_apply() {
    update_preflight
    update_copying=1
    local file_index source target mode owner
    for ((file_index=0; file_index<${#update_files[@]}; file_index+=4)); do
        source="${update_files[file_index]}"
        target="${update_files[file_index+1]}"
        mode="${update_files[file_index+2]}"
        owner="${update_files[file_index+3]}"
        if [[ "$mode" == d* ]]; then
            install -d -m "${mode#d}" -o "${owner%:*}" -g "${owner#*:}" -- "$target" \
                || update_error "cannot prepare directory: $(basename "$target")"
            continue
        fi
        if [ -z "$source" ]; then
            if [ ! -d "$(dirname "$target")" ]; then
                install -d -m 755 -o root -g root -- "$(dirname "$target")" \
                    || update_error "cannot create dir for $(basename "$target")"
            fi
            continue
        fi
        install -D -m "$mode" -o "${owner%:*}" -g "${owner#*:}" -- "$source" "$target" \
            || update_error "cannot replace file: $(basename "$target")"
        cmp -s -- "$source" "$target" || {
            local compared_file
            compared_file=$(basename "$target")
            if (( ${#compared_file} <= 19 )); then
                update_error "src and dst do not match: $compared_file"
            fi
            log "ERROR: [1/2] src and dst: $compared_file"
            update_error "[2/2] src and dst do not match"
        }
        info "updated $(basename "$target")"
    done
}

update_resume() {
    local unit script state
    for unit in "${update_services[@]}"; do
        systemctl start "$unit" || update_error "cannot start service: $unit"
        state=$(systemctl show -p ActiveState --value "$unit") || update_error "cannot inspect started: $unit"
        [ "$state" = active ] || {
            log "ERROR: [1/2] $unit state: $state"
            update_error "[2/2] $unit did not start"
        }
    done
    for script in "${update_daemons[@]}"; do
        bash "$script" --start || update_error "cannot start daemon: $(basename "$script")"
        [ -n "$(update_pids "$script")" ] || update_error "daemon did not start: $(basename "$script")"
    done
}

update_finish() {
    update_resume
    rm -f -- "${update_cron_file}.update-disabled" || update_error "cannot finish cron update: $(basename "$update_cron_file")"
    trap - EXIT
    unset UPDATE_CRON_OWNER
}

update_cleanup() {
    local status="$1" unit script
    trap - EXIT
    if (( update_copying == 0 )); then
        for unit in "${update_services[@]}"; do
            systemctl start "$unit" || warn "cannot resume $unit -alert"
        done
        for script in "${update_daemons[@]}"; do
            bash "$script" --start || warn "cannot resume $(basename "$script") -alert"
        done
        if (( update_cron_paused && ! update_cron_already_paused )); then
            if (( update_cron_existed )); then
                mv -T -- "${update_cron_file}.update-disabled" "$update_cron_file" \
                    || warn "cannot restore paused cron -alert"
            else
                rm -f -- "${update_cron_file}.update-disabled" || warn "cannot clear paused cron -alert"
            fi
        fi
    else
        if rm -f -- "$update_cron_file"; then
            warn "update failed; cron remains disabled -alert"
        else
            warn "cannot keep project cron paused -alert"
        fi
        for unit in "${update_services[@]}"; do
            systemctl stop "$unit" || warn "cannot keep $unit stopped -alert"
        done
        for script in "${update_daemons[@]}"; do
            bash "$script" --stop || warn "cannot keep $(basename "$script") stopped -alert"
        done
    fi
    (( status != 0 )) || status=1
    exit "$status"
}

# CRON FILE
# Publish the complete project schedule after preparing it successfully.
cron_d_write() (
    local cron_file="/etc/cron.d/smbstack"
    local cron_tmp

    [ "$#" -gt 0 ] || return 1
    [ ! -L "${cron_file}.lock" ] || return 1
    (umask 077; : >> "${cron_file}.lock") || return 1
    exec 201>"${cron_file}.lock" || return 1
    flock -x 201 || return 1
    if [ -e "${cron_file}.update-disabled" ] && [ "${UPDATE_CRON_OWNER:-}" != "$$" ]; then
        return 1
    fi
    [ ! -L "$cron_file" ] || return 1
    [ ! -e "$cron_file" ] || [ -f "$cron_file" ] || return 1

    cron_tmp=$(mktemp "${cron_file}.XXXXXX") || return 1
    trap 'rm -f -- "$cron_tmp"' EXIT
    {
        printf '%s\n' '# Managed by the project installer; manual changes are replaced.'
        printf '%s\n' 'SHELL=/bin/bash' 'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
        printf '%s\n' "$@"
    } > "$cron_tmp" || return 1
    chmod 644 "$cron_tmp" && chown root:root "$cron_tmp" || return 1
    mv -fT -- "$cron_tmp" "$cron_file" || return 1
)

smbwatch_configured() {
    grep -q '^WATCH_LIMIT_GB=' "$smbstack_env" && grep -q '^WATCH_EXCLUDE=' "$smbstack_env"
}

prepare_recycle() {
    local share="$1" recycle_dir path watch_dir=''
    [[ "$share" = /* && -d "$share" ]] || return 1
    share=$(realpath -e -- "$share") || return 1
    [[ "$share" != / ]] || return 1

    recycle_dir="$share/.recycle"
    local -a paths=("$recycle_dir" "$recycle_dir/smbguest" "$recycle_dir/www-data")
    if smbwatch_configured; then
        watch_dir="$recycle_dir/smbwatch"
        paths+=("$watch_dir")
    fi
    for path in "${paths[@]}"; do
        [[ ! -L "$path" && ( ! -e "$path" || -d "$path" ) ]] || return 1
    done

    install -d -o www-data -g www-data -m 0755 -- "$recycle_dir" || return 1
    setfacl -m g:sambashare:rwx,m::r-x,d:g:sambashare:rwx,d:m::rwx -- "$recycle_dir" || return 1
    install -d -o smbguest -g sambashare -m 2775 -- "$recycle_dir/smbguest" || return 1
    install -d -o www-data -g www-data -m 0775 -- "$recycle_dir/www-data" || return 1
    setfacl -n -x g:sambashare,d:g:sambashare -- "$recycle_dir/www-data" || return 1
    if [[ -n "$watch_dir" ]]; then
        install -d -o root -g root -m 0755 -- "$watch_dir" || return 1
    fi
}

# PROJECT SCHEDULE
# Publish all tasks defined by this project
register_project_cron() {
    local shared_path="$1"
    # The panel cannot always restamp a recycled file: its date folder counts.
    # Expanded by cron at run time; noon avoids the hour skipped by DST.
    local recycle_days='$(for day_count in {0..7}; do date -d "12:00 $day_count days ago" +\%Y\%m\%d; done | paste -sd "|")'
    local -a project_cron_lines=(
        "@weekly root LC_ALL=C find \"$shared_path/.recycle/\" -depth -mindepth 2 -regextype posix-extended -mtime +6 ! -regex \".*/\.recycle/www-data/($recycle_days)(/.*)?\" -delete >/dev/null 2>&1"
        "@daily root find /var/www/smbstack/.size_cache -name \"*.cache\" -mmin +60 -delete >/dev/null 2>&1"
        "@monthly root $smbstack_tools/smbbk.sh"
        "0 3 * * * root $smbstack_tools/smbreport.sh"
    )
    cron_d_write "${project_cron_lines[@]}"
}

# SERVICES WATCHDOG
# Shared by PyDHCP, Proxymon, SMBStack and UHM, and downloaded from vault.
# --install keeps the one already present; --update replaces it. A failure
# never aborts the installer: the project works without the watchdog.
install_serviceswatch() {
    local watch_url="https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/serviceswatch.sh"
    local watch_tmp watch_code watch_rc=0 watch_ok=0
    if [ "$1" = install ] && [ -f /etc/scr/serviceswatch.sh ] && [ -f /etc/cron.d/serviceswatch ]; then
        info "serviceswatch already installed"
        return 0
    fi
    if watch_tmp=$(mktemp); then
        watch_code=$(retry_cmd "download serviceswatch" curl -fsL --connect-timeout 15 --max-time 60 \
            -w '%{http_code}' -o "$watch_tmp" "$watch_url") || watch_rc=$?
        # Every attempt prints its code: keep the last one
        watch_code="${watch_code: -3}"
        case "${watch_code:-000}" in
            2*) if (( watch_rc == 0 )); then
                    log "SAVED: serviceswatch.sh"
                    if [ "$(head -n 1 "$watch_tmp")" = '#!/bin/bash' ] && bash -n "$watch_tmp" 2>/dev/null \
                        && bash "$watch_tmp" --install; then
                        watch_ok=1
                    fi
                else
                    log "PARTIAL: $watch_url"
                fi ;;
            000) log "TIMEOUT: $watch_url" ;;
            5*) log "BUSY: $watch_code $watch_url" ;;
            404|410) log "BROKEN: $watch_code $watch_url" ;;
            *) log "HTTP_ERROR: $watch_code $watch_url" ;;
        esac
        rm -f -- "$watch_tmp"
    fi
    (( watch_ok )) && return 0
    if [ -f /etc/scr/serviceswatch.sh ]; then
        warn "serviceswatch not updated, old one kept -alert"
    else
        warn "serviceswatch missing; run --update later -alert"
    fi
    return 0
}

retry_cmd() {
    [ "$#" -ge 2 ] || return 2
    local retry_label="$1" retry_attempt retry_status
    shift
    for retry_attempt in 1 2 3; do
        if "$@"; then
            return 0
        else
            retry_status=$?
        fi
        [ "$retry_attempt" -lt 3 ] || return "$retry_status"
        if declare -F log >/dev/null; then
            log "INFO: $retry_label: retry $((retry_attempt + 1))/3" >&2
        else
            printf '%s INFO: %s: retry %s/3\n' \
                "$(date '+%Y-%m-%d %H:%M:%S')" "$retry_label" \
                "$((retry_attempt + 1))" >&2
        fi
        sleep 5
    done
}

# Refresh the package lists once per run, before the first installation
refresh_packages() {
    [ -z "${lists_refreshed:-}" ] || return 0
    lists_refreshed=1
    retry_cmd "update package lists" apt-get -qq update || log "WARNING: cannot update package lists -alert"
}

# conflicting packages
check_conflicts() {
    local role="$1"; shift
    local found=() dep_pkg
    for dep_pkg in "$@"; do
        if dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null | grep -q "ok installed"; then
            found+=("$dep_pkg")
        fi
    done
    if [ "${#found[@]}" -gt 0 ]; then
        for dep_pkg in "${found[@]}"; do
            warn "conflicting $role: $dep_pkg -alert"
        done
        abort "remove them with apt purge -abort"
    fi
}

# port in use
check_port() {
    local proto="$1" port="$2" role="$3" port_listeners
    if ! port_listeners=$(python3 - "${proto,,}" "$port" <<'PY'
import subprocess
import sys

try:
    result = subprocess.run(
        ["ss", "-lnH", f"--{sys.argv[1]}", f"sport = :{sys.argv[2]}"],
        capture_output=True,
        text=True,
    )
except OSError:
    sys.exit(1)
if result.returncode != 0 or result.stderr.strip():
    sys.exit(1)
sys.stdout.write(result.stdout)
PY
    ); then
        err "[1/2] cannot check ${proto^^} port $port"
        abort "[2/2] fix the ss query before installing -abort"
    fi
    if [ -n "$port_listeners" ]; then
        err "[1/2] ${proto^^} port $port in use by another $role"
        abort "[2/2] stop that service before installing -abort"
    fi
}

valid_port() {
    [[ "$1" =~ $UH_UINT ]] && [ "${#1}" -le 5 ] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

# Port of the installed panel site; empty when the site is missing
panel_site_port() {
    sed -nE 's/^[[:space:]]*<VirtualHost[[:space:]]+[^>]*:([0-9]+)>.*/\1/p' \
        /etc/apache2/sites-available/smbweb.conf 2>/dev/null | head -n 1
}

query_port_listeners() {
    local port_error
    port_error=$(ss -lnH "--$1" "sport = :$2" 2>&1 >&3) || return 1
    [[ "$port_error" != *[![:space:]]* ]]
} 3>&1

check_repo() {
    local missing_dir=0 repo_subdir
    for repo_subdir in "$acl_dir" "$conf_dir" "$tools_dir" "$web_dir"; do
        if [ ! -d "$repo_subdir" ] || [ -z "$(ls -A "$repo_subdir" 2>/dev/null)" ]; then
            missing_dir=1
            break
        fi
    done
    if [ "$missing_dir" -eq 1 ]; then
        echo ""
        err "[1/2] repository files not found"
        err "[2/2] clone github.com/maravento/smbstack -abort"
        echo ""
        exit 1
    fi
}
check_repo

# shared folder setup
select_shared_folder() {
    local actual_owner actual_group actual_mode shared_subdir dir_owner dir_group dir_mode
    local shared_file file_owner file_group file_mode
    echo ""
    echo "Shared folder setup"
    echo "-------------------"
    while true; do
        IFS= read -r -p "Enter shared folder name [shared]: " folder_answer
        folder_answer="${folder_answer:-shared}"
        if ! (
            LC_ALL=C
            [[ "$folder_answer" =~ $UH_ENTRY_NAME ]] \
                && (( ${#folder_answer} <= 255 ))
        ); then
            info "invalid name: A-Z a-z 0-9 space ._- max 255 -retry"
            folder_answer=""
        else
            break
        fi
    done
    share_dir="/home/$local_user/$folder_answer"
    setfacl -m u:www-data:--x "/home/$local_user" \
        || warn "cannot set ACL on $(basename "/home/$local_user") -alert"
    setfacl -m u:smbguest:--x "/home/$local_user" \
        || warn "cannot set ACL on $(basename "/home/$local_user") -alert"

    if [ -d "$share_dir" ]; then
        echo "Shared folder already exists: $share_dir"
        echo "Checking its permissions; existing files are kept."
        actual_owner=$(stat -c "%U" "$share_dir")
        actual_group=$(stat -c "%G" "$share_dir")
        actual_mode=$(stat -c "%a" "$share_dir")

        if [ "$actual_owner" != "$local_user" ] || [ "$actual_group" != "sambashare" ]; then
            chown "$local_user":sambashare "$share_dir" \
                || warn "cannot set owner and group: $(basename "$share_dir") -alert"
        fi

        if [ "$actual_mode" != "755" ]; then
            chmod 755 "$share_dir" \
                || warn "cannot set permissions on $(basename "$share_dir") -alert"
        fi

        while IFS= read -r -d '' shared_subdir; do
            dir_owner=$(stat -c "%U" "$shared_subdir")
            dir_group=$(stat -c "%G" "$shared_subdir")
            dir_mode=$(stat -c "%a" "$shared_subdir")
            if [ "$dir_owner" != "$local_user" ] || [ "$dir_group" != "sambashare" ]; then
                chown "$local_user":sambashare "$shared_subdir" \
                    || warn "cannot set owner and group: $(basename "$shared_subdir") -alert"
            fi
            if [ "$dir_mode" != "2775" ]; then
                chmod 2775 "$shared_subdir" \
                    || warn "cannot set permissions on $(basename "$shared_subdir") -alert"
            fi
        done < <(find "$share_dir" -mindepth 1 -path "$share_dir/.recycle" -prune -o -type d -print0)

        while IFS= read -r -d '' shared_file; do
            file_owner=$(stat -c "%U" "$shared_file")
            file_group=$(stat -c "%G" "$shared_file")
            file_mode=$(stat -c "%a" "$shared_file")
            if [ "$file_owner" != "$local_user" ] || [ "$file_group" != "sambashare" ]; then
                chown "$local_user":sambashare "$shared_file" \
                    || warn "cannot set owner and group: $(basename "$shared_file") -alert"
            fi
            if [ "$file_mode" != "664" ]; then
                chmod 664 "$shared_file" \
                    || warn "cannot set permissions on $(basename "$shared_file") -alert"
            fi
        done < <(find "$share_dir" -mindepth 1 -path "$share_dir/.recycle" -prune -o -type f -print0)

        if ! getfacl "$share_dir" 2>/dev/null | grep -q "user:www-data:r-x"; then
            setfacl -m u:www-data:r-x "$share_dir" \
                || warn "cannot set ACL on $(basename "$share_dir") -alert"
        fi
        # root ACL: mask r-x (blocks group write on root), default mask rwx (allows group write in subdirs)
        setfacl -m mask::r-x "$share_dir" \
            || warn "cannot set ACL on $(basename "$share_dir") -alert"
        setfacl -d -m g:sambashare:rwx "$share_dir" \
            || warn "cannot set ACL on $(basename "$share_dir") -alert"
        setfacl -d -m mask::rwx "$share_dir" \
            || warn "cannot set ACL on $(basename "$share_dir") -alert"
    else
        sudo -u "$local_user" mkdir -p "$share_dir"
        chmod 755 "$share_dir" \
            || warn "cannot set permissions on $(basename "$share_dir") -alert"
        chown "$local_user":sambashare "$share_dir" \
            || warn "cannot set owner and group: $(basename "$share_dir") -alert"
        sudo -u "$local_user" mkdir -p "$share_dir/DEMO"
        sudo -u "$local_user" bash -c "echo 'this is a demo file' > '$share_dir/DEMO/demo.txt'"
        while IFS= read -r -d '' shared_subdir; do
            if chown "$local_user":sambashare "$shared_subdir"; then
                chmod 2775 "$shared_subdir" \
                    || warn "cannot set permissions on $(basename "$shared_subdir") -alert"
            else
                warn "cannot set owner and group: $(basename "$shared_subdir") -alert"
            fi
        done < <(find "$share_dir" -mindepth 1 -type d -print0)
        while IFS= read -r -d '' shared_file; do
            if chown "$local_user":sambashare "$shared_file"; then
                chmod 664 "$shared_file" \
                    || warn "cannot set permissions on $(basename "$shared_file") -alert"
            else
                warn "cannot set owner and group: $(basename "$shared_file") -alert"
            fi
        done < <(find "$share_dir" -mindepth 1 -type f -print0)
        setfacl -m u:www-data:r-x "$share_dir" \
            || warn "cannot set ACL on $(basename "$share_dir") -alert"
        setfacl -m mask::r-x "$share_dir" \
            || warn "cannot set ACL on $(basename "$share_dir") -alert"
        setfacl -d -m g:sambashare:rwx "$share_dir" \
            || warn "cannot set ACL on $(basename "$share_dir") -alert"
        setfacl -d -m mask::rwx "$share_dir" \
            || warn "cannot set ACL on $(basename "$share_dir") -alert"
    fi
    # recycle bin
    # Each channel is precreated and owned by its own writer, so no SMB
    # client needs write access on .recycle itself. The direct mask blocks
    # group write there; the default mask keeps it inside each channel.
    local recycle_path
    for recycle_path in "$share_dir/.recycle" \
        "$share_dir/.recycle/smbguest" "$share_dir/.recycle/www-data"; do
        [ ! -L "$recycle_path" ] \
            || abort "$(basename "$recycle_path") is a symbolic link -abort"
    done
    mkdir -p "$share_dir/.recycle"
    chown www-data:www-data "$share_dir/.recycle" \
        || warn "cannot set owner and group: $(basename "$share_dir/.recycle") -alert"
    chmod 755 "$share_dir/.recycle" \
        || warn "cannot set permissions on $(basename "$share_dir/.recycle") -alert"
    install -d -o smbguest -g sambashare -m 2775 "$share_dir/.recycle/smbguest"
    install -d -o www-data -g www-data -m 775 "$share_dir/.recycle/www-data"
    setfacl -m g:sambashare:rwx "$share_dir/.recycle" \
        || warn "cannot set ACL on $(basename "$share_dir/.recycle") -alert"
    setfacl -d -m g:sambashare:rwx "$share_dir/.recycle" \
        || warn "cannot set ACL on $(basename "$share_dir/.recycle") -alert"
    setfacl -m mask::r-x "$share_dir/.recycle" \
        || warn "cannot set ACL on $(basename "$share_dir/.recycle") -alert"
    setfacl -d -m mask::rwx "$share_dir/.recycle" \
        || warn "cannot set ACL on $(basename "$share_dir/.recycle") -alert"
    setfacl -R -x g:sambashare "$share_dir/.recycle/www-data" \
        || warn "cannot set ACL on $(basename "$share_dir/.recycle/www-data") -alert"
    setfacl -R -d -x g:sambashare "$share_dir/.recycle/www-data" \
        || warn "cannot set ACL on $(basename "$share_dir/.recycle/www-data") -alert"

    echo "Shared folder: $share_dir"
    echo ""
}

# SCRIPT DEPENDENCIES
# Install the missing packages from the given list and verify each one
install_script_deps() {
    local dep_pkg install_status=0
    local -a missing_pkgs=()
    for dep_pkg in "$@"; do
        if [ "$(dpkg-query -W -f='${db:Status-Status}' "$dep_pkg" 2>/dev/null)" != installed ]; then
            missing_pkgs+=("$dep_pkg")
        fi
    done
    (( ${#missing_pkgs[@]} == 0 )) && return 0

    check_ipv4_interfaces || return 1
    check_internet || return 1
    refresh_packages
    retry_cmd "install packages" env DEBIAN_FRONTEND=noninteractive \
        apt-get install -y "${missing_pkgs[@]}" || install_status=1

    for dep_pkg in "${missing_pkgs[@]}"; do
        if [ "$(dpkg-query -W -f='${db:Status-Status}' "$dep_pkg" 2>/dev/null)" != installed ]; then
            log "WARNING: package $dep_pkg still missing -alert"
            install_status=1
        fi
    done
    (( install_status == 0 )) || return 1
    for dep_pkg in "${missing_pkgs[@]}"; do
        log "INFO: installed $dep_pkg"
    done
}

# DEPENDENCIES
# Install the missing packages from the given list, or all on update
install_deps() {
    local dep_pkg missing_pkgs=()
    (( $# > 0 )) || set -- "${apt_deps[@]}"
    for dep_pkg in "$@"; do
        [[ "$(dpkg-query -W -f='${Status}' "$dep_pkg" 2>/dev/null)" == *"ok installed"* ]] || missing_pkgs+=("$dep_pkg")
    done
    (( ${#missing_pkgs[@]} == 0 )) && return 0
    check_ipv4_interfaces
    check_internet
    refresh_packages
    retry_cmd "install packages" env DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing_pkgs[@]}" || abort "package installation failed -abort"
    for dep_pkg in "${missing_pkgs[@]}"; do
        log "INFO: installed $dep_pkg"
    done
}

# LAN SELECTION
# Select an existing interface and one of its configured IPv4 addresses
choose_lan_interface() {
    local preset_iface="${1:-}"
    local iface_name iface_choice iface_index iface_state
    local -a lan_candidates=()
    while IFS= read -r iface_name; do
        lan_candidates+=("$iface_name")
    done < <(list_ipv4_ifaces)
    if [ -n "$preset_iface" ]; then
        for iface_name in "${lan_candidates[@]}"; do
            if [ "$preset_iface" = "$iface_name" ]; then
                lan_iface_answer="$preset_iface"
                return 0
            fi
        done
        log "ERROR: LAN must be an active interface with IPv4 -abort"
        exit 1
    fi
    (( ${#lan_candidates[@]} > 0 )) || {
        log "ERROR: no LAN interface available -abort"
        exit 1
    }
    echo ""
    echo "==== Available LAN Interfaces ===="
    for iface_index in "${!lan_candidates[@]}"; do
        iface_name="${lan_candidates[$iface_index]}"
        iface_state=$(ip -br link show "$iface_name" | awk '{print $2}')
        printf ' [%d] %s (%s)\n' "$((iface_index + 1))" "$iface_name" "$iface_state"
        describe_lan_ipv4 "$iface_name"
    done
    while true; do
        read -r -p "Select LAN Interface [1-${#lan_candidates[@]}]: " iface_choice || {
            log "ERROR: cannot read LAN interface selection -abort"
            exit 1
        }
        echo ""
        if [[ "$iface_choice" =~ $UH_UINT ]] && [ "${#iface_choice}" -le 5 ] \
           && [ "$iface_choice" -ge 1 ] && [ "$iface_choice" -le "${#lan_candidates[@]}" ]; then
            lan_iface_answer="${lan_candidates[$((iface_choice - 1))]}"
            return 0
        fi
        log "INFO: invalid LAN interface selection -retry"
    done
}

# check persistent static IPv4
static_ipv4_query() {
    LC_ALL=C PAGER=cat SYSTEMD_PAGER=cat timeout -k 1s 3s "$@" </dev/null 2>/dev/null
}

keyfile_has_ipv4() {
    local file="$1" uuid="$2" cidr="$3"
    local line section='' saved_uuid='' method='' value key found=1
    [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            \[*\]) section="$line" ;;
            *=*)
                key="${line%%=*}"
                value="${line#*=}"
                case "$section:$key" in
                    '[connection]:uuid') saved_uuid="$value" ;;
                    '[ipv4]:method') method="$value" ;;
                    '[ipv4]:address'*)
                        if [[ "$key" =~ ^address[0-9]+$ && "${value%%,*}" == "$cidr" ]]; then
                            found=0
                        fi
                        ;;
                esac
                ;;
        esac
    done < "$file"
    [[ "$saved_uuid" == "$uuid" && ( "$method" == manual || "$method" == auto ) ]] &&
        return "$found"
    return 1
}

netplan_has_ipv4() (
    local id="$1" cidr="$2" uuid="${3:-}"
    local kind path entries key value runtime netplan_root dir profile_uuid
    local -a root_args=()
    [[ "$id" =~ ^[[:alnum:]_.-]+$ ]] || return 1
    id=${id//./\\.}
    for runtime in /run/netplan/*.yaml; do
        [[ -e "$runtime" || -L "$runtime" ]] || continue
        [[ -n "$uuid" ]] || return 1
        netplan_root=$(mktemp -d /tmp/static-ipv4.XXXXXXXX) || return 1
        trap 'rm -rf -- "$netplan_root"' EXIT
        for dir in /etc /lib /usr/lib; do
            [[ -d "$dir/netplan" ]] || continue
            mkdir -p -- "$netplan_root$dir" || return 1
            ln -s -- "$dir/netplan" "$netplan_root$dir/netplan" || return 1
        done
        root_args=(--root-dir "$netplan_root")
        break
    done
    for kind in ethernets wifis bridges bonds vlans; do
        path="$kind.$id"
        if [[ -n "$uuid" ]]; then
            profile_uuid=$(static_ipv4_query netplan get "${root_args[@]}" "$path.networkmanager.uuid") || continue
            profile_uuid=${profile_uuid//\"/}
            [[ "$profile_uuid" == null || -z "$profile_uuid" || "$profile_uuid" == "$uuid" ]] || continue
        fi
        entries=$(static_ipv4_query netplan get "${root_args[@]}" "$path.addresses") || entries=
        while read -r key value; do
            if [[ "$key" == - && "${value//\"/}" == "$cidr" ]]; then
                return 0
            fi
        done <<< "$entries"

        [[ -n "$uuid" && "$profile_uuid" == "$uuid" ]] || continue
        entries=$(static_ipv4_query netplan get "${root_args[@]}" "$path.networkmanager.passthrough") || continue
        while read -r key value; do
            value="${value//\"/}"
            if [[ "$key" =~ ^ipv4[.]address[0-9]+:$ && "${value%%,*}" == "$cidr" ]]; then
                return 0
            fi
        done <<< "$entries"
    done
    return 1
)

netplan_profile_id() {
    local LC_ALL=C
    local file="$1" uuid="$2" ssid encoded='' char escaped index
    ssid=$(static_ipv4_query nmcli --escape no -g 802-11-wireless.ssid connection show uuid "$uuid") || ssid=
    for (( index=0; index<${#ssid}; index++ )); do
        char=${ssid:index:1}
        if [[ "$char" =~ [a-zA-Z0-9._~-] || "$char" > $'\177' ]]; then
            encoded+="$char"
        else
            printf -v escaped '%%%02X' "'$char"
            encoded+="$escaped"
        fi
    done
    if [[ -n "$encoded" ]]; then
        file=${file%"-$encoded"}
    fi
    printf '%s' "$file"
}

has_persistent_ipv4() {
    local iface="$1" cidr="$2" uuid addresses profiles key file status
    uuid=$(static_ipv4_query nmcli -g GENERAL.CON-UUID device show "$iface") || uuid=
    if [[ -n "$uuid" && "$uuid" != -- ]]; then
        addresses=$(static_ipv4_query nmcli -g ipv4.addresses connection show uuid "$uuid") || return 1
        [[ ",${addresses// /}," == *",$cidr,"* ]] || return 1

        profiles=$(static_ipv4_query nmcli -t --escape no -f UUID,FILENAME connection show) || return 1
        while IFS=: read -r key file; do
            [[ "$key" == "$uuid" ]] || continue
            case "$file" in
                /etc/NetworkManager/system-connections/*)
                    keyfile_has_ipv4 "$file" "$uuid" "$cidr"
                    return "$?"
                    ;;
                /run/NetworkManager/system-connections/netplan-*.nmconnection)
                    file="${file##*/netplan-}"
                    file=$(netplan_profile_id "${file%.nmconnection}" "$uuid")
                    netplan_has_ipv4 "$file" "$cidr" "$uuid"
                    return "$?"
                    ;;
            esac
        done <<< "$profiles"
        return 1
    fi

    status=$(static_ipv4_query networkctl --no-pager status "$iface") || return 1
    while read -r key file; do
        if [[ "$key $file" =~ ^Network\ File:\ /run/systemd/network/10-netplan-(.+)[.]network$ ]]; then
            netplan_has_ipv4 "${BASH_REMATCH[1]}" "$cidr"
            return "$?"
        fi
    done <<< "$status"
    setup_networkd_has_ipv4 "$iface" "$cidr"
}

lan_ipv4_condition() {
    local iface="$1" address="$2" addresses cidr flags
    if addresses=$(static_ipv4_query ip -4 -o addr show dev "$iface" scope global); then
        while read -r _ _ _ cidr flags; do
            [[ "${cidr%/*}" == "$address" && "$cidr" == */* ]] || continue
            if [[ " $flags " == *" dynamic "* ]]; then
                printf 'dynamic'
                return 0
            fi
            if has_persistent_ipv4 "$iface" "$cidr"; then
                printf 'static'
                return 0
            fi
            break
        done <<< "$addresses"
    fi
    printf 'unverified'
}

describe_lan_ipv4() {
    local cidr
    while read -r cidr; do
        printf '      %s (%s)\n' "$cidr" \
            "$(lan_ipv4_condition "$1" "${cidr%/*}")"
    done < <(ip -4 -o addr show dev "$1" scope global | awk '{print $4}')
}

# Prepare the selected LAN before deployment.
setup_ipv4_number() {
    local octet1 octet2 octet3 octet4
    IFS=. read -r octet1 octet2 octet3 octet4 <<< "$1"
    printf '%u\n' "$(( (octet1 << 24) | (octet2 << 16) | (octet3 << 8) | octet4 ))"
}

setup_lan_mask() {
    local mask=$(( (0xffffffff << (32 - $1)) & 0xffffffff ))
    printf '%d.%d.%d.%d\n' "$((mask >> 24))" "$((mask >> 16 & 255))" \
        "$((mask >> 8 & 255))" "$((mask & 255))"
}

setup_lan_prefix() {
    local mask="$1" prefix
    [[ "$mask" =~ $UH_IPV4 ]] || return 1
    for ((prefix=0; prefix<=30; prefix++)); do
        if [[ "$(setup_lan_mask "$prefix")" == "$mask" ]]; then
            printf '%s\n' "$prefix"
            return 0
        fi
    done
    return 1
}

setup_lan_host() {
    local address="$1" cidr="$2" ip network mask
    [[ "$address" =~ $UH_IPV4 ]] || return 1
    ip=$(setup_ipv4_number "$address")
    network=$(setup_ipv4_number "${cidr%/*}")
    mask=$(( (0xffffffff << (32 - ${cidr#*/})) & 0xffffffff ))
    (( (ip & mask) == (network & mask) && (ip & ~mask) != 0 &&
       (ip & ~mask) != (0xffffffff ^ mask) ))
}

setup_lan_default_route() {
    local iface="$1" routes
    routes=$(static_ipv4_query ip -4 -o route show default dev "$iface") || return 1
    [[ "$routes" != *$'\n'* ]] || return 1
    lan_gateway=''
    lan_metric=''
    if [[ -n "$routes" ]]; then
        [[ "$routes" =~ [[:space:]]via[[:space:]]([^[:space:]]+) ]] || return 1
        lan_gateway="${BASH_REMATCH[1]}"
        [[ "$lan_gateway" =~ $UH_IPV4 ]] || return 1
        if [[ "$routes" =~ [[:space:]]metric[[:space:]]([0-9]+) ]]; then
            lan_metric="${BASH_REMATCH[1]}"
        else
            lan_metric=0
        fi
    fi
}

select_setup_lan_settings() {
    local iface="$1" condition mask address prefix answer
    local lan_gateway lan_metric
    lan_original_cidr="$lan_cidr_answer"
    condition=$(lan_ipv4_condition "$iface" "${lan_original_cidr%/*}")
    mask=$(setup_lan_mask "${lan_original_cidr#*/}")
    setup_lan_default_route "$iface" || abort "cannot identify the LAN default route -abort"
    case "$condition" in
        static)
            printf 'LAN %s: IPv4 %s, mask %s, gateway %s\n' \
                "$iface" "${lan_original_cidr%/*}" "$mask" "${lan_gateway:-none}"
            if (( ${lan_original_cidr#*/} < 31 )) &&
                setup_lan_host "${lan_original_cidr%/*}" "$lan_original_cidr"; then
                while true; do
                    read -r -p 'Keep the LAN IPv4 settings? [Y/n]: ' answer \
                        || abort "cannot read LAN confirmation -abort"
                    case "$answer" in
                        ''|y|Y) return 0 ;;
                        n|N) break ;;
                        *) info "answer y or n -retry" ;;
                    esac
                done
            fi
            ;;
        dynamic) ;;
        *) abort "cannot verify current LAN IPv4 -abort" ;;
    esac
    while true; do
        read -r -p 'Enter static LAN IPv4: ' address || abort "cannot read LAN IPv4 -abort"
        read -r -p "Enter LAN netmask [$mask]: " answer || abort "cannot read LAN mask -abort"
        prefix=$(setup_lan_prefix "${answer:-$mask}") || prefix=
        if [[ -n "$prefix" ]] && setup_lan_host "$address" "$address/$prefix"; then
            lan_cidr_answer="$address/$prefix"
            lan_change_requested=true
            return 0
        fi
        info "invalid LAN IPv4 or netmask -retry"
    done
}

setup_lan_origin() {
    local iface="$1" status file kind id definition match mac expected_mac
    lan_backend=''
    lan_uuid=$(static_ipv4_query nmcli -g GENERAL.CON-UUID device show "$iface") || lan_uuid=
    if [[ -n "$lan_uuid" && "$lan_uuid" != -- ]]; then
        status=$(static_ipv4_query nmcli -g GENERAL.STATE device show "$iface") || return 1
        [[ "$status" == '100 (connected)' ]] || return 1
        file=$(static_ipv4_query nmcli -t --escape no -f UUID,FILENAME connection show |
            awk -v uuid="$lan_uuid" 'index($0, uuid ":") == 1 {print substr($0, length(uuid) + 2)}') || return 1
        case "$file" in
            /etc/NetworkManager/system-connections/*)
                [[ -f "$file" && ! -L "$file" ]] || return 1
                match=$(static_ipv4_query nmcli -g connection.interface-name connection show uuid "$lan_uuid") || return 1
                [[ "$match" == "$iface" ]] || return 1
                lan_backend=nm
                lan_origin="$file"
                return 0
                ;;
            /run/NetworkManager/system-connections/netplan-*.nmconnection)
                lan_backend=netplan-nm
                id="${file##*/netplan-}"
                id=$(netplan_profile_id "${id%.nmconnection}" "$lan_uuid")
                ;;
            *) return 1 ;;
        esac
    else
        status=$(static_ipv4_query networkctl --no-pager status "$iface") || return 1
        file=$(awk '/^[[:space:]]*Network File: / {print $3}' <<< "$status")
        case "$file" in
            /run/systemd/network/10-netplan-*.network)
                lan_backend=netplan-networkd
                id="${file##*/10-netplan-}"
                id="${id%.network}"
                ;;
            /etc/systemd/network/*.network)
                setup_networkd_file "$iface" "$file" || return 1
                lan_backend=networkd
                lan_origin="$file"
                return 0
                ;;
            *) return 1 ;;
        esac
    fi

    [[ "$id" =~ ^[[:alnum:]_.-]+$ ]] || return 1
    id=${id//./\\.}
    for kind in ethernets wifis bridges bonds vlans; do
        definition=$(static_ipv4_query netplan get "$kind.$id") || return 1
        [[ -n "$definition" && "$definition" != null ]] || continue
        match=$(static_ipv4_query netplan get "$kind.$id.match") || return 1
        if [[ -z "$match" || "$match" == null || "$match" == '{}' ]]; then
            [[ "$id" == "${iface//./\\.}" ]] || return 1
        else
            expected_mac=$(static_ipv4_query netplan get "$kind.$id.match.macaddress") || return 1
            expected_mac=${expected_mac//\"/}
            mac=$(static_ipv4_query ip -br link show "$iface" | awk '{print $3}') || return 1
            match=$(static_ipv4_query netplan get "$kind.$id.match.name") || return 1
            match=${match//\"/}
            [[ "$match" == "$iface" || ( -n "$mac" && "${expected_mac,,}" == "${mac,,}" ) ]] || return 1
        fi
        lan_origin="$kind.$id"
        return 0
    done
    return 1
}

setup_lan_reload() {
    local iface="$1"
    case "$lan_backend" in
        netplan-*) timeout -k 2s 20s netplan generate || return 1 ;;
    esac
    case "$lan_backend" in
        nm|netplan-nm)
            timeout -k 2s 20s nmcli connection reload &&
                timeout -k 2s 20s nmcli --wait 15 connection up uuid "$lan_uuid" ifname "$iface"
            ;;
        networkd|netplan-networkd)
            timeout -k 2s 20s networkctl reload &&
                timeout -k 2s 20s networkctl reconfigure "$iface"
            ;;
    esac
}

setup_lan_stage_netplan() {
    local stage="$1" old="$2" new="$3"
    local dir file raw key value gateway existing_routes address_list= dns_csv
    for file in /run/netplan/*.yaml; do
        [[ ! -e "$file" && ! -L "$file" ]] || return 1
    done
    mkdir -p "$stage/etc/netplan" || return 1
    for file in /etc/netplan/*.yaml; do
        [[ -e "$file" || -L "$file" ]] || continue
        [[ -f "$file" && ! -L "$file" ]] || return 1
        cp -p -- "$file" "$stage/etc/netplan/" || return 1
    done
    for dir in /lib /usr/lib; do
        [[ -d "$dir/netplan" ]] || continue
        mkdir -p "$stage$dir/netplan" || return 1
        for file in "$dir/netplan/"*.yaml; do
            [[ -f "$file" ]] || continue
            cp -- "$file" "$stage$dir/netplan/" || return 1
        done
    done
    raw=$(static_ipv4_query netplan get "$lan_origin.networkmanager.passthrough") || return 1
    if [[ "$raw" =~ (^|$'\n')ipv4\.(address[0-9]+|method|gateway|route[0-9]+): ]]; then
        return 1
    fi
    raw=$(static_ipv4_query netplan get "$lan_origin.addresses") || return 1
    if [[ "$raw" != null && -n "$raw" && "$raw" != '[]' ]]; then
        while read -r key value; do
            value=${value//\"/}
            [[ "$key" == - && "$value" =~ ^[0-9a-fA-F.:]+/[0-9]+$ ]] || return 1
            [[ "$value" == "$old" || "$value" == "$new" ]] || address_list+="$value, "
        done <<< "$raw"
        timeout -k 1s 8s netplan set --root-dir "$stage" "$lan_origin.addresses=null" || return 1
    fi
    timeout -k 1s 8s netplan set --root-dir "$stage" "$lan_origin.addresses=[$address_list$new]" &&
        timeout -k 1s 8s netplan set --root-dir "$stage" "$lan_origin.dhcp4=false" || return 1

    if [[ -n "$lan_gateway" ]]; then
        gateway=$(static_ipv4_query netplan get "$lan_origin.gateway4") || return 1
        gateway=${gateway//\"/}
        existing_routes=$(static_ipv4_query netplan get "$lan_origin.routes") || return 1
        if [[ "$gateway" != null && -n "$gateway" ]]; then
            if [[ "$gateway" != "$lan_gateway" ]]; then
                timeout -k 1s 8s netplan set --root-dir "$stage" "$lan_origin.gateway4=$lan_gateway" || return 1
            fi
        elif grep -Eq '(to: (-?default|0\.0\.0\.0/0)|^- to: ("default"|"0\.0\.0\.0/0"))$' <<< "$existing_routes"; then
            [[ "$lan_gateway" == "$lan_previous_gateway" ]] || return 1
        else
            timeout -k 1s 8s netplan set --root-dir "$stage" \
                "$lan_origin.routes=[{to: default, via: $lan_gateway, metric: $lan_metric}]" || return 1
        fi
    fi
    if (( ${#lan_dns[@]} )); then
        printf -v dns_csv '%s, ' "${lan_dns[@]}"
        timeout -k 1s 8s netplan set --root-dir "$stage" \
            "$lan_origin.nameservers.addresses=[${dns_csv%, }]" || return 1
    fi
}

setup_lan_is_active() {
    [[ "$(static_ipv4_query ip -br link show "$1" | awk '{print $2}')" == UP ]] &&
        static_ipv4_query ip -4 -o addr show dev "$1" scope global |
        awk -v address="$2" '$4 == address {found=1} END {exit !found}'
}

apply_setup_lan() (
    local iface="$1" old="$2" new="$3" temp file base current addresses address dns_raw
    local lan_backend lan_origin lan_uuid lan_gateway lan_metric lan_previous_gateway
    local committed=false changed=false mode old_condition
    local -a modified=() lan_dns=() options=()
    setup_lan_is_active "$iface" "$old" || abort "LAN settings changed during setup -abort"
    old_condition=$(lan_ipv4_condition "$iface" "${old%/*}")
    [[ "$old_condition" == static || "$old_condition" == dynamic ]] \
        || abort "cannot verify current LAN IPv4 -abort"
    setup_lan_origin "$iface" || abort "cannot identify a supported LAN configuration -abort"
    setup_lan_default_route "$iface" || abort "cannot identify the LAN default route -abort"
    lan_previous_gateway="$lan_gateway"
    if [[ -n "$lan_gateway" ]]; then
        while [[ "$lan_gateway" == "${new%/*}" ]] || ! setup_lan_host "$lan_gateway" "$new"; do
            read -r -p 'Enter LAN gateway for the new subnet: ' lan_gateway \
                || abort "cannot read LAN gateway -abort"
        done
    fi
    if [[ "$lan_backend" == *nm ]]; then
        dns_raw=$(static_ipv4_query nmcli -g IP4.DNS device show "$iface") || dns_raw=
    else
        dns_raw=$(static_ipv4_query resolvectl dns "$iface") || dns_raw=
        dns_raw=${dns_raw#*:}
    fi
    for address in $dns_raw; do
        if [[ "$address" =~ $UH_IPV4 ]]; then
            lan_dns+=("$address")
        fi
    done
    if [[ -n "$lan_gateway" ]] && (( ${#lan_dns[@]} == 0 )); then
        while true; do
            read -r -p 'Enter LAN DNS IPv4 [keep system resolver]: ' address \
                || abort "cannot read LAN DNS -abort"
            [[ -n "$address" ]] || break
            if [[ "$address" =~ $UH_IPV4 ]]; then
                lan_dns+=("$address")
                break
            fi
            info "invalid DNS IPv4 -retry"
        done
    fi
    current=$(static_ipv4_query ip -4 -o addr show scope global) || abort "cannot read IPv4 addresses -abort"
    if awk -v iface="$iface" -v address="${new%/*}" \
        '{split($4, ip, "/")} $2 != iface && ip[1] == address {found=1} END {exit !found}' <<< "$current"; then
        abort "requested IPv4 is active on another interface -abort"
    fi

    temp=$(mktemp -d /tmp/smbstack-lan.XXXXXXXX) || abort "cannot stage LAN configuration -abort"
    restore_setup_lan() {
        local status=$? target attempt restore_ok=true
        trap - EXIT
        trap '' HUP INT TERM
        if "$changed" && ! "$committed"; then
            for target in "${modified[@]}"; do
                base="${target##*/}"
                if [[ -f "$temp/before/$base" ]]; then
                    cp -p -- "$temp/before/$base" "$target" || restore_ok=false
                else
                    rm -f -- "$target" || restore_ok=false
                fi
            done
            if setup_lan_reload "$iface" >/dev/null; then
                for (( attempt=1; attempt<=12; attempt++ )); do
                    if setup_lan_is_active "$iface" "$old" &&
                        [[ "$(lan_ipv4_condition "$iface" "${old%/*}")" == "$old_condition" ]]; then
                        break
                    fi
                    sleep 1
                done
                (( attempt <= 12 )) || restore_ok=false
            else
                restore_ok=false
            fi
            if "$restore_ok"; then
                info "previous LAN configuration restored -fixed"
            else
                err "[1/2] cannot restore LAN configuration"
                err "[2/2] backup at $temp -abort"
                exit 1
            fi
        fi
        rm -rf -- "$temp"
        exit "$status"
    }
    trap restore_setup_lan EXIT
    trap 'exit 1' HUP INT TERM
    mkdir "$temp/before" || abort "cannot prepare LAN backup -abort"

    if [[ "$lan_backend" == nm ]]; then
        cp -p -- "$lan_origin" "$temp/before/" || abort "cannot back up LAN profile -abort"
        addresses=$(static_ipv4_query nmcli -g ipv4.addresses connection show uuid "$lan_uuid") \
            || abort "cannot read LAN profile addresses -abort"
        addresses=${addresses// /}
        local -a profile_addresses=()
        IFS=, read -r -a profile_addresses <<< "$addresses"
        addresses="$new"
        for address in "${profile_addresses[@]}"; do
            [[ -z "$address" || "$address" == "$old" || "$address" == "$new" ]] || addresses+=",$address"
        done
        options=(ipv4.method manual ipv4.addresses "$addresses")
        if [[ -n "$lan_gateway" ]]; then
            options+=(ipv4.gateway "$lan_gateway" ipv4.route-metric "$lan_metric")
        fi
        for address in "${lan_dns[@]}"; do options+=(+ipv4.dns "$address"); done
        timeout -k 2s 20s nmcli --offline connection modify "${options[@]}" \
            < "$lan_origin" > "$temp/staged-profile" || abort "cannot stage the LAN profile -abort"
        keyfile_has_ipv4 "$temp/staged-profile" "$lan_uuid" "$new" \
            || abort "cannot validate the staged LAN profile -abort"
        modified+=("$lan_origin")
        changed=true
        install -m 600 -- "$temp/staged-profile" "$lan_origin" \
            || abort "cannot publish the LAN profile -abort"
    elif [[ "$lan_backend" == networkd ]]; then
        cp -p -- "$lan_origin" "$temp/before/" || abort "cannot back up the LAN file -abort"
        setup_stage_networkd "$lan_origin" "$old" "$new" > "$temp/staged-profile" \
            || abort "cannot stage the networkd LAN file -abort"
        modified+=("$lan_origin")
        changed=true
        cp -- "$temp/staged-profile" "$lan_origin" || abort "cannot write the LAN file -abort"
    else
        setup_lan_stage_netplan "$temp/staged" "$old" "$new" \
            || abort "cannot stage the selected LAN definition -abort"
        for file in /etc/netplan/*.yaml "$temp"/staged/etc/netplan/*.yaml; do
            [[ -f "$file" ]] || continue
            base="${file##*/}"
            [[ ! -L "/etc/netplan/$base" ]] || abort "LAN YAML is a symbolic link -abort"
            if [[ -f "$temp/before/$base" ]]; then continue; fi
            if cmp -s "/etc/netplan/$base" "$temp/staged/etc/netplan/$base"; then continue; fi
            if [[ -f "/etc/netplan/$base" ]]; then
                cp -p -- "/etc/netplan/$base" "$temp/before/$base" \
                    || abort "cannot back up Netplan LAN configuration -abort"
            fi
            modified+=("/etc/netplan/$base")
        done
        changed=true
        for file in "${modified[@]}"; do
            base="${file##*/}"
            if [[ -f "$temp/staged/etc/netplan/$base" ]]; then
                install -m 600 -- "$temp/staged/etc/netplan/$base" "$file" \
                    || abort "cannot publish the LAN YAML -abort"
            else
                rm -f -- "$file" || abort "cannot remove obsolete LAN YAML -abort"
            fi
        done
    fi

    setup_lan_reload "$iface" >/dev/null || abort "cannot apply LAN configuration -abort"
    setup_lan_gateway_matches() {
        [[ -z "$lan_gateway" ]] || static_ipv4_query ip -4 route show default dev "$iface" |
            awk -v gateway="$lan_gateway" '$1 == "default" && $2 == "via" && $3 == gateway {found=1} END {exit !found}'
    }
    for (( mode=1; mode<=12; mode++ )); do
        if setup_lan_is_active "$iface" "$new" && setup_lan_gateway_matches &&
            [[ "$(lan_ipv4_condition "$iface" "${new%/*}")" == static ]]; then
            break
        fi
        sleep 1
    done
    (( mode <= 12 )) || abort "configured LAN IPv4 could not be verified -abort"
    check_internet || exit 1
    committed=true
)

setup_networkd_file() {
    local iface="$1" file="$2" path base suffix
    [[ -f "$file" && ! -L "$file" ]] || return 1
    base="${file##*/}"
    for path in /etc/systemd/network /run/systemd/network /usr/lib/systemd/network; do
        for suffix in "$path/$base.d/"*.conf "$path/network.d/"*.conf; do
            [[ ! -e "$suffix" && ! -L "$suffix" ]] || return 1
        done
    done
    awk -v iface="$iface" '
        /^[[:space:]]*\[/ { section=$0; gsub(/[[:space:]]/, "", section) }
        section == "[Match]" && /^[[:space:]]*Name[[:space:]]*=/ {
            name=$0
            sub(/^[^=]*=[[:space:]]*/, "", name)
            sub(/[[:space:]]*$/, "", name)
            if(name == iface) matched++
            else failed=1
        }
        END {exit (failed || matched != 1)}
    ' "$file"
}

setup_networkd_has_ipv4() {
    local iface="$1" cidr="$2" file status
    status=$(static_ipv4_query networkctl --no-pager status "$iface") || return 1
    file=$(awk '/^[[:space:]]*Network File: / {print $3}' <<< "$status")
    [[ "$file" == /etc/systemd/network/*.network ]] || return 1
    setup_networkd_file "$iface" "$file" || return 1
    awk -v cidr="$cidr" '
        /^[[:space:]]*\[/ { section=$0; gsub(/[[:space:]]/, "", section) }
        (section == "[Network]" || section == "[Address]") && /^[[:space:]]*Address[[:space:]]*=/ {
            value=$0
            sub(/^[^=]*=[[:space:]]*/, "", value)
            sub(/[[:space:]]*$/, "", value)
            if (value == "") found=0
            else if (value == cidr) found=1
        }
        END {exit !found}
    ' "$file"
}

setup_stage_networkd() {
    local file="$1" old="$2" new="$3"
    awk -v old="$old" -v new="$new" -v gateway="$lan_gateway" \
        -v previous="$lan_previous_gateway" -v metric="$lan_metric" -v dns="${lan_dns[*]}" '
        function finish_network() {
            print "DHCP=" (dhcp ~ /^(yes|true|on|1|ipv6)$/ ? "ipv6" : "no")
            print "Address=" new
            if (dns != "") print "DNS=" dns
        }
        /^[[:space:]]*\[/ {
            if (section == "[Network]") finish_network()
            section=$0
            gsub(/[[:space:]]/, "", section)
            if (section == "[Network]") networks++
            if (section == "[Route]") routes++
            print
            next
        }
        {
            value=$0
            sub(/^[^=]*=[[:space:]]*/, "", value)
            sub(/[[:space:]]*$/, "", value)
        }
        section == "[Network]" && /^[[:space:]]*DHCP[[:space:]]*=/ { dhcp=value; next }
        section == "[Network]" && /^[[:space:]]*Address[[:space:]]*=/ && (value == old || value == new) { next }
        section == "[Address]" && /^[[:space:]]*Address[[:space:]]*=/ && value == old && old != new { failed=1 }
        section == "[Network]" && /^[[:space:]]*Gateway[[:space:]]*=/ && value == previous {
            if (gateway != "") print "Gateway=" gateway
            direct_gateway=1
            next
        }
        { print }
        END {
            if (section == "[Network]") finish_network()
            if (failed || networks != 1 || (routes && gateway != previous)) exit 1
            if (gateway != "" && !direct_gateway && !routes) {
                print ""
                print "[Route]"
                print "Destination=0.0.0.0/0"
                print "Gateway=" gateway
                print "Metric=" metric
            }
        }
    ' "$file"
}

read_lan_ipv4() {
    local selected_iface="$1" preset_ip="${2:-}" ipv4_choice ipv4_index candidate_cidr
    local -a lan_addresses=()
    mapfile -t lan_addresses < <(ip -4 -o addr show dev "$selected_iface" scope global | awk '{print $4}')
    (( ${#lan_addresses[@]} > 0 )) || {
        log "ERROR: LAN '$selected_iface' has no IPv4 address -abort"
        exit 1
    }
    for candidate_cidr in "${lan_addresses[@]}"; do
        [[ "$candidate_cidr" =~ $UH_CIDR ]] || {
            log "ERROR: LAN '$selected_iface' has invalid IPv4/prefix -abort"
            exit 1
        }
    done
    if [ -n "$preset_ip" ]; then
        for candidate_cidr in "${lan_addresses[@]}"; do
            if [ "${candidate_cidr%/*}" = "$preset_ip" ]; then
                lan_cidr_answer="$candidate_cidr"
                return 0
            fi
        done
        log "ERROR: requested IPv4 is not configured on LAN -abort"
        exit 1
    fi
    if (( ${#lan_addresses[@]} == 1 )); then
        lan_cidr_answer="${lan_addresses[0]}"
        return 0
    fi
    echo ""
    echo "==== IPv4 Addresses on LAN '$selected_iface' ===="
    for ipv4_index in "${!lan_addresses[@]}"; do
        printf ' [%d] %s (%s)\n' "$((ipv4_index + 1))" \
            "${lan_addresses[$ipv4_index]}" \
            "$(lan_ipv4_condition "$selected_iface" \
                "${lan_addresses[$ipv4_index]%/*}")"
    done
    while true; do
        read -r -p "Select LAN IPv4 number: " ipv4_choice || {
            log "ERROR: cannot read LAN IPv4 selection -abort"
            exit 1
        }
        echo ""
        if [[ "$ipv4_choice" =~ $UH_UINT ]] && [ "${#ipv4_choice}" -le 5 ] \
           && [ "$ipv4_choice" -ge 1 ] && [ "$ipv4_choice" -le "${#lan_addresses[@]}" ]; then
            lan_cidr_answer="${lan_addresses[$((ipv4_choice - 1))]}"
            return 0
        fi
        log "INFO: invalid LAN IPv4 selection -retry"
    done
}

# ------------------------------------------------------------------------------
# INSTALL
# ------------------------------------------------------------------------------

check_already_installed() {
    if [ -f "$smbstack_env" ]; then
        abort "SMBStack installed; use --update | --uninstall -abort"
    fi
}

confirm_install_replacements() {
    local existing_config answer
    local -a existing_configs=()
    for existing_config in /etc/samba/smb.conf /etc/default/samba \
        /etc/rsyslog.conf /etc/rsyslog.d/{49-,}fullaudit.conf \
        /etc/logrotate.d/samba /etc/logrotate.d/rsyslog \
        /etc/logrotate.d/apache2 /etc/logrotate.d/smbstack /etc/logrotate.d/smbwatch \
        /etc/apache2/ports.conf /etc/apache2/sites-available/smbweb.conf \
        /etc/php/*/apache2/php.ini /etc/cron.d/smbstack; do
        [ ! -f "$existing_config" ] || existing_configs+=("$existing_config")
    done
    if (( ${#existing_configs[@]} == 0 )); then
        return 0
    fi
    echo "SMBStack will replace or modify these existing configurations:"
    printf ' %s\n' "${existing_configs[@]}"
    echo "Samba, Winbind, Apache and rsyslog services will be configured."
    read -r -p "Continue with these changes? [Y/n]: " answer || answer=n
    case "${answer,,}" in
        ""|y|yes) ;;
        *) info "installation cancelled"; log "INFO: smbsetup done"; exit 0 ;;
    esac
    for existing_config in "${existing_configs[@]}"; do
        [ -f "${existing_config}.bak" ] || cp -p -- "$existing_config" "${existing_config}.bak" \
            || abort "cannot back up $(basename "$existing_config") -abort"
    done
}

# rsyslog reads its files by name. The audit rule goes before 50-default.conf,
# so its entries do not reach /var/log/syslog.
move_audit_rule() {
    local old_rule=/etc/rsyslog.d/fullaudit.conf new_rule=/etc/rsyslog.d/49-fullaudit.conf
    [ -f "$old_rule" ] && [ ! -e "$new_rule" ] || return 0
    mv "$old_rule" "$new_rule" || { warn "cannot rename the audit rule -alert"; return 0; }
    systemctl restart rsyslog || warn "cannot restart rsyslog -alert"
}

# The Samba services read these keys; an empty value adds no options
set_samba_options() {
    local option options_file="/etc/default/samba"
    for option in SMBDOPTIONS WINBINDOPTIONS; do
        grep -qE "^[[:space:]]*${option}[[:space:]]*=" "$options_file" 2>/dev/null && continue
        if [ -s "$options_file" ] && [ -n "$(tail -c 1 "$options_file")" ]; then
            echo >> "$options_file" || return 1
        fi
        echo "${option}=" >> "$options_file" || return 1
    done
}

configure_samba_account() {
    local samba_users change_password="" smb_pass smb_pass2
    samba_account="$local_user"
    samba_users=$(pdbedit -L) || abort "cannot read Samba accounts -abort"
    if awk -F: -v name="$samba_account" '$1 == name {found=1} END {exit !found}' <<< "$samba_users"; then
        echo "Samba account already exists: $samba_account"
        read -r -p "Change its password? [y/N]: " change_password || change_password=""
        case "${change_password,,}" in
            y|yes) ;;
            *) echo "Existing Samba password kept."; return 0 ;;
        esac
    fi
    local pass_attempt
    for pass_attempt in 1 2 3; do
        IFS= read -r -s -p "Enter Samba password for $samba_account: " smb_pass \
            || abort "cannot read Samba password -abort"
        echo
        if [ "${#smb_pass}" -lt 8 ]; then
            [ "$pass_attempt" -lt 3 ] || abort "Samba password needs 8+ characters -abort"
            info "password needs 8+ characters -retry"
            continue
        fi
        IFS= read -r -s -p "Confirm password: " smb_pass2 \
            || abort "cannot read Samba password confirmation -abort"
        echo
        [ "$smb_pass" = "$smb_pass2" ] && break
        [ "$pass_attempt" -lt 3 ] || abort "Samba passwords do not match -abort"
        info "passwords do not match -retry"
    done
    printf '%s\n%s\n' "$smb_pass" "$smb_pass" | smbpasswd -a -s "$samba_account" \
        || abort "cannot set Samba password -abort"
}

# APACHE LOGROTATE
# Apache rotates daily and keeps 14 by default; the projects, weekly and 7
set_apache_logrotate() {
    local apache_rotate="/etc/logrotate.d/apache2"
    # Replaced, not edited; the package rotation and reload are kept.
    if [ -f "$apache_rotate" ] && [ ! -f "$apache_rotate.bak" ]; then
        cp -f "$apache_rotate" "$apache_rotate.bak" \
            || { warn "cannot back up ${apache_rotate#/etc/} -alert"; return 0; }
    fi
    if ! cat > "$apache_rotate" <<'EOF'
/var/log/apache2/*.log {
    weekly
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 640 root adm
    sharedscripts
    prerotate
        if [ -d /etc/logrotate.d/httpd-prerotate ]; then
            run-parts /etc/logrotate.d/httpd-prerotate
        fi
    endscript
    postrotate
        if pgrep -f ^/usr/sbin/apache2 > /dev/null; then
            invoke-rc.d apache2 reload 2>&1 | logger -t apache2.logrotate
        fi
    endscript
}
EOF
    then
        warn "cannot write ${apache_rotate#/etc/} -alert"
        return 0
    fi
    chown root:root "$apache_rotate" && chmod 644 "$apache_rotate" \
        || { warn "cannot set ${apache_rotate#/etc/} permissions -alert"; return 0; }
    info "${apache_rotate#/etc/} replaced, .bak kept -fixed"
}

install_project_logrotate() {
    local rotate_file="/etc/logrotate.d/smbstack"
    local project_log="/var/log/smbstack.log"
    if [ ! -f "$project_log" ]; then
        touch "$project_log" || return 1
    fi
    chown root:adm "$project_log" || return 1
    chmod 640 "$project_log" || return 1
    cat > "$rotate_file" <<EOF
$project_log {
    weekly
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 640 root adm
}
EOF
    [ "$?" -eq 0 ] || return 1
    chown root:root "$rotate_file" || return 1
    chmod 644 "$rotate_file" || return 1
    info "updated $rotate_file"
    set_apache_logrotate
}

do_install() {
    check_requirements install
    if "$lan_change_requested"; then
        apply_setup_lan "$iface_answer" "$lan_original_cidr" "$lan_cidr_answer" || exit 1
    else
        check_static_lan "$iface_answer" "${lan_cidr_answer%/*}"
    fi

    local dep_pkg web_file deploy_file escaped_user apache_php_ini proxy_list
    local -a script_deps=() component_pkgs=()
    for dep_pkg in "${apt_deps[@]}"; do
        case "$dep_pkg" in
            apache2|apache2-*|libapache2-mod-php|php|rsyslog|samba|samba-*|smbclient|winbind|cifs-utils)
                component_pkgs+=("$dep_pkg")
                ;;
            *) script_deps+=("$dep_pkg") ;;
        esac
    done
    install_script_deps "${script_deps[@]}" || abort "script dependencies failed -abort"
    install_deps "${component_pkgs[@]}"
    # apache2-doc breaks after apache2 installs or upgrades; reinstall it always
    refresh_packages
    retry_cmd "install packages" env DEBIAN_FRONTEND=noninteractive apt-get install -y --reinstall apache2-doc \
        || abort "cannot reinstall apache2-doc -abort"

    if ! systemctl is-active --quiet apache2; then
        err "[1/2] apache2 is not running"
        abort "[2/2] start it with: systemctl start apache2 -abort"
    fi

    if ! systemctl is-active --quiet rsyslog; then
        err "[1/2] rsyslog is not running"
        abort "[2/2] start it with: systemctl start rsyslog -abort"
    fi

    # enable required apache modules
    a2enmod -q headers mime rewrite

    systemctl enable smbd.service
    systemctl enable winbind.service

    groupadd -f sambashare
    usermod -aG sambashare "$local_user"

    # smbguest: dedicated unprivileged samba guest user
    if ! id smbguest &>/dev/null; then
        useradd -r -s /bin/false smbguest \
            || abort "cannot create smbguest -abort"
    else
        echo "Existing system account smbguest will be reused."
    fi
    usermod -aG sambashare smbguest
    usermod -a -G sambashare www-data

    select_shared_folder

    mkdir -p /var/lib/samba/usershares
    chmod 1775 /var/lib/samba/usershares/
    mkdir -p /var/log/samba

    set_samba_options || warn "cannot write /etc/default/samba -alert"

    # samba web viewer and tools
    touch /var/log/samba/log.samba /var/log/samba/log.audit
    chown root:adm /var/log/samba/log.samba /var/log/samba/log.audit
    chmod 660 /var/log/samba/log.samba /var/log/samba/log.audit

    # smbwatch log
    touch /var/log/smbwatch.log
    chown root:root /var/log/smbwatch.log
    chmod 640 /var/log/smbwatch.log

    mkdir -p "$smbstack_web"
    mkdir -p "$smbstack_www/.size_cache"
    chown www-data:www-data "$smbstack_www/.size_cache"
    chmod 700 "$smbstack_www/.size_cache"
    # every file in web/ is application code
    for web_file in "$web_dir"/*; do
        [ -f "$web_file" ] || continue
        cp -f "$web_file" "$smbstack_web/" || abort "cannot copy web files -abort"
    done
    if ! { find "$smbstack_web" -type d -exec chmod 755 {} + \
        && find "$smbstack_web" -type f -exec chmod 644 {} +; }; then
        abort "cannot set Samba web permissions -abort"
    fi
    if ! chown -R www-data:www-data "$smbstack_web"; then
        abort "cannot set Samba web owner and group -abort"
    fi

    # apache vhosts (both in smbweb.conf)
    cp -f "$conf_dir/smbweb.conf" /etc/apache2/sites-available/smbweb.conf || abort "cannot deploy smbweb.conf -abort"
    a2ensite -q smbweb.conf

    # replace placeholders in deployed files (not in repo)
    for deploy_file in \
        /etc/apache2/sites-available/smbweb.conf \
        "$smbstack_web/smbshared.php"; do
        [ -f "$deploy_file" ] || continue
        escaped_user=$(printf '%s' "$local_user" | tr -d '\n' | sed 's/[&/\\|]/\\&/g')
        sed -i "s|your_user|$escaped_user|g" "$deploy_file"
        sed -i "s|compartida|$folder_answer|g" "$deploy_file"
    done

    # logrotate
    [ -f /etc/logrotate.d/samba.bak ] || cp -f /etc/logrotate.d/samba{,.bak} &>/dev/null
    cat > /etc/logrotate.d/samba <<'EOF'
/var/log/samba/log.audit {
    weekly
    missingok
    rotate 7
    create 0660 root adm
    postrotate
        systemctl restart rsyslog > /dev/null 2>&1 || true
    endscript
    compress
    delaycompress
    notifempty
}
/var/log/samba/log.samba {
    weekly
    missingok
    rotate 7
    postrotate
        systemctl reload smbd > /dev/null || true
    endscript
    compress
    delaycompress
    notifempty
}
EOF

    # smbwatch logrotate
    cat > /etc/logrotate.d/smbwatch <<'EOF'
/var/log/smbwatch.log {
    weekly
    missingok
    rotate 7
    create 0640 root root
    compress
    delaycompress
    notifempty
}
EOF

    # smb.conf

    apply_smb_conf_placeholders() {
        local escaped_user
        escaped_user=$(printf '%s' "$local_user" | tr -d '\n' | sed 's/[&/\\|]/\\&/g')
        sed -i "s|your_user|$escaped_user|g" /etc/samba/smb.conf
        sed -i "s|compartida|$folder_answer|g" /etc/samba/smb.conf
    }

    apply_smb_conf_interfaces() {
        sed -i "s|interfaces = .*|interfaces = 127.0.0.0/8 $net_answer $iface_answer|" /etc/samba/smb.conf \
            || warn "smb.conf: cannot set interfaces -alert"
        sed -i "s|hosts allow = .*|hosts allow = 127.0.0.1, $net_answer|" /etc/samba/smb.conf \
            || warn "smb.conf: cannot set hosts allow -alert"
    }

    if [ -f /etc/samba/smb.conf ] && [ ! -f /etc/samba/smb.conf.bak ]; then
        cp -f /etc/samba/smb.conf{,.bak} \
            || abort "cannot back up smb.conf -abort"
        info "smb.conf backup saved as smb.conf.bak"
    fi
    cp -f "$conf_dir/smb.conf" /etc/samba/smb.conf \
        || abort "cannot install smb.conf -abort"
    apply_smb_conf_placeholders
    apply_smb_conf_interfaces

    local samba_users smb_guest_pass
    samba_users=$(pdbedit -L) || abort "cannot read Samba accounts -abort"
    if ! awk -F: '$1 == "smbguest" {found=1} END {exit !found}' <<< "$samba_users"; then
        smb_guest_pass=$(openssl rand -base64 16) \
            || abort "cannot generate guest password -abort"
        printf '%s\n%s\n' "$smb_guest_pass" "$smb_guest_pass" | smbpasswd -a -s smbguest \
            || abort "cannot create guest Samba account -abort"
        unset smb_guest_pass
    fi

    # veto list required by the include line in smb.conf. Open to all users:
    # smbd's per-connection child reads the include as the authenticated user.
    install -d -m 755 -o root -g root "$smbstack_acl"
    install -m 644 -o root -g root "$acl_dir/commonveto.txt" \
        "$smbstack_acl/commonveto.txt"

    # rsyslog
    [ -f /etc/rsyslog.conf.bak ] || cp -f /etc/rsyslog.conf{,.bak} &>/dev/null
    sed -i -E 's/^(\s*(\$FileOwner|\$FileGroup|\$FileCreateMode|\$DirCreateMode|\$Umask|\$PrivDropToUser|\$PrivDropToGroup)\b.*)/#\1/' /etc/rsyslog.conf
    cp -f "$conf_dir/fullaudit.conf" /etc/rsyslog.d/49-fullaudit.conf
    chmod 644 /etc/rsyslog.d/49-fullaudit.conf
    chown root:root /etc/rsyslog.d/49-fullaudit.conf
    rm -f /etc/rsyslog.d/fullaudit.conf
    usermod -a -G adm www-data

    # Replaced, not edited; the previous file is kept as .bak in the same
    # path.
    if [ -f /etc/logrotate.d/rsyslog ] && [ ! -f /etc/logrotate.d/rsyslog.bak ]; then
        cp -f /etc/logrotate.d/rsyslog /etc/logrotate.d/rsyslog.bak \
            || warn "cannot back up logrotate.d/rsyslog -alert"
    fi
    if cat > /etc/logrotate.d/rsyslog <<'EOF'
/var/log/syslog
/var/log/messages
/var/log/daemon.log
/var/log/debug
/var/log/mail.info
/var/log/mail.warn
/var/log/mail.err
/var/log/mail.log
/var/log/kern.log
/var/log/auth.log
/var/log/user.log
/var/log/lpr.log
/var/log/cron.log
{
    su root adm
    rotate 7
    weekly
    missingok
    notifempty
    compress
    delaycompress
    sharedscripts
    create 0640 syslog adm
    postrotate
        /usr/lib/rsyslog/rsyslog-rotate
    endscript
}
EOF
    then
        chown root:root /etc/logrotate.d/rsyslog
        chmod 644 /etc/logrotate.d/rsyslog
        info "logrotate.d/rsyslog replaced, .bak kept -fixed"
    else
        warn "cannot write logrotate.d/rsyslog -alert"
    fi

    if ! logrotate -d /etc/logrotate.d/samba >/dev/null 2>&1; then
        warn "logrotate: samba config check failed -alert"
    fi

    # project tools
    mkdir -p "$smbstack_tools"
    if ! install -m 644 -o root -g root "$tools_dir/smbstackenv.sh" "$smbstack_tools/smbstackenv.sh"; then
        abort "cannot deploy smbstackenv.sh -abort"
    fi
    if ! { cp -f "$tools_dir"/*.sh "$tools_dir/smbreport.php" "$smbstack_tools/" \
        && chmod 750 "$smbstack_tools"/*.sh \
        && chmod 644 "$smbstack_tools/smbstackenv.sh" "$smbstack_tools/smbreport.php"; }; then
        abort "cannot deploy tools -abort"
    fi

    systemctl daemon-reload

    detected_ip="${lan_cidr_answer%/*}"
    if ! [[ "$detected_ip" =~ $UH_IPV4 ]]; then
        err "[1/2] no IPv4 address on $iface_answer"
        abort "[2/2] check the interface and run again -abort"
    fi
    configure_samba_account

    # Drop any prior Listen line for this port (a stale IP or a bare
    # "Listen <port>") before adding the current ones.
    sed -i -E "/^Listen [^[:space:]]*:${default_panel_port}\$/d; /^Listen ${default_panel_port}\$/d" /etc/apache2/ports.conf
    # Loopback only, for a local tunnel daemon like cloudflared, which
    # connects to Apache via 127.0.0.1 (see TRUSTED_PROXIES). Not
    # reachable from the LAN.
    echo "Listen 127.0.0.1:${default_panel_port}" >> /etc/apache2/ports.conf
    info "Port $default_panel_port bound to 127.0.0.1"

    for apache_php_ini in /etc/php/*/apache2/php.ini; do
        [ -f "$apache_php_ini" ] || continue
        install_php_hardening "$apache_php_ini" || abort "cannot edit $apache_php_ini -abort"
    done

    if ! systemctl restart smbd winbind rsyslog apache2; then
        abort "restart smbd winbind rsyslog apache2 failed -abort"
    fi

    # TRUSTED_PROXIES: used by web/smbshared.php to decide whether the
    # CF-Connecting-IP / X-Forwarded-For headers can be trusted when
    # logging the client IP for web operations (upload/mkdir/delete).
    # Set to 127.0.0.1 so that, if this host is ever reached through a
    # local tunnel (cloudflared or similar), the tunnel's own loopback
    # connection isn't logged as the "client" - the real visitor IP from
    # the forwarded header is used instead. For plain LAN access this has
    # no effect: REMOTE_ADDR is simply used as-is.
    proxy_list="127.0.0.1"

    # save install config
    install -d -m 755 -o root -g root "$smbstack_etc"
    cat > "$smbstack_env" <<ENV
# =============================================================================
# SMBstack
# /etc/smbstack/smbstack.env
# =============================================================================

# General
LOCAL_USER=$local_user

# Sharing
SHARED_NAME=$folder_answer
SHARED_PATH=$share_dir

# Network
SMB_IFACE=$iface_answer
SERVER_IP=$detected_ip
# Web panel port. Run smbsetup.sh --update after changing it
SMB_PANEL_PORT=$default_panel_port

# Logs
# MAX_LOG_LINES: maximum audit records returned by smbapi.php per request
# from the active and rotated logs.
# smbaudit-diagnostic.php scans the full active log and uses this value
# to estimate the API read window for that file.
# NOTE: smbaudit.html's own fetch request uses a fixed limit of 50000 in
# its JS code, independent of this value -- raising MAX_LOG_LINES here does
# not change what the audit viewer UI requests.
MAX_LOG_LINES=50000

# Reports
# Changing these defaults is not recommended
SMBREPORT_TOP_ROWS=30
SMBREPORT_TOP_FILES=50

# Proxies
# TRUSTED_PROXIES: IPv4 address(es), comma-separated, whose REMOTE_ADDR
# is trusted to supply the real client IP via CF-Connecting-IP /
# X-Forwarded-For headers (used by web/smbshared.php for audit logging).
# Default 127.0.0.1 avoids logging the loopback connection of a local
# tunnel (if any) as the client. Safe to leave as-is for LAN-only use.
TRUSTED_PROXIES=$proxy_list

# Backup
BACKUP_DIR=/etc/bak/smbstack
# =============================================================================
ENV
    if ! chown root:www-data "$smbstack_env"; then
        abort "cannot set smbstack.env owner and group -abort"
    fi
    if ! chmod 640 "$smbstack_env"; then
        abort "cannot set smbstack.env permissions -abort"
    fi

    install_project_logrotate || abort "cannot configure smbstack log rotation -abort"

    register_project_cron "$share_dir" || abort "cannot write smbstack cron -abort"
    install_serviceswatch install

    echo ""
    echo "Audit log : /var/log/samba/log.audit"
    echo "Web panel : http://localhost:${default_panel_port}/"
    echo "Shared web : http://localhost:${default_panel_port}/shared"
    echo "Audit web : http://localhost:${default_panel_port}/audit"
    echo "Report web : http://localhost:${default_panel_port}/report"
    echo "Shared dir : $share_dir"
    echo "Tools dir : $smbstack_tools"
    echo "Env file : $smbstack_env"
    echo "Check conf : testparm"
    echo ""
    echo "NOTE: shared folder is independent of Samba installer"
    echo "To remove it, you must do so manually: rm -rf $share_dir"
    echo "To use a custom path, edit smb.conf and smbweb.conf manually after install"
}

# ------------------------------------------------------------------------------
# UPDATE
# ------------------------------------------------------------------------------

update_apache_port() {
    local ports_file="$1" site_file="$2" bind_ip="$3" port="$4" status old_port
    old_port=$(panel_site_port)
    if [ -n "$old_port" ] && [ "$old_port" != "$port" ]; then
        sed -i "/^Listen ${bind_ip}:${old_port}\$/d" "$ports_file" \
            || update_error "cannot write Apache ports.conf"
    fi
    sed -i -E "s/^([[:space:]]*<VirtualHost[[:space:]]+)[^>]+>/\1*:${port}>/" "$site_file" \
        || update_error "cannot configure Apache site port"
    if grep -Eq "^[[:space:]]*Listen[[:space:]]+([^[:space:]]*:)?${port}([[:space:]]|$)" "$ports_file"; then
        return 0
    else
        status=$?
        [ "$status" -eq 1 ] || update_error "cannot read Apache ports.conf"
    fi
    printf 'Listen %s:%s\n' "$bind_ip" "$port" >> "$ports_file" \
        || update_error "cannot write Apache ports.conf"
}

do_update() {
    check_requirements update
    local apache_missing=no
    dpkg-query -W -f='${Status}' apache2 2>/dev/null | grep -q "ok installed" || apache_missing=yes
    install_deps
    if [ "$apache_missing" = yes ]; then
        # apache2-doc breaks after apache2 installs or upgrades
        refresh_packages
        retry_cmd "install packages" env DEBIAN_FRONTEND=noninteractive apt-get install -y --reinstall apache2-doc \
            || abort "cannot reinstall apache2-doc -abort"
    fi
    [ -f "$smbstack_env" ] || abort "smbstack is not installed -abort"
    local SHARED_PATH=''
    load_smbstack_env "$smbstack_env" "$env_keys" || abort "cannot read smbstack.env -abort"
    update_reset /etc/cron.d/smbstack
    local file mode
    for file in smbapi.php smbreport.html icon.svg smbaudit.html smbshared.php index.php smbaudit-diagnostic.php sw.js manifest.json i18n.js; do
        update_file "$web_dir/$file" "$smbstack_web/$file" 644 www-data:www-data
    done
    for file in smbbk.sh smbreport.sh smbreport.php smbwatch.sh smbstackenv.sh; do
        mode=750
        case "$file" in smbstackenv.sh|smbreport.php) mode=644 ;; esac
        update_file "$tools_dir/$file" "$smbstack_tools/$file" "$mode" root:root
    done
    # Wait for a running watchdog before copying files
    update_jobs+=(/etc/scr/serviceswatch.sh)
    update_target "$smbstack_www/.size_cache" d700 www-data:www-data
    update_target /var/log/smbstack.log 640 root:adm
    update_target /etc/logrotate.d/smbstack
    update_target "$update_cron_file"
    update_target "${update_cron_file}.lock" 600
    [ -f /etc/apache2/ports.conf ] && [ ! -L /etc/apache2/ports.conf ] \
        || update_error "ports.conf is missing or invalid"
    [ -f /etc/apache2/sites-available/smbweb.conf ] && [ ! -L /etc/apache2/sites-available/smbweb.conf ] \
        || update_error "Apache site is missing or invalid"
    update_target "$smbstack_env" 640 root:www-data
    update_target /etc/apache2/ports.conf
    update_target /etc/apache2/sites-available/smbweb.conf
    update_target /etc/default/samba
    update_preflight
    update_backup "$smbstack_tools/smbbk.sh"
    prepare_recycle "$SHARED_PATH" || update_error "cannot prepare recycle bin"
    update_begin
    update_stop_daemon "$smbstack_tools/smbwatch.sh"
    update_stop_service apache2
    update_wait_jobs
    update_apply
    set_samba_options || warn "cannot write /etc/default/samba -alert"
    move_audit_rule
    # Repair the veto list modes set by --install; the list is never rewritten
    install -d -m 755 -o root -g root "$smbstack_acl" \
        || update_error "cannot set permissions on $smbstack_acl"
    if [ -f "$smbstack_acl/commonveto.txt" ]; then
        chown root:root "$smbstack_acl/commonveto.txt" && chmod 644 "$smbstack_acl/commonveto.txt" \
            || update_error "cannot set permissions on commonveto.txt"
    fi
    update_apache_port /etc/apache2/ports.conf /etc/apache2/sites-available/smbweb.conf 127.0.0.1 "$SMB_PANEL_PORT"
    if ! grep -q '^SMB_PANEL_PORT=' "$smbstack_env"; then
        sed -i "0,/^SERVER_IP=/{/^SERVER_IP=/a SMB_PANEL_PORT=$SMB_PANEL_PORT
        }" "$smbstack_env" && grep -q '^SMB_PANEL_PORT=' "$smbstack_env" \
            || update_error "cannot add SMB_PANEL_PORT to smbstack.env"
        info "SMB_PANEL_PORT added to smbstack.env"
    fi
    apache2ctl configtest || update_error "Apache configuration invalid"
    local deploy_file escaped_user
    escaped_user=$(printf '%s' "$LOCAL_USER" | tr -d '\n' | sed 's/[&/\\|]/\\&/g')
    for deploy_file in smbshared.php; do
        sed -i "s|your_user|$escaped_user|g; s|compartida|$SHARED_NAME|g" "$smbstack_web/$deploy_file" \
            || update_error "cannot configure $deploy_file"
    done
    install_project_logrotate || update_error "cannot configure smbstack log rotation"
    register_project_cron "$SHARED_PATH" || update_error "cannot regenerate smbstack cron"
    if smbwatch_configured; then
        bash "$smbstack_tools/smbwatch.sh" --unit || update_error "cannot update smbwatch.service"
    fi
    update_finish
    install_serviceswatch update
    info "smbstack updated"
}

# ------------------------------------------------------------------------------
# UNINSTALL
# ------------------------------------------------------------------------------

# Fill remove_accounts with the Samba accounts the user chooses to remove.
# smbguest is not listed: the preserved smb.conf still uses it.
choose_samba_accounts() {
    local samba_users account_answer account_number account_index
    local -a samba_accounts=() account_numbers=()
    if ! samba_users=$(pdbedit -L 2>/dev/null); then
        warn "cannot read Samba accounts, none removed -alert"
        return 0
    fi
    mapfile -t samba_accounts < <(awk -F: '$1 != "" && $1 != "smbguest" {print $1}' <<< "$samba_users")
    (( ${#samba_accounts[@]} > 0 )) || return 0
    echo "Samba accounts:"
    for account_index in "${!samba_accounts[@]}"; do
        echo " [$((account_index + 1))] ${samba_accounts[account_index]}"
    done
    while true; do
        read -r -p "Accounts to remove (1,2 / all / Enter = none): " account_answer || account_answer=""
        remove_accounts=()
        case "${account_answer,,}" in
            "") return 0 ;;
            all) remove_accounts=("${samba_accounts[@]}"); return 0 ;;
        esac
        if [[ "$account_answer" =~ ^[0-9]+(\ *,\ *[0-9]+)*$ ]]; then
            IFS=, read -r -a account_numbers <<< "${account_answer// /}"
            for account_number in "${account_numbers[@]}"; do
                if ! [[ "$account_number" =~ $UH_UINT ]] || [ "${#account_number}" -gt 5 ] \
                    || [ "$account_number" -lt 1 ] || [ "$account_number" -gt "${#samba_accounts[@]}" ]; then
                    remove_accounts=()
                    break
                fi
                # Keyed by number, so a repeated one counts once
                remove_accounts[account_number]="${samba_accounts[account_number - 1]}"
            done
            (( ${#remove_accounts[@]} == 0 )) || return 0
        fi
        info "invalid account selection -retry"
    done
}

# Put the veto list inside smb.conf, which stays after the uninstall.
# The result must have the same effective settings as before.
keep_veto_list() {
    local veto_file="$smbstack_acl/commonveto.txt" smb_conf smb_tmp
    local include_line="^[[:space:]]*include[[:space:]]*=[[:space:]]*${veto_file}[[:space:]]*\$"
    smb_conf=$(realpath -e /etc/samba/smb.conf 2>/dev/null) || return 0
    [ -f "$veto_file" ] && grep -q "$include_line" "$smb_conf" || return 0
    smb_tmp=$(mktemp "${smb_conf}.XXXXXX") || return 1
    if cp --attributes-only --preserve=all "$smb_conf" "$smb_tmp" \
        && awk -v include_line="$include_line" -v veto_file="$veto_file" '
            $0 !~ include_line { print; next }
            {
                while ((read_status = (getline veto_line < veto_file)) > 0) print veto_line
                if (read_status < 0) exit 1
                close(veto_file)
                print ""
            }' "$smb_conf" > "$smb_tmp" \
        && diff -q <(testparm -s "$smb_conf" 2>/dev/null | grep -v '^[[:space:]]*include = ') \
            <(testparm -s "$smb_tmp" 2>/dev/null | grep -v '^[[:space:]]*include = ') >/dev/null \
        && mv -f "$smb_tmp" "$smb_conf"; then
        return 0
    fi
    rm -f "$smb_tmp"
    return 1
}

do_uninstall() {
    [ -f "$smbstack_env" ] || abort "SMBStack is not installed -abort"
    load_smbstack_env "$smbstack_env" "$env_keys" \
        || abort "cannot read smbstack.env -abort"
    local answer
    echo "This will permanently remove:"
    echo "- $smbstack_www: web panel"
    echo "- $smbstack_etc: settings, tools and veto list"
    echo "- smbwatch.service, Apache site, cron entries and project logs"
    echo "A backup is taken with smbbk.sh before anything is removed"
    echo "The shared folder and smbguest are NOT touched"
    echo "smb.conf stays; the veto list is copied into it"
    echo "The audit rule stays; smb.conf keeps recording to log.audit"
    echo "/etc/bak is NOT touched"
    echo "Package dependencies are NOT removed"
    echo "Samba accounts are asked for separately"
    read -r -p "Proceed with uninstall? This cannot be undone. [y/N]: " answer || answer=""
    case "${answer,,}" in
        y|yes) ;;
        *) info "uninstall cancelled"; log "INFO: smbsetup done"; exit 0 ;;
    esac
    echo "Final confirmation required"
    read -r -p "Type word YES (uppercase) to remove smbstack: " answer || answer=""
    if [[ "$answer" != YES ]]; then
        info "uninstall cancelled"
        log "INFO: smbsetup done"
        exit 0
    fi
    local -a remove_accounts=()
    choose_samba_accounts
    local config_lock="/var/lock/smbstack-smbwatch-config.lock"
    if [[ -L "$config_lock" ]] \
        || ! (umask 077; : >> "$config_lock") \
        || ! { exec 202>>"$config_lock"; }; then
        abort "cannot open SMBwatch config lock -abort"
    fi
    flock -n 202 || abort "cannot acquire SMBwatch config lock -abort"

    if [ -x "$smbstack_tools/smbbk.sh" ]; then
        if "$smbstack_tools/smbbk.sh"; then
            info "backup taken with smbbk.sh"
        else
            abort "smbbk.sh: backup failed -abort"
        fi
    else
        abort "smbbk.sh: missing or not executable -abort"
    fi

    keep_veto_list || abort "cannot keep the veto list in smb.conf -abort"

    local account_name
    for account_name in "${remove_accounts[@]}"; do
        if pdbedit -x "$account_name" >/dev/null 2>&1; then
            info "removed Samba user $account_name"
        else
            warn "cannot remove Samba user $account_name -alert"
        fi
    done
    # smbguest stays, with its Samba account and home ACL: the preserved
    # smb.conf still names it (guest account, force user). See the README.
    setfacl -x u:www-data "/home/${LOCAL_USER:-$local_user}" 2>/dev/null || true

    # apache sites
    local panel_port
    a2dissite -q smbweb.conf &>/dev/null
    # Removes the Listen lines of the panel port, whatever their address.
    # The site holds the port in use; the env may be edited without --update.
    panel_port=$(panel_site_port)
    [ -n "$panel_port" ] || panel_port="${SMB_PANEL_PORT:-}"
    if valid_port "$panel_port"; then
        sed -i "/^Listen .*:${panel_port}\$/d" /etc/apache2/ports.conf
    fi
    rm -f /etc/apache2/sites-available/smbweb.conf

    # Stop SMBwatch before removing the project configuration and cron file.
    [ -x "$smbstack_tools/smbwatch.sh" ] && "$smbstack_tools/smbwatch.sh" --stop 2>/dev/null || true
    if [ -f /etc/systemd/system/smbwatch.service ]; then
        systemctl disable smbwatch.service 2>/dev/null || true
        rm -f /etc/systemd/system/smbwatch.service && info "Removed smbwatch.service"
    fi

    # project web directory
    rm -rf "$smbstack_www"

    # administrative tree: tools, veto list and install config
    rm -rf "$smbstack_etc"

    # logrotate
    rm -f /etc/logrotate.d/smbstack && info "Removed /etc/logrotate.d/smbstack"
    rm -f /etc/logrotate.d/smbwatch && info "Removed /etc/logrotate.d/smbwatch"
    rm -f -- /var/log/smbstack.log /var/log/smbstack.log.* /var/log/smbwatch.log /var/log/smbwatch.log.* && info "Removed smbstack and smbwatch logs"

    # smb.conf, with the veto list inside it, its audit rule in rsyslog.d,
    # default/samba, rsyslog.conf, logrotate.d/samba and rsyslog stay: they may
    # hold user data. Their .bak copies remain.

    # cron entries
    rm -f /etc/cron.d/smbstack /etc/cron.d/smbstack.update-disabled
    exec 202>&-

    systemctl daemon-reload
    systemctl restart apache2 rsyslog || abort "cannot restart apache2 or rsyslog -abort"

    if [ -f /etc/scr/serviceswatch.sh ]; then
        bash /etc/scr/serviceswatch.sh --uninstall || warn "cannot remove serviceswatch -alert"
    fi
}

# ------------------------------------------------------------------------------
# STATUS
# ------------------------------------------------------------------------------

do_status() {
    local service_name probe_port
    echo "=== Samba Services ==="
    for service_name in smbd winbind; do
        if systemctl is-active --quiet "$service_name"; then
            echo "$service_name: RUNNING"
        else
            echo "$service_name: STOPPED"
        fi
    done

    echo ""
    echo "=== Apache Ports ==="
    [ ! -f "$smbstack_env" ] || load_smbstack_env "$smbstack_env" SMB_PANEL_PORT
    valid_port "${SMB_PANEL_PORT:-}" || echo "SMB_PANEL_PORT missing or invalid"
    for probe_port in "${SMB_PANEL_PORT:-}"; do
        valid_port "$probe_port" || continue
        local port_listeners
        if ! port_listeners=$(query_port_listeners tcp "$probe_port"); then
            echo ":$probe_port UNKNOWN"
        elif [ -n "$port_listeners" ]; then
            echo ":$probe_port OPEN"
        else
            echo ":$probe_port CLOSED"
        fi
    done

    echo ""
    echo "=== Audit Log ==="
    if [ -f /var/log/samba/log.audit ]; then
        echo "Last 5 entries:"
        tail -5 /var/log/samba/log.audit | sed 's/^/ /'
    else
        echo "/var/log/samba/log.audit not found"
    fi

    echo ""
    echo "=== smb.conf ==="
    if command -v testparm >/dev/null 2>&1; then
        testparm -s 2>/dev/null | head -20 | sed 's/^/ /'
    else
        echo " testparm not available"
    fi
}

# ------------------------------------------------------------------------------
# MENU
# ------------------------------------------------------------------------------

# Interactive menu shown when the script runs without arguments
show_menu() {
    local menu_option
    while true; do
        echo ""
        echo "==== SMBStack Installation Menu ===="
        echo "1) Install"
        echo "2) Update"
        echo "3) Uninstall"
        echo "4) Status"
        echo "5) Exit"
        read -p "Select option [5]: " menu_option
        echo ""
        menu_option="${menu_option:-5}"
        case "$menu_option" in
            1) do_install; break ;;
            2) do_update || exit 1; break ;;
            3) do_uninstall; break ;;
            4) do_status; break ;;
            5) break ;;
            *) info "invalid option -retry" ;;
        esac
    done
}

# ------------------------------------------------------------------------------
# ENV
# ------------------------------------------------------------------------------

# LOAD_CONF
# Load the shared configuration reader
source "$tools_dir/smbstackenv.sh"
env_keys='LOCAL_USER SHARED_NAME SHARED_PATH SMB_IFACE SERVER_IP SMB_PANEL_PORT'

# ------------------------------------------------------------------------------
# ACTIONS
# ------------------------------------------------------------------------------

# Run the action given on the command line, or fall back to the menu
log "INFO: smbsetup start..."
info "using local user: $local_user"

case "${1:-}" in
    --install) do_install ;;
    --update) do_update || exit 1 ;;
    --uninstall) do_uninstall ;;
    --status) do_status ;;
    "") show_menu ;;
    *)
        err "invalid option -abort"
        echo "Usage: $(basename "$0") [--install|--update|--uninstall|--status]"
        exit 1
        ;;
esac

# ------------------------------------------------------------------------------
# END
# ------------------------------------------------------------------------------

log "INFO: smbsetup done"
