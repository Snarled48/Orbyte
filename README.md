# Orbyte

A lightweight desktop companion for KDE Plasma, built with Quickshell. Orbyte
adds a per-display dynamic island with compact and expanded views.

- Spotify/MPRIS playback controls and an optional CAVA audio visualizer
- Workspace and notification previews, battery status, and wallpaper accents
- Configurable appearance, integrations, and power actions

**Orbyte 1.0 artwork note:** Remote Spotify album artwork is temporarily
disabled for security reasons. Spotify playback, controls, track titles,
progress, and CAVA remain fully functional; the album-art area shows the
music-note fallback. Secure remote artwork support is planned for a future
release.

**Initial target:** Fedora KDE Plasma 6 on Wayland. Other distributions,
desktop environments, and Wayland compositors have not been verified.

Orbyte was formerly known as Pocket Dots. To preserve compatibility, existing
installations continue to use the `pocket-dots` Quickshell configuration
identifier, settings paths, autostart filename, and IPC target.

## Screenshots

**Compact island**

![Compact island](./docs/screenshots/compact-island.png)

![Compact Spotify controls](./docs/screenshots/compact%20spotfiy.png)

**Expanded Spotify playback and visualizer**

![Expanded Spotify playback and visualizer](./docs/screenshots/expanded-playback.png)

**Orbyte Settings**

![Orbyte Settings](./docs/screenshots/settings.png)

## Quick start

Install the prerequisites listed below, then run these commands as your normal
user from the project or extracted release directory:

```sh
bash install.sh
qs --no-duplicate --config pocket-dots
```

The installer installs files only; it does not install packages or change
system configuration. Its target is
`$XDG_CONFIG_HOME/quickshell/pocket-dots`, defaulting to
`~/.config/quickshell/pocket-dots`.

### Update

Run the same command to update an existing installation. Current v2 installs
are updated only when managed files still match their recorded SHA-256 hashes;
modified files are preserved and the update stops rather than overwriting them.
For a legacy installation or a v1 ownership manifest, the installer asks for
explicit confirmation before replacing the allowlisted runtime files with the
packaged versions and writing a v2 hash manifest. This migration overwrites
edits to those runtime files, but preserves unrelated files, settings, and
`config/settings.json`. Declining or providing no confirmation makes no
installation changes. A v1 manifest alone is not sufficient for uninstallation.

The installer manages only its explicit runtime file list and records SHA-256
ownership hashes in `.orbyte-managed-files`. Updates are staged before
applying. If an update is interrupted, the next install or maintenance command
recovers from its transaction record before proceeding. Extra files in the
configuration directory are left untouched; conflicting files without an
Orbyte ownership record cause installation to stop.

### Settings and compatibility

The installer never changes
`${XDG_CONFIG_HOME:-$HOME/.config}/pocket-dots/settings.json`, never replaces
an existing `config/settings.json`, and does not enable autostart by default.
It includes the MIT license and this README, but not tests or development-only
files. The `pocket-dots` configuration and settings namespaces are intentionally
retained.

### Uninstall

Uninstall Orbyte with:

```sh
bash install.sh --uninstall
```

Uninstallation removes only regular files whose v2 ownership hashes match.
Modified files, unrelated files, and questionable paths are preserved and
reported; a partial uninstall returns an error. Missing or malformed ownership
manifests fail closed. Empty directories and the installation directory are
left in place. The settings destination and legacy `config/settings.json` are
always preserved.

### Optional autostart

Autostart is disabled by default. Enable or disable it independently of
installation:

```sh
bash install.sh --enable-autostart
bash install.sh --disable-autostart
```

The opt-in entry is created in
`$XDG_CONFIG_HOME/autostart/pocket-dots.desktop` (default
`~/.config/autostart/pocket-dots.desktop`) and launches
`/usr/bin/qs --no-duplicate --config pocket-dots --daemonize`. An existing
entry is never overwritten or claimed; resolve any conflict manually. Orbyte
records ownership and the entry hash separately. Disable or uninstall removes
the entry only while both the ownership record and content hash verify. A
modified, unowned, or questionable entry is preserved.

## Runtime prerequisites

The following package versions were observed in the development environment
(Fedora 45). They record a tested environment, **not minimum supported
versions**. Minimum versions and compatibility outside this environment have
not been established.

| Dependency | Required status and use | Fedora package / observed version |
| --- | --- | --- |
| Quickshell | Required to load the configuration and its Quickshell QML modules. | `quickshell` 0.2.1 |
| Qt 6 QML | Required modules include `QtQuick`, `QtQuick.Controls`, `QtQuick.Layouts`, `QtQuick.Effects`, and `Qt.labs.folderlistmodel`. | `qt6-qtdeclarative` 6.11.2 |
| KDE Plasma / KWin | Initial target desktop; provides the Plasma session, Wayland compositor, Plasma wallpaper configuration, and `org.kde.Shutdown` logout service. | `plasma-workspace` 6.8.3; `kwin` 6.8.3 |
| systemd tools | Required for the power-menu actions: `busctl`, `loginctl`, and `systemctl`. | `systemd` 262.2 |
| GNU core utilities | Required for staged installation, ownership hashing, autostart, and settings migration (`mkdir`, `cp`, `mv`, `rm`, `ln`, `mktemp`, `rmdir`, `sha256sum`). | `coreutils` 9.11 |
| Fedora RPM tooling | Required by the installer to query installed package names; not an application runtime dependency. | `rpm` (version not recorded) |
| Installer helper commands | Required by installer checks (`cmp`, `grep`). | `diffutils`, `grep` |
| Linux procfs | Supplies `/proc/stat` and `/proc/meminfo` to the system monitor. | Provided by the Linux kernel; no separate package |

Optional integrations:

| Dependency | Use | Fedora package / observed version |
| --- | --- | --- |
| CAVA | Audio visualizer; the rest of the interface can run without it. Its input is configured for PulseAudio-compatible audio. | `cava` 0.10.2 |
| UPower service | Battery indicator and low-battery status. | `upower` 1.91.5 |
| MPRIS-compatible player | Playback controls and track metadata; Spotify playback is an optional integration. | Player-dependent; no player version is specified |

Remote artwork is disabled in Orbyte 1.0 for security reasons and is not
fetched; the album-art component displays its music-note fallback. Playback
controls do not depend on artwork.

The installer checks required commands and Fedora package names, then reports
missing dependencies with a suggested `dnf` command. It never installs
packages itself. CAVA and UPower are optional integrations, as is an
MPRIS-compatible media player; missing optional integrations do not block
installation.

These are the package versions observed while developing Orbyte. They do not
establish minimum versions. The existing Quickshell configuration identifier
and settings directory remain `pocket-dots`.

Settings are stored at
`${XDG_CONFIG_HOME:-$HOME/.config}/pocket-dots/settings.json`. On first launch,
if that destination does not exist, Orbyte copies a valid legacy
`config/settings.json` there and leaves the original in place. An existing
destination always takes precedence and is never replaced by migration.

## Development and test prerequisites

The installer tests and application/QML tests are separate suites. Install the
following Fedora packages to run both suites and exercise the installer's
dependency checks:

```sh
sudo dnf install \
  bash coreutils diffutils grep rpm \
  dbus-daemon glib2 python3 python3-dbus-next \
  quickshell qt6-qtdeclarative plasma-workspace kwin systemd
```

The `quickshell` package must be available from an enabled Fedora repository.
The installer tests query the host Fedora RPM package database, but run
installation operations under temporary HOME and XDG directories. They do not
install packages or change the live configuration.

Run each suite from the project directory:

```sh
# Isolated installer and ownership tests
python3 tests/test_installer.py

# Full application, service, and QML suite
python3 tests/run_tests.py
```

The installer suite uses Python's standard library and Bash, and needs the
installer commands and required Fedora packages listed above. The full
application/QML suite uses Python's standard library plus `dbus-next` and the
following external tools:

| Dependency | Test use | Fedora package / observed version |
| --- | --- | --- |
| Python 3 | Test runner and fake services. | `python3` 3.15.2 |
| `dbus-next` | Fake MPRIS D-Bus service; not a runtime dependency. | `python3-dbus-next` 0.2.3 |
| Quickshell `qs` | Runs the isolated QML test harness. | `quickshell` 0.2.1 |
| `gdbus` | Drives the fake MPRIS service during tests. | `glib2` 2.90.1 |
| `dbus-run-session` | Isolates test D-Bus services. | `dbus-daemon` 1.16.4 |
| `cp`, `mkdir` | Used by settings-migration tests. | `coreutils` 9.11 |

The test suite substitutes a fake CAVA executable, so installing CAVA is not
required to run the tests. No Python test framework is used. Python and package
versions above are observed versions only; minimum supported test versions have
not been established.

The runner copies tested services into a temporary Quickshell configuration,
including isolated migration and settings paths under a temporary
`XDG_CONFIG_HOME`, and removes that temporary data when it finishes. It does
not write to the live settings files.

## CI

GitHub Actions runs on pushes and pull requests targeting `main` in the pinned
Fedora 45 container. It checks [`install.sh`](./install.sh) syntax, runs the
installer tests against Fedora's RPM package database, and checks the Git diff
for whitespace errors. The full application/QML suite
([`tests/run_tests.py`](./tests/run_tests.py)) is intentionally not run in CI:
headless virtual KWin does not reliably deliver the Canvas repaints required
by wallpaper sampling. Run the full suite locally in a Fedora KDE Plasma 6
Wayland session.

## Known limitations

- Fedora KDE Plasma 6 on Wayland is the initial tested target; other
  distributions, desktop environments, and Wayland compositors are unverified.
- Remote Spotify artwork is disabled in Orbyte 1.0 for security reasons.
- Run the full QML suite locally in a Fedora KDE Plasma 6 Wayland session.
  Headless virtual KWin does not reliably deliver the Canvas repaints required
  by wallpaper sampling, so CI intentionally excludes that suite.

## License

Orbyte is distributed under the [MIT License](./LICENSE).
Copyright (c) 2026 Snarled48.

## Project structure

- [`shell.qml`](./shell.qml) is the composition root. It creates shared
  services and one island for each connected screen.
- [`components/`](./components/) contains the per-screen island and UI
  components:
  - [`Island.qml`](./components/Island.qml) defines the `PanelWindow`, its
    compact/expanded/power states, and the per-screen layout.
  - [`CompactView.qml`](./components/CompactView.qml) shows the clock or
    compact media controls and visualizer.
  - [`ExpandedView.qml`](./components/ExpandedView.qml) shows expanded media
    controls, track progress, and seeking.
  - [`PowerMenu.qml`](./components/PowerMenu.qml) presents and confirms power
    actions.
  - [`AlbumArt.qml`](./components/AlbumArt.qml) renders the masked album-art
    area and music-note fallback; Orbyte 1.0 does not load remote Spotify
    artwork.
  - [`AudioBars.qml`](./components/AudioBars.qml) renders the six visualizer
    bars.
  - [`MarqueeText.qml`](./components/MarqueeText.qml) scrolls overflowing text
    while its view is active.
- [`services/`](./services/) contains integration and shared-state components:
  - [`Spotify.qml`](./services/Spotify.qml)
  - [`Cava.qml`](./services/Cava.qml)
  - [`PanelWatcher.qml`](./services/PanelWatcher.qml)
  - [`SystemMonitor.qml`](./services/SystemMonitor.qml)
  - [`WallpaperAccent.qml`](./services/WallpaperAccent.qml)
- [`config/Settings.qml`](./config/Settings.qml) loads and persists settings
  using Quickshell's `FileView` and `JsonAdapter`.
- [`config/settings.json`](./config/settings.json) is the legacy settings file
  and default migration source; it is retained after migration.
- [`cava-pocketdots.conf`](./cava-pocketdots.conf) configures CAVA.

## Shared state and multiple displays

The root `ShellRoot` in [`shell.qml`](./shell.qml) creates one shared
`Settings`, `Spotify`, `Cava`, `PanelWatcher`, `SystemMonitor`, and clock
instance. `Variants` uses `Quickshell.screens` to create one
[`Island.qml`](./components/Island.qml) `PanelWindow` per connected display.
Each island owns its own expanded and power-menu state; service data and
settings are shared across islands.

Each island reports whether its expanded progress row is visible. The root
stores those reports by screen name, aggregates them, and passes the result to
Spotify as `positionViewVisible`. Islands report their initial state, changes,
and a hidden state on destruction. Thus Spotify's shared position timer can
run when any display shows the progress row, and stop when none do. CAVA's
shared levels are passed to each island for display.

## Services and integrations

### Spotify and MPRIS

[`Spotify.qml`](./services/Spotify.qml) searches Quickshell's MPRIS players for
a Spotify player by its D-Bus name, identity, or desktop entry. It exposes
track metadata, playback capabilities, position, and control methods to the
views. The service retains MPRIS artwork metadata separately from its display
source; the display source remains empty in Orbyte 1.0 until secure local
artwork support is implemented. Actions are gated by the capabilities
reported by the player. Seeking is clamped to the track duration.

Position updates use MPRIS `positionChanged` notifications and a 500 ms refresh
timer. The timer runs only when a player and track are available, playback is
active, position is supported, the island is visible, and at least one display
reports a visible progress row. Showing the row also triggers an immediate
position refresh.

### CAVA visualizer

The root activates [`Cava.qml`](./services/Cava.qml) only when the visualizer
and Spotify are enabled, Spotify is playing, and the island is not hidden.
This shared process is not limited to expanded mode. It runs CAVA with
[`cava-pocketdots.conf`](./cava-pocketdots.conf), which selects Pulse input,
raw stdout output, six bars, and a 24 Hz frame rate. The service parses the
six values in each frame, normalizes them to the range 0–1, and shares them
with every island. Levels are cleared when the process stops.

Unexpected exits and failed starts are retried only while the visualizer should
remain active. Recovery is bounded to five attempts with delays of 0.5, 1, 2,
4, and 8 seconds. The retry count resets after a stable 10-second run. An
intentional stop does not trigger recovery. Quickshell owns the `Process`
child, so it is stopped when Quickshell exits or reloads.

### PanelWatcher IPC contract

[`PanelWatcher.qml`](./services/PanelWatcher.qml) is the IPC entry point for
state supplied by external desktop helpers; it does not itself monitor KDE
panels. Its stable target is `island`. Call it with Quickshell's IPC command,
for example:

```sh
qs ipc -c pocket-dots call island setHidden false
```

The supported functions are:

| Function | Arguments | Behavior |
| --- | --- | --- |
| `setHidden` | `hidden: bool` | Hides or shows all islands. Hiding also closes expanded and power-menu states. |
| `setPanelOffset` | `screenName: string`, `offset: int` | Stores a non-negative offset for that display; used when `followPanel` is enabled. |
| `setWorkspace` | `screenName: string`, `workspaceName: string` | Stores the workspace per display. A changed name shows a toast for 2.2 seconds; names are limited to 40 characters. |
| `setNotification` | `appName: string`, `summary: string` | Shows a preview for 3 seconds. The app name is limited to 40 characters and the whitespace-normalized summary to 160. |

Empty screen names are rejected for panel-offset and workspace updates.
Notification fields are normalized and given fallback text when empty. External
helpers should retain the `island` target and these function names and argument
types when upgrading.

### Other services

- [`SystemMonitor.qml`](./services/SystemMonitor.qml) reads the UPower display
  device and exposes battery percentage and low-battery state.
- [`WallpaperAccent.qml`](./services/WallpaperAccent.qml) reads Plasma's
  desktop applet configuration, resolves the wallpaper assigned to each
  display, and samples it for an accent color. It falls back to the configured
  accent color when no usable sample is available.
- [`Settings.qml`](./config/Settings.qml) watches `settings.json`; adapter
  changes are written back to that file.

Power actions are dispatched by `shell.qml` through Quickshell's detached
command helper. The supported actions are lock, suspend, logout, restart, and
shutdown.
