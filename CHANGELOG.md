# Changelog

## v1.1.0 — 2026-12-13

- Preview support for FreeBSD 14 or newer. The installer uses pkg, an rc service for spacenavd, and desktop autostart for the bridge and tray. NumPy and SciPy come from pkg when those packages are new enough for the bridge.
- Start the Onshape bridge and KDE Plasma UFO tray automatically at sign-in.
- Use the GTK 4 settings app to save button mappings and motion speed by model for SpaceMouse, SpacePilot, and SpaceNavigator devices.
- Show live Onshape controls, pinned Onshape or FreeCAD snapshots, and optional KDE notifications on the SpacePilot Pro LCD.
- Open settings and snapshots or start and stop the LCD stream from the tray menu.

## v1.0.3 — 2026-11-22

- Added SKUs, model ASM-LNX-CE, service terms, and the steps for quoting and issuing a service agreement.
- Added signed service agreements. Akita checks workstation seats and included time when a support bundle is accepted. The Community Edition stays unlocked.
- Added a local launcher log, a bridge crash log, and `spacemouse support bundle` for the spacenavd journal and matching core-dump list.

## v1.0.2 — 2026-11-22

- Published business rates for setup, fleet deployment, and support in the United States, Canada, and the European Union.
- Documented what each paid service includes, how tax is quoted, and that the Community Edition stays GPL-3.0-only.

## v1.0.1 — 2026-11-22

- Licensed the Community Edition under GPLv3.
- Added contact information for paid setup, fleet deployment, and support.

## v1.0.0 — 2026-11-22

First official Akita Engineering release.

- One-command setup for systemd-based Arch, Debian, Ubuntu, Fedora, and compatible distributions.
- Onshape launcher and local bridge with complete event reads and clean handling of daemon disconnects.
- Live diagnostics and tuning for sensitivity, dead zone, and axis inversion.
- Separate SpacePilot Pro and SpaceMouse Pro button profiles with editable assignments.
- Uninstall preview, optional profile removal, and restoration of the distro driver after an upstream install.
- Browser setup for Onshape, Layerling, and Tinkercad.
