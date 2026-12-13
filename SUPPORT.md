# Support guide

Akita can see logs only after someone on the workstation creates a bundle and sends it. The Community Edition does not phone home. There is no always-on crash collector.

## What this machine can read

```sh
spacemouse support
```

That command reports:

- the local launcher log, `~/.local/state/spacemouse/spacemouse.log`
- the bridge crash log, `~/.local/state/spacemouse/crash.log`
- whether the spacenavd driver log is readable. On Linux that is `journalctl -u spacenavd.service`. On FreeBSD the bundle checks `/var/log/spnavd.log` and the matching lines from `/var/log/messages`
- whether `coredumpctl` lists a core dump for spacenavd, spacemouse, or the Onshape bridge. On FreeBSD the bundle lists matching files under `/var/crash` instead
- whether a service agreement is installed

The launcher log records bridge start, client connect and disconnect, and a failed connection to spacenavd. The crash log receives a Python fatal-error dump when the bridge process hits a low-level crash. Those files start empty until the bridge has run on that version.

The spacenavd driver log is included when it is readable. On Linux the bundle copies the last 400 journal lines. On FreeBSD it copies up to 400 lines from each readable driver log.

## Bridge, tray, and LCD service logs

Run these commands as the desktop user to inspect the services from the current boot.

On Linux:

```sh
spacemouse doctor
journalctl --user -u spacemouse-bridge.service -b
journalctl --user -u spacemouse-tray.service -b
journalctl --user -u spacemouse-lcd.service -b
```

On FreeBSD:

```sh
spacemouse doctor
service spacenavd status
service akita_spacenavd status
```

The bridge, tray, and LCD write `~/.local/state/spacemouse/bridge.log`, `tray.log`, and `lcd.log`.

Include the relevant excerpt when reporting an issue with the tray, LCD stream, or bridge startup. For browser certificates, Fedora driver socket permissions, and SpacePilot Pro USB access, see the README. [Troubleshooting](README.md#troubleshooting)

## Core dumps

Core dump files are not copied. They can contain process memory. The bundle only lists matching crashes. If Akita needs the core, ask the customer to confirm and then send that one file:

```sh
coredumpctl info PID
coredumpctl dump PID --output crash.core
```

## Customer steps

```sh
spacemouse agreement install agreement.json
spacemouse support bundle
```

Email the `.tar.gz` to [info@akitaengineering.com](mailto:info@akitaengineering.com). The archive stays on the workstation until the customer sends it. It holds the version, distribution, kernel, hostname, machine id, doctor output, journal excerpt, local logs, button profile, `/etc/spnavrc` when that file exists, and the agreement.

## Akita desk

Use one Akita login as the desk. The enforcement record is `~/.local/share/spacemouse-desk/ledger.json` on that login. A second empty ledger would count the same workstations again. Back up the `spacemouse-desk` directory with the issuer key.

```sh
spacemouse desk path
spacemouse desk accept ~/Downloads/support-20261201T150000Z.tar.gz
spacemouse desk cases
spacemouse desk close CASE-000001 --minutes 25
```

`accept` saves the bundle and prints one of three results:

- **Covered.** The signature is valid, the date is inside the agreement, the machine id fits in the workstation count, and capped time is left. Exit 0.
- **Refused.** The signature, date, workstation count, or included time failed. The logs are still saved. Exit 1. The software on the customer machine keeps running.
- **Community bundle.** There is no agreement in the archive. The logs are saved and the time is not covered. Exit 3.

Closing a covered case records the minutes. When the agreement caps time, the close is refused if it would pass the remaining minutes. Pilot and rollout time is recorded and is not capped. Included monthly and setup time is spent in actual minutes.

The same bundle file is recorded once. Sending it again prints the existing case id.
