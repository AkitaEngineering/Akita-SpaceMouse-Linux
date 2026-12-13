#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Shared by spacemouse and install.sh. Sourced, not executed.
#
# FreeBSD user services use daemon(8). tray.py checks the same supervisor pidfiles.

installed_header='# Installed by Akita SpaceMouse'
bridge_host=127.51.68.120

os_family() {
    case $(uname -s) in
        Linux) printf linux ;;
        FreeBSD) printf freebsd ;;
        *) printf other ;;
    esac
}

owns_file() {
    [[ -f $1 && ! -L $1 ]] && grep -Fxq -- "$installed_header" "$1"
}

system_python() {
    if [[ -x /usr/bin/python3 ]]; then
        printf '%s\n' /usr/bin/python3
    elif [[ -x /usr/local/bin/python3 ]]; then
        printf '%s\n' /usr/local/bin/python3
    elif command -v python3 >/dev/null 2>&1; then
        command -v python3
    else
        return 1
    fi
}

state_dir() {
    printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/spacemouse"
}

autostart_dir() {
    printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/autostart"
}

service_pidfile() {
    printf '%s\n' "$(state_dir)/$1.supervisor.pid"
}

running_service_pidfile() {
    local name=$1 pidfile
    pidfile=$(service_pidfile "$name")
    if pgrep -q -L -F "$pidfile" 2>/dev/null; then
        printf '%s\n' "$pidfile"
        return 0
    fi
    # Older builds recorded the tray and LCD restart loops as daemon's children.
    if [[ $name != bridge ]]; then
        pidfile=$(state_dir)/$name.pid
        if pgrep -q -L -F "$pidfile" 2>/dev/null; then
            printf '%s\n' "$pidfile"
            return 0
        fi
    fi
    return 1
}

stop_user_service() {
    local name=$1 pidfile attempt pid
    pidfile=$(running_service_pidfile "$name") || return 0
    if [[ $pidfile == */"$name.pid" ]] && pid=$(pgrep -L -F "$pidfile" 2>/dev/null); then
        pkill -TERM -P "$pid" 2>/dev/null || true
    fi
    pkill -TERM -L -F "$pidfile" 2>/dev/null || return 0
    for ((attempt = 0; attempt < 100; attempt++)); do
        if ! pgrep -q -L -F "$pidfile" 2>/dev/null; then
            return 0
        fi
        sleep 0.1
    done
    printf 'The %s service did not stop. See %s/%s.log.\n' "$name" "$(state_dir)" "$name" >&2
    return 1
}

daemon_bin() {
    if command -v daemon >/dev/null 2>&1; then
        command -v daemon
    elif [[ -x /usr/sbin/daemon ]]; then
        printf '%s\n' /usr/sbin/daemon
    else
        return 1
    fi
}

start_user_service() {
    local name=$1 state pidfile python daemon status=0
    daemon=$(daemon_bin) || return 1
    state=$(state_dir)
    mkdir -p -- "$state"
    pidfile=$(service_pidfile "$name")
    if running_service_pidfile "$name" >/dev/null; then
        return 0
    fi
    case $name in
        bridge)
            python=${XDG_DATA_HOME:-"$HOME/.local/share"}/spacemouse/uv-tools/spacenav-ws/bin/python
            [[ -x $python ]] || return 1
            "$daemon" -f -r -R 5 -P "$pidfile" -o "$state/bridge.log" -- \
                "$python" -B "$app_dir/onshape_bridge.py" || status=$?
            ;;
        tray|lcd)
            "$daemon" -f -P "$pidfile" -o "$state/$name.log" -- \
                "$app_dir/spacemouse" service run "$name" || status=$?
            ;;
        *)
            return 1
            ;;
    esac
    # daemon(8) returns 3 if a concurrent start already holds the pidfile lock.
    [[ $status -eq 0 || $status -eq 3 ]]
}

run_service_loop() {
    local name=$1 status python child=
    local args=()
    case $name in
        tray) args=("$app_dir/tray.py") ;;
        lcd) args=("$app_dir/spacepilot_display.py" --saved-notifications) ;;
        *) return 1 ;;
    esac
    python=$(system_python) || return 1
    trap 'if [[ -n $child ]]; then kill "$child" 2>/dev/null || true; wait "$child" || true; fi; exit 0' TERM
    while true; do
        status=0
        "$python" -B "${args[@]}" &
        child=$!
        wait "$child" || status=$?
        [[ $status -eq 0 ]] && return 0
        sleep 4 &
        child=$!
        wait "$child"
    done
}

make_jobs() {
    if command -v nproc >/dev/null 2>&1; then
        nproc
    else
        sysctl -n hw.ncpu
    fi
}

verify_sha256() {
    local checksum=$1 file=$2 actual
    if [[ $(os_family) == freebsd ]]; then
        actual=$(sha256 -q "$file") || return 1
        [[ $actual == "$checksum" ]]
    else
        printf '%s  %s\n' "$checksum" "${file##*/}" | (cd -- "${file%/*}" && sha256sum --check --status)
    fi
}
