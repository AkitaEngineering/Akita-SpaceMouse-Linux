# SPDX-License-Identifier: GPL-3.0-only
"""KDE StatusNotifierItem for SpaceMouse settings and the LCD stream."""

import os
from pathlib import Path
import ssl
import subprocess
import sys
import urllib.error
import urllib.request

try:
    import gi

    gi.require_version("Gtk", "3.0")
    gi.require_version("AyatanaAppIndicator3", "0.1")
    from gi.repository import AyatanaAppIndicator3 as Indicator, Gio, GLib, Gtk
except (ImportError, ValueError) as error:
    sys.exit(f"The SpaceMouse tray requires Ayatana AppIndicator. Run spacemouse install. {error}")

from lcd_state import notifications_enabled, set_notifications_enabled


APP_DIR = Path(__file__).resolve().parent
SYSTEMD = "org.freedesktop.systemd1"
BRIDGE_UNIT = "spacemouse-bridge.service"
LCD_UNIT = "spacemouse-lcd.service"
LCD_RUNNING = ("active", "activating", "reloading")
BRIDGE_URL = "https://127.51.68.120:8181/3dconnexion/nlproxy"


def on_freebsd():
    return sys.platform.startswith("freebsd")


def state_directory():
    root = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    return Path(root) / "spacemouse"


def pid_alive(name):
    # Keep this in step with service_pidfile in service.sh.
    pidfile = state_directory() / f"{name}.supervisor.pid"
    try:
        return subprocess.run(
            ["/usr/bin/pgrep", "-q", "-L", "-F", str(pidfile)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        ).returncode == 0
    except OSError:
        return False


def bridge_accepts_clients():
    context = ssl._create_unverified_context()
    opener = urllib.request.build_opener(
        urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=context),
    )
    try:
        with opener.open(BRIDGE_URL, timeout=1) as response:
            return response.status < 400
    except urllib.error.HTTPError as error:
        return error.code < 400
    except (OSError, ValueError):
        return False


def unit_proxy(path, interface):
    return Gio.DBusProxy.new_for_bus_sync(
        Gio.BusType.SESSION, Gio.DBusProxyFlags.NONE, None, SYSTEMD, path, f"{SYSTEMD}.{interface}", None,
    )


def unit_state(unit):
    state = unit.get_cached_property("ActiveState")
    return state.get_string() if state is not None else "unknown"


class SpaceMouseTray:
    def __init__(self):
        self.freebsd = on_freebsd()
        if self.freebsd:
            self.manager = None
        else:
            self.manager = unit_proxy("/org/freedesktop/systemd1", "Manager")
            self.manager.call_sync("Subscribe", None, Gio.DBusCallFlags.NONE, 3000, None)
            self.bridge = self.get_unit(BRIDGE_UNIT)
            self.lcd = self.get_unit(LCD_UNIT)

        self.indicator = Indicator.Indicator.new(
            "akita-spacemouse", "akita-spacemouse", Indicator.IndicatorCategory.HARDWARE,
        )
        self.indicator.set_title("Akita SpaceMouse")
        self.indicator.set_icon_theme_path(str(APP_DIR / "icons"))

        menu = Gtk.Menu()
        settings = Gtk.MenuItem(label="Open SpaceMouse Settings")
        settings.connect("activate", self.open_settings)
        menu.append(settings)

        snapshots = Gtk.MenuItem(label="LCD Snapshots…")
        snapshots.connect("activate", self.open_settings, "--lcd")
        menu.append(snapshots)

        self.lcd_toggle = Gtk.MenuItem(label="Start LCD")
        self.lcd_toggle.connect("activate", self.toggle_lcd)
        menu.append(self.lcd_toggle)

        self.notifications = Gtk.CheckMenuItem(label="Show Plasma notifications on LCD")
        self.notifications.set_active(notifications_enabled())
        self.notification_handler = self.notifications.connect("toggled", self.toggle_notifications)
        menu.append(self.notifications)
        menu.append(Gtk.SeparatorMenuItem())

        self.bridge_status = Gtk.MenuItem()
        self.bridge_status.set_sensitive(False)
        menu.append(self.bridge_status)
        self.lcd_status = Gtk.MenuItem()
        self.lcd_status.set_sensitive(False)
        menu.append(self.lcd_status)
        self.error_status = Gtk.MenuItem()
        self.error_status.set_sensitive(False)
        self.error_status.set_no_show_all(True)
        menu.append(self.error_status)
        menu.append(Gtk.SeparatorMenuItem())

        quit_item = Gtk.MenuItem(label="Quit tray")
        quit_item.connect("activate", lambda _item: Gtk.main_quit())
        menu.append(quit_item)
        menu.show_all()
        self.indicator.set_menu(menu)
        self.indicator.set_secondary_activate_target(settings)
        self.refresh()
        self.indicator.set_status(Indicator.IndicatorStatus.ACTIVE)
        if self.freebsd:
            GLib.timeout_add_seconds(2, self.poll)
        else:
            self.bridge.connect("g-properties-changed", self.refresh)
            self.lcd.connect("g-properties-changed", self.refresh)

    def poll(self):
        self.refresh()
        return True

    def service_states(self):
        if bridge_accepts_clients():
            bridge = "active"
        elif pid_alive("bridge"):
            bridge = "activating"
        else:
            bridge = "inactive"
        lcd = "active" if pid_alive("lcd") else "inactive"
        return bridge, lcd

    def service_command(self, *args):
        completed = subprocess.run(
            [str(APP_DIR / "spacemouse"), "service", *args],
            check=False, text=True, capture_output=True, timeout=20,
        )
        if completed.returncode != 0:
            detail = (completed.stderr or completed.stdout).strip()
            raise OSError(detail or f"spacemouse service exited {completed.returncode}.")

    def get_unit(self, name):
        response = self.manager.call_sync(
            "LoadUnit", GLib.Variant("(s)", (name,)), Gio.DBusCallFlags.NONE, 3000, None,
        )
        return unit_proxy(response.unpack()[0], "Unit")

    def refresh(self, *_args):
        if self.freebsd:
            bridge, lcd = self.service_states()
        else:
            bridge = unit_state(self.bridge)
            lcd = unit_state(self.lcd)
        self.bridge_status.set_label(f"Onshape bridge: {bridge}")
        self.lcd_status.set_label(f"LCD stream: {lcd}")
        self.lcd_toggle.set_label("Stop LCD" if lcd in LCD_RUNNING else "Start LCD")
        icon = "akita-spacemouse-ready" if bridge == "active" else "akita-spacemouse-warning"
        self.indicator.set_icon_full(icon, f"Akita SpaceMouse. Onshape bridge: {bridge}.")

    def show_error(self, message):
        print(message, file=sys.stderr)
        self.error_status.set_label(message)
        self.error_status.show()

    def open_settings(self, _item, *args):
        self.error_status.hide()
        if self.freebsd:
            try:
                subprocess.Popen(
                    [sys.executable, "-B", str(APP_DIR / "settings.py"), *args],
                    start_new_session=True, stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                )
            except OSError as error:
                self.show_error(f"Could not open SpaceMouse Settings. {error}")
            return
        try:
            Gio.Subprocess.new(
                ["systemd-run", "--user", "--scope", "--collect", "--quiet", "--",
                 sys.executable, "-B", str(APP_DIR / "settings.py"), *args], Gio.SubprocessFlags.NONE,
            )
        except GLib.Error as error:
            self.show_error(f"Could not open SpaceMouse Settings. {error.message}")

    def change_lcd(self, method):
        self.error_status.hide()
        if self.freebsd:
            try:
                if method == "StopUnit":
                    self.service_command("stop", "lcd")
                else:
                    if method == "RestartUnit":
                        self.service_command("stop", "lcd")
                    self.service_command("start", "lcd")
            except (OSError, subprocess.TimeoutExpired) as error:
                self.show_error(f"LCD command failed. {error}")
            self.refresh()
            return
        self.manager.call(method, GLib.Variant("(ss)", (LCD_UNIT, "replace")),
                          Gio.DBusCallFlags.NONE, 3000, None, self.lcd_command_finished)

    def lcd_command_finished(self, proxy, result, _data=None):
        try:
            proxy.call_finish(result)
        except GLib.Error as error:
            self.show_error(f"LCD command failed. {error.message}")

    def toggle_lcd(self, _item):
        if self.freebsd:
            _bridge, lcd = self.service_states()
        else:
            lcd = unit_state(self.lcd)
        self.change_lcd("StopUnit" if lcd in LCD_RUNNING else "StartUnit")

    def toggle_notifications(self, item):
        self.error_status.hide()
        try:
            set_notifications_enabled(item.get_active())
        except OSError as error:
            with item.handler_block(self.notification_handler):
                item.set_active(notifications_enabled())
            self.show_error(f"Could not save the LCD notification setting. {error}")
            return
        if self.freebsd:
            _bridge, lcd = self.service_states()
        else:
            lcd = unit_state(self.lcd)
        if lcd in LCD_RUNNING:
            self.change_lcd("RestartUnit")


if __name__ == "__main__":
    try:
        if not Gtk.init_check()[0]:
            sys.exit("SpaceMouse tray requires a graphical session.")
        tray = SpaceMouseTray()
        Gtk.main()
    except GLib.Error as error:
        sys.exit(f"Could not run the SpaceMouse tray. {error.message}")
