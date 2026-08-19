# DESIGN.md — g13-suite on Bazzite

How this package is integrated to run seamlessly on Bazzite (Fedora Atomic /
Kinoite). The goal is a **zero-root, zero-layering** install: the daemon runs as
the logged-in user, binaries live under `~/.local`, and the only system-level
change is a one-time set of udev rules.

## Goals & constraints

Bazzite is an immutable, OSTree-based desktop:

- `/usr` is read-only and managed by `rpm-ostree`. **Do not** layer packages or
  drop files in `/usr` as part of normal operation.
- `/usr/local` is a writable bind target (`/usr/local -> /var/usrlocal`), but we
  don't need it — everything fits in the user's home.
- **SELinux is enforcing.** Any file/device access that works under DAC can still
  be denied by SELinux, so device access is verified, not assumed.
- There is no system Rust toolchain. Builds happen in a **distrobox** container.

## Architecture

```
                 ┌───────────────────────────── host (faris) ─────────────────────────────┐
                 │                                                                        │
  keypad evdev ──┤  grab ──► g13d (user systemd service, ~/.local/bin/g13d)              │
  thumbstick  ───┤  grab ──►   ├─► re-emit keys      ──► uinput ──► "G13 Virtual Keyboard"│
                 │             ├─► re-emit analog    ──► uinput ──► "G13 Virtual Gamepad" │
  LED sysfs     ◄─┤  write ────┤── set_color/mkey (group-writable via udev rule)          │
  LCD (raw USB) ◄─┤  USBDEVFS_BULK EP 0x02 (group-writable via udev rule)                │
                 │                                                                        │
  g13-gui        ─┘  read/write ~/.config/g13d/config.toml; restart the user daemon      │
                 └────────────────────────────────────────────────────────────────────────┘
```

### Daemon: user systemd service

`dist/g13d.service` is a **user** unit (installed to `~/.config/systemd/user/`),
not a root system service. Rationale:

- `faris` is already a member of the `input` group, and the udev rules make the
  devices (`/dev/input/event*`, `/dev/uinput`, the LED, and the raw USB node)
  group-writable — so no root is required at runtime.
- User services have **no systemd device cgroup** (`DeviceAllow`) to fight; the
  only gate on the raw-USB LCD write is file ownership + SELinux.
- `WantedBy=default.target` starts the daemon at graphical login. (If the LCD
  should render before login, `loginctl enable-linger faris` can be set.)

### Config: per-user, no pkexec

The config moved from `/etc/g13d/config.toml` to `~/.config/g13d/config.toml`
(`g13_config::default_path()`, honouring `$XDG_CONFIG_HOME` and `$G13_CONFIG`).
This means the GUI and web UI **write directly** and reload via
`systemctl --user restart g13d` — no `pkexec`, no root, no prompts.
`/etc/g13d/config.toml` remains as `g13_config::SYSTEM_PATH` for shared/root
setups that pass it explicitly.

## Install map

| Source | Destination | Privilege |
|--------|-------------|-----------|
| `target/release/g13d` | `~/.local/bin/g13d` | user |
| `target/release/g13-config-ui` | `~/.local/bin/g13-config-ui` | user |
| `g13-gui/target/release/g13-gui` | `~/.local/bin/g13-gui` | user |
| `dist/g13-config` (web UI launcher) | `~/.local/bin/g13-config` | user |
| `dist/g13d.service` | `~/.config/systemd/user/g13d.service` | user |
| `dist/g13-gui.desktop` | `~/.local/share/applications/g13-gui.desktop` | user |
| `dist/g13-icon.png` | `~/.local/share/icons/hicolor/512x512/apps/g13-icon.png` | user |
| `dist/config.toml` | `~/.config/g13d/config.toml` (only if absent) | user |
| `dist/99-g13.rules` | `/etc/udev/rules.d/99-g13.rules` | **sudo (once)** |
| `dist/99-g13-leds.rules` | `/etc/udev/rules.d/99-g13-leds.rules` | **sudo (once)** |
| `dist/99-g13-usb.rules` | `/etc/udev/rules.d/99-g13-usb.rules` | **sudo (once)** |

## Device / access matrix

| Resource | Node | DAC | SELinux type | How access is granted |
|----------|------|-----|--------------|-----------------------|
| Keypad events | `/dev/input/eventN` | `root:input 0660` | `input_event_device_t` | `input` group membership |
| Thumbstick events | `/dev/input/eventN` | `root:input 0660` | `input_event_device_t` | `input` group membership |
| uinput (emit virtual kbd/gamepad) | `/dev/uinput` | `root:input 0660` | `uinput_device_t` | `99-g13.rules` sets `GROUP=input` |
| RGB backlight + M-key LEDs | `/sys/class/leds/g13:*` | `root:root 0644` | `sysfs_t` | `99-g13-leds.rules` chgrp/chmod to `input:664` |
| LCD (raw USB) | `/dev/bus/usb/BBB/DDD` | `root:root 0664` | `usb_device_t` | `99-g13-usb.rules` sets `GROUP=input` on `046d:c21c` |

The `input` group membership is the key: it is what turns the whole daemon
rootless. SELinux is the remaining risk (see below) — the user domain
(`unconfined_t`) is expected to have `sysfs_t` write and `usb_device_t` access,
but this is verified on first run.

## Build pipeline

1. `dist/devbox.bash` creates a `g13-dev` distrobox from `fedora:44` (matching
   Bazzite 44's glibc) and installs the Rust toolchain via `dnf`.
2. `just build` / `just build-gui` compile inside the container. Because the
   container's glibc matches the host, the resulting binaries run natively on
   Bazzite — no runtime container needed.
3. `just install` copies the binaries + unit + desktop entry into the home
   directory and runs the one-time `sudo` udev install.

The workspace is pure Rust: `evdev` 0.12 dropped its `libudev` dependency, so no
`pkg-config`/`libudev-devel` is required at build time.

## Alternatives considered

- **Root system service** (the original design): works, but requires root at
  install/upgrade and a systemd `DeviceAllow` allow-list that silently broke the
  raw-USB LCD write (the node is char `usb_device`, major 189). Rejected in favour
  of the user service, which sidesteps the cgroup device controller entirely.
- **Podman / Quadlet container**: consistent with the host's CoreOS+Podman
  preference, but a hardware daemon needs `--device` passthrough for evdev,
  uinput, the LED sysfs, and raw USB — fragile, and SELinux labels on the passed
  devices complicate it further. Not worth it for a single binary.
- **rpm-ostree layer / COPR RPM**: most "native" but every update is a reboot
  (layering) or an out-of-band repo (RPM), and it puts us back in `/usr`. Overkill.
- **Flatpak**: no sane way to grant raw evdev/uinput/USB access. Non-starter.

## Open risks / future work

- **SELinux**: if the user-domain writes to `sysfs_t` or `usb_device_t` are
  denied, ship a small policy module (installed once via `sudo semodule -i`) under
  `dist/`. Not needed until an AVC denial is actually observed.
- **Steam/Proton**: SteamInput may grab the "G13 Virtual Gamepad" in gamepad
  thumbstick mode (WoW). Unchanged from upstream; may need a SteamInput profile.
- **Pre-login LCD**: optional `loginctl enable-linger` for the LCD to run at the
  login manager.
