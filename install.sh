#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail

source_dir=$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")
# shellcheck source=service.sh
source "$source_dir/service.sh"
data_dir=${XDG_DATA_HOME:-"$HOME/.local/share"}
app_dir=$data_dir/spacemouse
bin_dir=$HOME/.local/bin
service=spacenavd.service
bridge_service=spacemouse-bridge.service
tray_service=spacemouse-tray.service
lcd_service=spacemouse-lcd.service
unit_dir=${XDG_CONFIG_HOME:-"$HOME/.config"}/systemd/user
bridge_unit=$unit_dir/$bridge_service
tray_unit=$unit_dir/$tray_service
lcd_unit=$unit_dir/$lcd_service
desktop_id=com.akitaengineering.SpaceMouseSettings.desktop
settings_launcher=$data_dir/applications/$desktop_id
daemon_dir=/usr/local/lib/spacemouse
override=/etc/systemd/system/$service.d/60-spacemouse.conf
freebsd_rc=/usr/local/etc/rc.d/akita_spacenavd
freebsd_driver_log=/var/log/spnavd.log
config_dir=${XDG_CONFIG_HOME:-"$HOME/.config"}/spacemouse
app_files=(driver.py button_profiles.py settings.py tray.py onshape_bridge.py spacepilot_display.py lcd_state.py catalog.py agreement.py diagnostics.py support_desk.py akita-support.pub install.sh service.sh spacemouse VERSION
    icons/akita-spacemouse.png icons/akita-spacemouse-ready.png icons/akita-spacemouse-warning.png)

# FreeBSD desktops often have doas instead of sudo. The rest of this script calls sudo.
if [[ $(os_family) == freebsd ]] && ! command -v sudo >/dev/null 2>&1 && command -v doas >/dev/null 2>&1; then
    sudo() { command doas "$@"; }
fi

fail() {
    printf 'Akita SpaceMouse: %s\n' "$*" >&2
    exit 1
}

cleanup_install() {
    [[ -n ${temp_dir:-} && -d $temp_dir ]] && rm -rf -- "$temp_dir"
    if [[ -n ${install_lock:-} ]]; then
        rmdir -- "$install_lock" 2>/dev/null || true
    fi
}

lock_installation() {
    if [[ $(os_family) == linux ]] && command -v flock >/dev/null 2>&1; then
        exec {lock_fd}<"$data_dir"
        flock -x "$lock_fd"
        return
    fi
    # The FreeBSD session services must not inherit a held lock descriptor.
    install_lock=$data_dir/.spacemouse-install.lock
    local attempt
    for ((attempt = 0; attempt < 100; attempt++)); do
        if mkdir -- "$install_lock" 2>/dev/null; then
            trap cleanup_install EXIT
            return
        fi
        sleep 0.2
    done
    fail "Another SpaceMouse installation is running."
}

remove_empty_dir() {
    local dir=$1 as_root=${2:-}
    [[ -d $dir && ! -L $dir ]] || return 0
    if [[ $as_root == root ]]; then
        sudo rmdir -- "$dir" 2>/dev/null && return 0
    else
        rmdir -- "$dir" 2>/dev/null && return 0
    fi
    [[ -n $(find "$dir" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null) ]]
}

systemd_quote() {
    local value=$1
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    value=${value//%/%%}
    value=${value//$'\n'/\\n}
    value=${value//$'\r'/\\r}
    printf '"%s"' "$value"
}

unit_environment() {
    local variable
    for variable in XDG_CONFIG_HOME XDG_STATE_HOME; do
        if [[ -n ${!variable:-} ]]; then
            printf 'Environment=%s\n' "$(systemd_quote "$variable=${!variable}")"
        fi
    done
}

install_bridge_unit() {
    local python=$app_dir/uv-tools/spacenav-ws/bin/python
    {
        cat <<UNIT
$installed_header
[Unit]
Description=Akita SpaceMouse Onshape bridge
StartLimitIntervalSec=0

[Service]
Type=exec
ExecStartPre=$(systemd_quote ":$python") -B $(systemd_quote "$app_dir/driver.py") socket
ExecStart=$(systemd_quote ":$python") -B $(systemd_quote "$app_dir/onshape_bridge.py")
Restart=always
RestartSec=5s
UNIT
        unit_environment
        printf '\n[Install]\nWantedBy=default.target\n'
    } > "$temp_dir/$bridge_service"

    mkdir -p -- "${bridge_unit%/*}"
    install -m 0644 "$temp_dir/$bridge_service" "$bridge_unit"
    if ! systemctl --user enable "$bridge_unit" || ! systemctl --user restart "$bridge_service"; then
        fail "Could not enable and start the Onshape bridge. See journalctl --user -u $bridge_service."
    fi
}

install_desktop_units() {
    local unit program description argument
    for unit in "$lcd_service" "$tray_service"; do
        if [[ $unit == "$tray_service" ]]; then
            program=tray.py
            description='Akita SpaceMouse tray icon'
            argument=
        else
            program=spacepilot_display.py
            description='Akita SpaceMouse LCD stream'
            argument=' --saved-notifications'
        fi
        {
            cat <<UNIT
$installed_header
[Unit]
Description=$description
PartOf=graphical-session.target

[Service]
Type=exec
ExecStart=:/usr/bin/python3 -B $(systemd_quote "$app_dir/$program")$argument
Restart=on-failure
RestartSec=4s
UNIT
            unit_environment
            printf '\n[Install]\nWantedBy=graphical-session.target\n'
        } > "$temp_dir/$unit"
        install -m 0644 "$temp_dir/$unit" "$unit_dir/$unit"
    done
    systemctl --user enable "$tray_unit" || fail "Could not enable the SpaceMouse tray."
    if systemctl --user is-active --quiet "$lcd_service"; then
        systemctl --user restart "$lcd_service"
    fi
    if systemctl --user is-active --quiet graphical-session.target; then
        systemctl --user restart "$tray_service"
    fi
}

desktop_string() {
    local value=$1
    value=${value//\\/\\\\}
    value=${value//$'\n'/\\n}
    value=${value//$'\r'/\\r}
    value=${value//$'\t'/\\t}
    printf '%s' "$value"
}

desktop_quote() {
    local value=$1
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    value=${value//\$/\\\$}
    value=${value//\`/\\\`}
    value=${value//%/%%}
    # The desktop entry parser unescapes the entire value before parsing Exec arguments.
    printf '"%s"' "$(desktop_string "$value")"
}

install_settings_launcher() {
    {
        cat <<DESKTOP
$installed_header
[Desktop Entry]
Type=Application
Name=SpaceMouse Settings
Comment=Configure SpaceMouse buttons and speed for Onshape
Icon=$(desktop_string "$app_dir/icons/akita-spacemouse.png")
Categories=Settings;HardwareSettings;
Keywords=SpaceMouse;SpacePilot;3Dconnexion;Onshape;CAD;
Terminal=false
StartupNotify=true
DESKTOP
        local python
        python=$(system_python) || fail "Python 3 is missing."
        printf 'Exec='
        if [[ -n ${XDG_CONFIG_HOME:-} ]]; then
            printf '/usr/bin/env %s ' "$(desktop_quote "XDG_CONFIG_HOME=$XDG_CONFIG_HOME")"
        fi
        printf '%s -B %s\n' "$(desktop_quote "$python")" "$(desktop_quote "$app_dir/settings.py")"
    } > "$temp_dir/$desktop_id"

    mkdir -p -- "${settings_launcher%/*}"
    install -m 0644 "$temp_dir/$desktop_id" "$settings_launcher"
}

restore_distro_driver() {
    if [[ $(os_family) == freebsd ]]; then
        restore_freebsd_driver "$1"
        return
    fi
    local dry_run=$1 binary backup exec_start was_active=false
    local binaries=()
    for binary in "$daemon_dir"/spacenavd-*; do
        if [[ -f $binary && ! -L $binary && ${binary##*/} =~ ^spacenavd-[0-9]+(\.[0-9]+)+$ ]]; then
            binaries+=("$binary")
        fi
    done

    if [[ -e $override || -L $override ]]; then
        binary=$(sed -n 's/^ExecStart=\(.*\) -d$/\1/p' "$override")
        [[ ! -L $override && $binary == "$daemon_dir"/spacenavd-* ]] \
            && cmp -s "$override" <(printf '[Service]\nType=simple\nPIDFile=\nExecStart=\nExecStart=%s -d\n' "$binary") \
            || fail "The systemd override has local edits at $override."
        [[ -x /usr/bin/spacenavd ]] || fail "Install the distro spacenavd package before restoring its service."
        printf 'Restore the distro spacenavd service by removing %s\n' "$override"
        if ! "$dry_run"; then
            temp_dir=$(mktemp -d)
            trap cleanup_install EXIT
            backup=$temp_dir/override.conf
            cp -- "$override" "$backup"
            if systemctl is-active --quiet "$service"; then
                was_active=true
            fi
            sudo unlink -- "$override"
            if ! reload_distro_driver "$was_active"; then
                sudo install -m 0644 "$backup" "$override"
                sudo systemctl daemon-reload
                if "$was_active"; then sudo systemctl restart "$service"; fi
                fail "Could not restore the distro service. Reinstated the previous override."
            fi
        fi
    fi
    if ! "$dry_run" && (( ${#binaries[@]} )); then
        exec_start=$(systemctl show -p ExecStart --value "$service") \
            || fail "Could not determine which daemon the systemd service uses."
        [[ $exec_start != *"$daemon_dir/"* ]] \
            || fail "A systemd override still uses the local daemon in $daemon_dir."
    fi
    for binary in "${binaries[@]}"; do
        printf 'Remove %s\n' "$binary"
        if ! "$dry_run"; then sudo unlink -- "$binary"; fi
    done
    if ! "$dry_run" && [[ -d $daemon_dir ]]; then
        remove_empty_dir "$daemon_dir" root
    fi
}

activate_freebsd_driver() {
    local name=$1 other=
    # Preserve the port's configuration when switching to the upstream daemon.
    if [[ ! -e /etc/spnavrc && -f /usr/local/etc/spnavrc ]]; then
        sudo cp -p -- /usr/local/etc/spnavrc /etc/spnavrc
    fi
    case $name in
        akita_spacenavd) other=spacenavd ;;
        spacenavd)
            if [[ -f $freebsd_rc ]]; then
                other=akita_spacenavd
            fi
            sudo sysrc spacenavd_config=/etc/spnavrc >/dev/null \
                || fail "Could not point spacenavd at /etc/spnavrc."
            ;;
        *) fail "Unknown driver service $name." ;;
    esac
    if [[ -n $other ]]; then
        sudo service "$other" stop >/dev/null 2>&1 || true
        sudo sysrc "${other}_enable=NO" >/dev/null || true
    fi
    printf 'Enabling %s at boot.\n' "$name"
    sudo sysrc "${name}_enable=YES" >/dev/null || fail "Could not enable $name."
    sudo service "$name" restart && wait_for_socket \
        || fail "Could not start $name. See $freebsd_driver_log."
}

restore_freebsd_driver() {
    local dry_run=$1 binary
    local binaries=()
    for binary in "$daemon_dir"/spacenavd-*; do
        if [[ -f $binary && ! -L $binary && ${binary##*/} =~ ^spacenavd-[0-9]+(\.[0-9]+)+$ ]]; then
            binaries+=("$binary")
        fi
    done
    if [[ -e $freebsd_rc || -L $freebsd_rc ]]; then
        owns_file "$freebsd_rc" || fail "$freebsd_rc is managed outside this installer."
        [[ -x /usr/local/bin/spacenavd ]] || fail "Install the package spacenavd before restoring its service."
        printf 'Restore the package spacenavd service by removing %s\n' "$freebsd_rc"
        if ! "$dry_run"; then
            activate_freebsd_driver spacenavd
            sudo unlink -- "$freebsd_rc"
        fi
    fi
    for binary in "${binaries[@]}"; do
        printf 'Remove %s\n' "$binary"
        if ! "$dry_run"; then sudo unlink -- "$binary"; fi
    done
    if ! "$dry_run" && [[ -d $daemon_dir ]]; then
        remove_empty_dir "$daemon_dir" root
    fi
}

reload_distro_driver() {
    sudo systemctl daemon-reload || return
    if "$1"; then
        sudo systemctl restart "$service" && wait_for_socket
    fi
}

uninstall() {
    local dry_run=false purge=false restore=false units_removed=false file argument unit
    local launcher=$bin_dir/spacemouse
    local tool=$app_dir/uv-tools/spacenav-ws
    for argument in "$@"; do
        case $argument in
            --dry-run) dry_run=true ;;
            --purge) purge=true ;;
            --restore-driver) restore=true ;;
            -h|--help)
                printf '%s\n' 'Usage: spacemouse uninstall [--dry-run] [--purge] [--restore-driver]' \
                    'Remove the settings app, launcher, tray, LCD stream, and bridge. --purge also removes saved profiles and the installed service agreement.' \
                    '--restore-driver switches any installer-managed upstream daemon back to the distro package.'
                return ;;
            *) fail "Unknown uninstall option $argument. See spacemouse uninstall --help." ;;
        esac
    done
    [[ $EUID != 0 ]] || fail "Run uninstall as the desktop user who installed SpaceMouse."
    if ! "$dry_run" && [[ -d $data_dir ]]; then lock_installation; fi
    [[ ! -L $app_dir && ( $purge == false || ! -L $config_dir ) ]] \
        || fail "The SpaceMouse data or config directory is a symbolic link."
    if "$dry_run"; then printf 'Dry run\n'; fi
    if "$restore"; then restore_distro_driver "$dry_run"; fi

    if [[ $(os_family) == freebsd ]]; then
        local autostart name
        for name in tray bridge; do
            if ! "$dry_run"; then
                stop_user_service "$name"
            fi
            autostart=$(autostart_dir)/spacemouse-$name.desktop
            if owns_file "$autostart"; then
                printf 'Disable and remove the service in %s\n' "$autostart"
                if ! "$dry_run"; then
                    unlink -- "$autostart"
                fi
            fi
        done
        if ! "$dry_run"; then
            stop_user_service lcd
        fi
    else
        for unit in "$tray_unit" "$lcd_unit" "$bridge_unit"; do
            if owns_file "$unit"; then
                printf 'Disable and remove the service in %s\n' "$unit"
                if ! "$dry_run"; then
                    systemctl --user disable --now "${unit##*/}"
                    unlink -- "$unit"
                    units_removed=true
                fi
            fi
        done
        if "$units_removed"; then
            systemctl --user daemon-reload
        fi
    fi

    if owns_file "$settings_launcher"; then
        printf 'Remove the SpaceMouse Settings menu entry in %s\n' "$settings_launcher"
        if ! "$dry_run"; then unlink -- "$settings_launcher"; fi
    fi

    if [[ -f "$app_dir/.installed" || $(readlink -- "$launcher" 2>/dev/null) == "$app_dir/spacemouse" ]]; then
        printf 'Remove the launcher and isolated bridge in %s\n' "$app_dir"
        if ! "$dry_run"; then
            if [[ ( -f "$tool/uv-receipt.toml" || -f "$tool/.spacemouse-venv" ) && ! -L $tool && ! -L "$app_dir/uv-tools" ]]; then
                python3 -c 'from shutil import rmtree; import sys; rmtree(sys.argv[1])' "$tool"
                if [[ -f "$app_dir/uv-tools/.lock" && ! -s "$app_dir/uv-tools/.lock" ]]; then
                    unlink -- "$app_dir/uv-tools/.lock"
                fi
                if cmp -s "$app_dir/uv-tools/.gitignore" <(printf '*'); then
                    unlink -- "$app_dir/uv-tools/.gitignore"
                fi
            fi
            if [[ ! -L "$app_dir/bin" && $(readlink -- "$app_dir/bin/spacenav-ws" 2>/dev/null) == "$tool/bin/spacenav-ws" ]]; then
                unlink -- "$app_dir/bin/spacenav-ws"
            fi
            if [[ $(readlink -- "$launcher" 2>/dev/null) == "$app_dir/spacemouse" ]]; then
                unlink -- "$launcher"
            fi
            for file in "${app_files[@]}" .installed; do
                if [[ $file == icons/* && -L "$app_dir/icons" ]]; then continue; fi
                if [[ -f "$app_dir/$file" || -L "$app_dir/$file" ]]; then
                    unlink -- "$app_dir/$file"
                fi
            done
            for file in "$app_dir/bin" "$app_dir/uv-tools" "$app_dir/icons" "$app_dir"; do
                remove_empty_dir "$file"
            done
        fi
    else
        printf 'No installed SpaceMouse launcher found.\n'
    fi
    if "$purge"; then
        printf 'Remove saved button profiles, motion speeds, LCD settings, and the service agreement in %s\n' "$config_dir"
        if ! "$dry_run"; then
            for file in "$config_dir"/{buttons.json,buttons.lock,speeds.json,speeds.lock,lcd-snapshot.png,lcd-notifications,agreement.json}; do
                if [[ -f $file || -L $file ]]; then unlink -- "$file"; fi
            done
            remove_empty_dir "$config_dir"
        fi
    fi
}

wait_for_socket() {
    local attempt
    for ((attempt = 0; attempt < 30; attempt++)); do
        if python3 "$source_dir/driver.py" socket 2>/dev/null; then
            return 0
        fi
        sleep 0.2
    done
    return 1
}

if [[ ${1:-} == --uninstall ]]; then
    shift
    uninstall "$@"
    exit 0
fi

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    printf '%s\n' 'Usage: spacemouse install' \
        'Install or update the driver, Onshape bridge, settings app, and tray icon.' \
        'On Linux, starts the driver at boot and the bridge and tray at sign-in.' \
        'On FreeBSD, enables the spacenavd rc service and starts the bridge and tray when the desktop session starts.' \
        'Run as your desktop user. The installer uses sudo, or doas on FreeBSD, for system packages and services.'
    exit 0
fi
[[ $# == 0 ]] || fail "Usage: spacemouse install"
[[ $EUID != 0 ]] || fail "Run this installer as your desktop user. It uses sudo for system changes."
case $(os_family) in
    linux)
        [[ -d /run/systemd/system ]] || fail "Automatic installation requires Linux with systemd."
        [[ -r /etc/os-release ]] || fail "Cannot determine the Linux distribution."
        ;;
    freebsd)
        command -v pkg >/dev/null 2>&1 || fail "FreeBSD setup requires pkg."
        ;;
    *) fail "Automatic installation supports Linux with systemd and FreeBSD." ;;
esac
mkdir -p -- "$data_dir"
lock_installation
[[ ! -L $app_dir && ! -L "$app_dir/icons" ]] || fail "The SpaceMouse data or icons directory is a symbolic link."
managed_files=("$settings_launcher")
if [[ $(os_family) == freebsd ]]; then
    managed_files+=("$(autostart_dir)/spacemouse-bridge.desktop" "$(autostart_dir)/spacemouse-tray.desktop")
else
    managed_files+=("$bridge_unit" "$tray_unit" "$lcd_unit")
fi
for file in "${managed_files[@]}"; do
    if [[ -e $file || -L $file ]]; then
        owns_file "$file" || fail "$file already exists and is managed outside this installer."
    fi
done
if [[ -e "$bin_dir/spacemouse" || -L "$bin_dir/spacemouse" ]]; then
    [[ $(readlink -- "$bin_dir/spacemouse") == "$app_dir/spacemouse" ]] \
        || fail "$bin_dir/spacemouse already exists. Move it aside to install this launcher."
fi

if [[ $(os_family) == freebsd ]]; then
    manager=(pkg install -y)
    runtime_packages=(ca_root_nss curl bash python3 xdg-utils gtk3 gtk4 libayatana-appindicator)
    build_packages=(gmake pkgconf libX11 libXi libXext libXtst)
    package_installed() { pkg info -e "$1" >/dev/null 2>&1; }
else
    # shellcheck source=/dev/null
    . /etc/os-release
    case " ${ID:-} ${ID_LIKE:-} " in
        *' arch '*)
            manager=(pacman -S --needed)
            runtime_packages=(ca-certificates curl python spacenavd python-gobject gtk4 libusb python-cairo libayatana-appindicator)
            build_packages=(gcc make libx11 libxtst)
            package_installed() { pacman -Q "$1" >/dev/null 2>&1; }
            ;;
        *' debian '*|*' ubuntu '*)
            manager=(apt-get install)
            runtime_packages=(ca-certificates curl python3 spacenavd python3-gi gir1.2-gtk-4.0 libusb-1.0-0 python3-gi-cairo gir1.2-ayatanaappindicator3-0.1)
            build_packages=(build-essential libx11-dev libxtst-dev)
            package_installed() { [[ $(dpkg-query -W -f='${Status}' "$1" 2>/dev/null) == 'install ok installed' ]]; }
            ;;
        *' fedora '*)
            manager=(dnf install)
            runtime_packages=(ca-certificates curl python3 spacenavd python3-gobject gtk4 libusb1 python3-cairo libayatana-appindicator-gtk3)
            build_packages=(gcc make libX11-devel libXtst-devel)
            package_installed() {
                # Fedora also provides the curl command in curl-minimal.
                rpm -q "$1" >/dev/null 2>&1 || { [[ $1 == curl ]] && command -v curl >/dev/null; }
            }
            ;;
        *) fail "Automatic setup supports Arch, Debian, Ubuntu, Fedora, and their derivatives." ;;
    esac
fi

install_packages() {
    local package
    local missing=()
    for package in "$@"; do
        if ! package_installed "$package"; then
            missing+=("$package")
        fi
    done
    if (( ${#missing[@]} )); then
        if [[ ${manager[0]} == apt-get ]]; then
            sudo apt-get update
        fi
        sudo "${manager[@]}" "${missing[@]}"
    fi
}

daemon_version() {
    local output
    [[ -n ${1:-} && -x $1 ]] || return 0
    output=$("$1" -V 2>/dev/null) || return 0
    if [[ $output =~ ^spacenavd[[:space:]]+([0-9]+(\.[0-9]+)+)$ ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
    fi
}

version_at_least() {
    [[ -n $1 && $(printf '%s\n' "$1" "$2" | sort -V | tail -n 1) == "$1" ]]
}

use_upstream_daemon() {
    local binary=$daemon_dir/spacenavd-$version
    if [[ $(daemon_version "$binary") != "$version" ]]; then
        printf 'Building spacenavd %s from the verified upstream release.\n' "$version"
        install_packages "${build_packages[@]}"
        download "$archive_url" -o "$temp_dir/spacenavd.tar.gz"
        verify_sha256 "$checksum" "$temp_dir/spacenavd.tar.gz" \
            || fail "The spacenavd download did not match its release checksum."
        mkdir "$temp_dir/source"
        tar -xzf "$temp_dir/spacenavd.tar.gz" -C "$temp_dir/source" --strip-components=1
        (
            cd "$temp_dir/source"
            if [[ $(os_family) == freebsd ]]; then
                # Ports headers and libraries live under /usr/local, outside the compiler defaults.
                export CFLAGS="-I/usr/local/include${CFLAGS:+ $CFLAGS}"
                export CPPFLAGS="-I/usr/local/include${CPPFLAGS:+ $CPPFLAGS}"
                export LDFLAGS="-L/usr/local/lib${LDFLAGS:+ $LDFLAGS}"
                export PKG_CONFIG_PATH="/usr/local/libdata/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
                export MAKE=gmake
            fi
            ./configure --cfgdir=/etc
            if [[ $(os_family) == freebsd ]]; then
                gmake -j"$(make_jobs)"
            else
                make -j"$(make_jobs)"
            fi
        )
        [[ $(daemon_version "$temp_dir/source/spacenavd") == "$version" ]] \
            || fail "The built spacenavd does not report version $version."
        sudo install -d -m 0755 "$daemon_dir"
        sudo install -m 0755 "$temp_dir/source/spacenavd" "$binary"
    fi

    if [[ $(os_family) == freebsd ]]; then
        install_freebsd_rc "$binary"
        return
    fi

    cat > "$temp_dir/override.conf" <<UNIT
[Service]
Type=simple
PIDFile=
ExecStart=
ExecStart=$binary -d
UNIT
    if cmp -s "$temp_dir/override.conf" "$override"; then
        return
    fi
    if [[ -e $override ]]; then
        cp -- "$override" "$temp_dir/previous.conf"
    fi
    sudo install -d -m 0755 "${override%/*}"
    sudo install -m 0644 "$temp_dir/override.conf" "$override"
    if sudo systemctl daemon-reload && sudo systemctl restart "$service" && wait_for_socket; then
        return
    fi

    printf 'The upstream daemon did not start. Restoring the previous service configuration.\n' >&2
    if [[ -e "$temp_dir/previous.conf" ]]; then
        sudo install -m 0644 "$temp_dir/previous.conf" "$override"
    else
        sudo rm -- "$override"
    fi
    sudo systemctl daemon-reload
    sudo systemctl restart "$service"
    fail "Could not start spacenavd $version. See journalctl -u $service."
}

download() {
    curl --proto '=https' --proto-redir '=https' --fail --silent --show-error \
        --location --retry 2 --connect-timeout 10 --max-time 120 "$@"
}

distro_spacenavd() {
    if [[ -x /usr/bin/spacenavd ]]; then
        printf '%s\n' /usr/bin/spacenavd
    elif [[ -x /usr/local/bin/spacenavd ]]; then
        printf '%s\n' /usr/local/bin/spacenavd
    fi
}

install_spacenavd_package() {
    if package_installed spacenavd || package_installed spacenavd-devel; then
        return
    fi
    # The stable port may be named spacenavd. The published port is spacenavd-devel.
    if ! sudo pkg install -y spacenavd; then
        sudo pkg install -y spacenavd-devel || fail "Could not install the spacenavd package."
    fi
}

freebsd_pkg_suffix() {
    /usr/local/bin/python3 -c 'import sys; print(f"py{sys.version_info[0]}{sys.version_info[1]}")'
}

install_freebsd_runtime() {
    local suffix
    install_packages "${runtime_packages[@]}"
    install_spacenavd_package
    /usr/local/bin/python3 -c 'import sys; raise SystemExit(sys.version_info < (3, 11))' \
        || fail "The Onshape bridge requires Python 3.11 or newer."
    suffix=$(freebsd_pkg_suffix) || fail "Python 3 from pkg did not run."
    install_packages "${suffix}-pygobject"
    # spacenavd discovers USB devices through /dev/uhid*.
    if sudo kldload -n uhid; then
        sudo sysrc kld_list+=uhid >/dev/null
    else
        printf 'USB SpaceMouse input requires the FreeBSD uhid driver.\n' >&2
    fi
}

# spacenav-ws requires NumPy >= 2.2.5 and SciPy >= 1.15.2. PyPI publishes no FreeBSD wheels.
freebsd_science_ready() {
    "$1" - <<'PY'
import numpy
import scipy

def parse(text):
    parts = []
    for piece in text.split(".")[:3]:
        digits = ""
        for character in piece:
            if character.isdigit():
                digits += character
            else:
                break
        parts.append(int(digits or "0"))
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts)

ready = parse(numpy.__version__) >= (2, 2, 5) and parse(scipy.__version__) >= (1, 15, 2)
raise SystemExit(0 if ready else 1)
PY
}

freebsd_gfortran() {
    local candidate
    if command -v gfortran >/dev/null 2>&1; then
        command -v gfortran
        return
    fi
    for candidate in /usr/local/bin/gfortran[0-9]*; do
        if [[ -x $candidate && ${candidate##*/} =~ ^gfortran[0-9]+$ ]]; then
            printf '%s\n' "$candidate"
            return
        fi
    done
    return 1
}

install_freebsd_science_toolchain() {
    local compiler
    install_packages openblas pkgconf
    compiler=$(freebsd_gfortran) || true
    if [[ -z $compiler ]]; then
        install_packages gcc || fail "Could not install a Fortran compiler for SciPy."
        compiler=$(freebsd_gfortran) || fail "Could not find gfortran after installing the compiler."
    fi
    export FC=$compiler F77=$compiler F90=$compiler
    export FFLAGS="${FFLAGS:+$FFLAGS }-std=legacy"
    export PKG_CONFIG_PATH="/usr/local/libdata/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
    export CFLAGS="-I/usr/local/include${CFLAGS:+ $CFLAGS}"
    export LDFLAGS="-L/usr/local/lib${LDFLAGS:+ $LDFLAGS}"
}

install_freebsd_rc() {
    local binary=$1
    if [[ -e $freebsd_rc || -L $freebsd_rc ]]; then
        owns_file "$freebsd_rc" || fail "$freebsd_rc is managed outside this installer."
    fi
    sudo install -d -m 0755 /usr/local/etc/rc.d
    cat > "$temp_dir/akita_spacenavd" <<RC
#!/bin/sh
# Installed by Akita SpaceMouse
# PROVIDE: akita_spacenavd
# REQUIRE: LOGIN
# KEYWORD: shutdown

. /etc/rc.subr

name=akita_spacenavd
rcvar=akita_spacenavd_enable
pidfile=/var/run/spacenavd.pid
command="$binary"

load_rc_config \$name

: \${akita_spacenavd_enable:="NO"}
: \${akita_spacenavd_config:="/etc/spnavrc"}

command_args="-v -c \$akita_spacenavd_config -p \$pidfile"

run_rc_command "\$1"
RC
    sudo install -m 0755 "$temp_dir/akita_spacenavd" "$freebsd_rc"
}

install_freebsd_bridge_packages() {
    local python=$1 mode=$2
    local pip_options=(--disable-pip-version-check)
    # Use the pkg versions of native extensions when possible and explicitly
    # keep a WebSocket backend when omitting Uvicorn's optional accelerators.
    if [[ $mode == source ]]; then
        "$python" -m pip install "${pip_options[@]}" 'numpy>=2.2.5' 'scipy>=1.15.2' || return 1
    fi
    "$python" -m pip install "${pip_options[@]}" \
        'fastapi>=0.115.12' 'typer>=0.15.2' 'uvicorn>=0.34.2' 'websockets>=10.4' || return 1
    "$python" -m pip install "${pip_options[@]}" --upgrade --no-deps spacenav-ws
}

install_freebsd_bridge() {
    local tool=$app_dir/uv-tools/spacenav-ws python suffix
    python=/usr/local/bin/python3
    [[ -x $python ]] || fail "Python 3 from pkg is missing."
    suffix=$(freebsd_pkg_suffix) || fail "Python 3 from pkg did not run."
    # Binary modules come from pkg. PyPI has no FreeBSD wheels for NumPy or SciPy.
    install_packages \
        "${suffix}-numpy" "${suffix}-scipy" "${suffix}-fastapi" "${suffix}-pip" \
        "${suffix}-uvicorn" "${suffix}-typer" "${suffix}-websockets"
    # The venv sees both pip and the native dependencies from pkg.
    if [[ -r /usr/local/etc/ssl/cert.pem ]]; then
        export SSL_CERT_FILE=/usr/local/etc/ssl/cert.pem
    elif [[ -r /etc/ssl/cert.pem ]]; then
        export SSL_CERT_FILE=/etc/ssl/cert.pem
    fi
    mkdir -p -- "$app_dir/uv-tools"
    if [[ -d $tool && ! -f $tool/pyvenv.cfg ]] || \
        { [[ -f $tool/pyvenv.cfg ]] && ! grep -qx 'include-system-site-packages = true' "$tool/pyvenv.cfg"; }; then
        rm -rf -- "$tool"
    fi
    if [[ ! -x $tool/bin/python ]] || ! "$tool/bin/python" -m pip --version >/dev/null 2>&1; then
        "$python" -m venv --system-site-packages --without-pip "$tool" \
            || fail "Could not create the Onshape bridge environment."
    fi
    printf 'Installing the latest spacenav-ws bridge.\n'
    if freebsd_science_ready "$tool/bin/python"; then
        install_freebsd_bridge_packages "$tool/bin/python" packages \
            || fail "Could not install spacenav-ws."
    else
        printf 'The FreeBSD NumPy or SciPy package is older than the Onshape bridge requires.\n'
        printf 'Compiling them from source. This can take a long time.\n'
        install_freebsd_science_toolchain
        install_freebsd_bridge_packages "$tool/bin/python" source \
            || fail "Could not install spacenav-ws. The source build of NumPy or SciPy failed."
    fi
    (cd "$source_dir" && "$tool/bin/python" -c '
import scipy
import onshape_bridge
from uvicorn.protocols.websockets.auto import AutoWebSocketsProtocol

raise SystemExit(AutoWebSocketsProtocol is None)
') \
        || fail "The Onshape bridge dependencies could not be loaded."
    printf 'venv\n' > "$tool/.spacemouse-venv"
    mkdir -p -- "$app_dir/bin"
    if [[ ! -e $app_dir/bin/spacenav-ws ]]; then
        ln -s -- "$tool/bin/spacenav-ws" "$app_dir/bin/spacenav-ws"
    fi
}

install_freebsd_loopback() {
    local aliases
    if ifconfig lo0 inet | awk -v address="$bridge_host" '$1 == "inet" && $2 == address { found = 1 } END { exit !found }'; then
        return
    fi
    # FreeBSD only lets the HTTPS bridge bind to addresses assigned to lo0.
    aliases=$(sudo sysrc -in ifconfig_lo0_aliases || true)
    if [[ " $aliases " != *" inet $bridge_host/32 "* ]]; then
        sudo sysrc "ifconfig_lo0_aliases=${aliases:+$aliases }inet $bridge_host/32" >/dev/null \
            || fail "Could not save the Onshape loopback address in rc.conf."
    fi
    sudo ifconfig lo0 inet "$bridge_host/32" alias \
        || fail "Could not add the Onshape loopback address $bridge_host to lo0."
}

install_freebsd_session() {
    local name destination variable
    mkdir -p -- "$(autostart_dir)"
    for name in bridge tray; do
        destination=$(autostart_dir)/spacemouse-$name.desktop
        {
            printf '%s\n' "$installed_header"
            cat <<DESKTOP
[Desktop Entry]
Type=Application
Version=1.0
Name=Akita SpaceMouse $name
Comment=Start SpaceMouse when the desktop session starts
Terminal=false
DESKTOP
            printf 'Exec=/usr/bin/env '
            for variable in XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME; do
                if [[ -n ${!variable:-} ]]; then
                    printf '%s ' "$(desktop_quote "$variable=${!variable}")"
                fi
            done
            printf '%s service start %s\n' "$(desktop_quote "$app_dir/spacemouse")" "$name"
        } > "$temp_dir/spacemouse-$name.desktop"
        install -m 0644 "$temp_dir/spacemouse-$name.desktop" "$destination"
    done
    stop_user_service bridge
    start_user_service bridge || fail "Could not start the Onshape bridge. See $(state_dir)/bridge.log."
    "$app_dir/spacemouse" serve --no-browser >/dev/null
    stop_user_service tray
    if [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
        start_user_service tray || fail "Could not start the SpaceMouse tray. See $(state_dir)/tray.log."
    fi
    if running_service_pidfile lcd >/dev/null; then
        stop_user_service lcd
        start_user_service lcd || fail "Could not restart the SpaceMouse LCD stream. See $(state_dir)/lcd.log."
    fi
}

if [[ $(os_family) == freebsd ]]; then
    install_freebsd_runtime
else
    install_packages "${runtime_packages[@]}"
fi
temp_dir=$(mktemp -d)
trap cleanup_install EXIT

printf 'Checking the latest upstream spacenavd release.\n'
download https://api.github.com/repos/FreeSpacenav/spacenavd/releases/latest -o "$temp_dir/release.json" \
    || fail "Could not check the FreeSpacenav release on GitHub. Check your connection and retry."
release=$(python3 - "$temp_dir/release.json" <<'PY'
import json
import re
import sys

with open(sys.argv[1], encoding="utf-8") as metadata:
    release = json.load(metadata)
tag = release.get("tag_name", "")
if not re.fullmatch(r"v[0-9]+(?:\.[0-9]+)+", tag):
    sys.exit("Could not identify the latest stable spacenavd version.")
version = tag[1:]
name = f"spacenavd-{version}.tar.gz"
url = f"https://github.com/FreeSpacenav/spacenavd/releases/download/{tag}/{name}"
for asset in release["assets"]:
    digest = re.fullmatch(r"sha256:([0-9a-f]{64})", asset.get("digest") or "")
    if asset.get("browser_download_url") == url and digest:
        print(version, url, digest[1])
        break
else:
    sys.exit(f"No verifiable source archive was published for spacenavd {version}.")
PY
)
read -r version archive_url checksum <<< "$release"

# If a newer distro package is available, it takes effect through the normal
# package manager. Retain any previously selected upstream binary.
driver_marker=$override
driver_binary=/usr/bin/spacenavd
driver_log_hint='journalctl -u spacenavd.service'
if [[ $(os_family) == freebsd ]]; then
    driver_marker=$freebsd_rc
    driver_binary=$(distro_spacenavd)
    driver_log_hint=$freebsd_driver_log
fi
if [[ ! -e $driver_marker ]] && version_at_least "$(daemon_version "$driver_binary")" "$version"; then
    printf 'The distribution package already provides spacenavd %s or newer.\n' "$version"
else
    use_upstream_daemon
fi
if [[ $(os_family) == freebsd ]]; then
    if [[ -f $freebsd_rc ]]; then
        activate_freebsd_driver akita_spacenavd
    else
        activate_freebsd_driver spacenavd
    fi
elif ! systemctl is-enabled --quiet "$service" || ! systemctl is-active --quiet "$service"; then
    sudo systemctl enable --now "$service" || fail "Could not enable spacenavd. See $driver_log_hint."
fi
wait_for_socket || fail "The Onshape socket did not become available. See $driver_log_hint."

if [[ $(os_family) == freebsd ]]; then
    install_freebsd_bridge
    install_freebsd_loopback
else
    if command -v uv >/dev/null; then
        uv=$(command -v uv)
    else
        uv=$bin_dir/uv
        if [[ ! -x $uv ]]; then
            printf 'Installing uv for %s.\n' "$(id -un)"
            download https://astral.sh/uv/install.sh -o "$temp_dir/uv-install.sh"
            UV_INSTALL_DIR="$bin_dir" UV_NO_MODIFY_PATH=1 sh "$temp_dir/uv-install.sh"
        fi
    fi
    printf 'Installing the latest spacenav-ws bridge.\n'
    UV_TOOL_DIR="$app_dir/uv-tools" UV_TOOL_BIN_DIR="$app_dir/bin" \
        "$uv" --quiet tool install --upgrade --python '>=3.11' spacenav-ws
fi

install -d -m 0755 "$app_dir/icons" "$bin_dir"
for file in "${app_files[@]}"; do
    if [[ ! "$source_dir/$file" -ef "$app_dir/$file" ]]; then
        mode=0644
        if [[ -x "$source_dir/$file" ]]; then mode=0755; fi
        install -m "$mode" "$source_dir/$file" "$app_dir/$file"
    fi
done
touch -- "$app_dir/.installed"
if [[ ! -L "$bin_dir/spacemouse" ]]; then
    ln -s -- "$app_dir/spacemouse" "$bin_dir/spacemouse"
fi
install_settings_launcher
if [[ $(os_family) == freebsd ]]; then
    install_freebsd_session
else
    install_bridge_unit
    install_desktop_units
fi

python3 -B "$app_dir/diagnostics.py" log "install finished $(<"$app_dir/VERSION")" || true
printf '\nInstalled Akita SpaceMouse for Linux %s.\n' "$(<"$app_dir/VERSION")"
if [[ $(os_family) == freebsd ]]; then
    printf 'spacenavd starts at boot. The Onshape bridge and the tray start when you sign in to the desktop.\n'
    if [[ $(sysctl -n hw.usb.usbhid.enable 2>/dev/null || true) == 1 ]]; then
        printf 'If spacenavd cannot detect your USB device, see the FreeBSD USB driver setup in the README.\n'
    fi
    if ! id -Gn "$(id -un)" | grep -qw operator; then
        printf 'For the SpacePilot Pro LCD, see the FreeBSD USB permissions in the SpaceMouse README.\n'
    fi
else
    printf 'The Onshape bridge and the SpaceMouse tray start automatically when you sign in.\n'
fi
printf 'Open SpaceMouse Settings from your applications menu to configure buttons and speed.\n'
printf 'For first-time Onshape setup, run ./spacemouse to open the bridge test page.\n'
printf 'After setup, run spacemouse onshape or %q onshape.\n' "$bin_dir/spacemouse"
printf 'Use spacemouse doctor to check your device and spacemouse --help for all commands.\n'
