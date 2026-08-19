# AGENTS.md — g13-suite project context

Guidance for any coding agent working in this repository. Human-specific notes
live in `CLAUDE.md`; the Bazzite integration design is in `DESIGN.md`.

## What this is

Full-featured Linux support for the Logitech G13 gaming keypad, built **on top of
the in-kernel `lg-g15` driver** (kernel 6.19+). The G13 shows up as ordinary input
devices; there is **no libusb** in the hot path. A daemon reads the keypad and
thumbstick via evdev and re-emits clean events through uinput.

## Repo layout

| Path | What it is |
|------|------------|
| `g13-config/` | Shared config model (serde), TOML load/save, `backlight.rs` (RGB + M-key LED sysfs control). Library used by everything. |
| `g13d/` | The daemon: grabs the keypad/thumbstick evdev devices, re-emits via uinput, handles true-hold passthrough, profile layers, thumbstick modes, backlight, and the LCD system monitor. |
| `g13-config-ui/` | Localhost web configurator (`tiny_http`), fallback UI. |
| `g13-gui/` | **Native egui configurator (primary UI)**. Excluded from the workspace (`exclude = ["g13-gui"]`) so the rest builds on older toolchains; builds standalone. |
| `dist/` | systemd unit, udev rules, sample config, launcher script, desktop entry, icon, devbox bootstrap. |
| `justfile` | Task runner: build / install / run / test / lint. |

## Build / test

The host is Bazzite (immutable, no system Rust). Build inside the `g13-dev`
distrobox (see `dist/devbox.bash`); the workspace is pure Rust (`evdev` 0.12 has
**no** libudev dependency, so no `libudev-dev`/`pkg-config` is required).

```sh
just devbox                                  # create + provision build container
just build            # daemon + web UI (workspace): cargo build --release
just build-gui        # native egui GUI (g13-gui/target/release/g13-gui)
just build-all        # both
just test             # config round-trip test
just lint             # clippy -D warnings
just fmt              # cargo fmt
```

Direct equivalents: `distrobox enter g13-dev -- cargo build --release` and
`distrobox enter g13-dev -- bash -c 'cd g13-gui && cargo build --release'`.

## Install / run (user-service model)

The daemon runs as a **user** systemd service (no root daemon). One-time `sudo`
is only for the udev rules.

```sh
just install-user    # binaries -> ~/.local/bin, unit -> ~/.config/systemd/user, config -> ~/.config/g13d/config.toml
just install-udev    # 3 udev rules -> /etc/udev/rules.d (needs sudo)
just enable          # systemctl --user enable --now g13d
just logs            # journalctl --user -u g13d -f
```

Config lives at `~/.config/g13d/config.toml` (`g13_config::default_path()`,
honouring `$XDG_CONFIG_HOME` and `$G13_CONFIG`). `/etc/g13d/config.toml`
(`g13_config::SYSTEM_PATH`) is still supported if passed explicitly.

## Hardware facts (verified against the real device)

- Input device names: `Logitech G13 Gaming Keypad` (keypad), `Logitech G13 Thumbstick`
  (stick). Event numbers renumber per boot — find devices **by name**, not `eventN`.
- Keypad evdev codes: **G1..G22 = KEY_MACRO1..22 = 656..677** (`G_n = 655 + n`).
  M-keys: `MR=0x2b0`, `M1=0x2b3`, `M2=0x2b4`, `M3=0x2b5`; `L1..L4=0x2b8..0x2bb`.
  Keypad reports clean press(1)/release(0), **no autorepeat**.
- Thumbstick: `ABS_X`/`ABS_Y` 0..255 (centre ~128); buttons `BTN_THUMB`/`BTN_THUMB2`/
  `BTN_BASE`/`BTN_BASE2`. Also exposes a `js0` joystick node.
- Backlight LED: `/sys/class/leds/g13:rgb:kbd_backlight` — multicolor,
  `multi_index = "red green blue"`, set via `multi_intensity` + `brightness`.
- M-key indicator LEDs: `g13:red:macro_preset_{1,2,3}`, `g13:red:macro_record`.
- LCD (160×43 monochrome) is driven by **raw USB** (`/dev/bus/usb/BBB/DDD`,
  `USBDEVFS_BULK` on endpoint `0x02`), NOT hidraw. `find_usb_device()` locates
  `046d:c21c` under `/sys/bus/usb/devices`.

## Config format

```toml
[profiles.default]
color = "255,128,0"            # optional RGB backlight for this profile
[profiles.default.keys]
G15 = "SPACE"                 # held while pressed; chords like "LEFTCTRL+1"
[thumbstick]
mode = "keys"                 # keys = WASD/backpedal | gamepad = analog | off
deadzone = 50
up="W" down="S" left="A" right="D"
[profile_keys]
M1 = "default"                # M-keys switch profiles
```

Gotcha: `toml 0.5` serialization requires value fields **before** table fields —
`Profile.color` is declared before `Profile.keys` for that reason. Do not reorder.

## Conventions

- `BTreeMap` everywhere for deterministic TOML output.
- Bindings are plain strings (`"KEY name"` or `"A+B"` chords); all true-hold.
- `evdev::Key` names are case-insensitive; `output_key()` tries `KEY_<name>` then
  raw `<name>`. `source_code()` parses the G/M/L tokens above.
- Comment style: section separators (`// ====`), doc comments on modules.
- Rust toolchain: recent stable is fine (egui is pinned to `=0.29.1`, whose MSRV
  is low; the target machine used rustc 1.96).

## Bazzite specifics

- Immutable `/usr` (rpm-ostree); `/usr/local` is writable (symlink → `/var/usrlocal`).
- **SELinux is enforcing** — the user daemon writes `sysfs_t` (LEDs) and
  `usb_device_t` (LCD). If a denial appears, check `sudo ausearch -m avc -ts recent`.
- The user must be in the `input` group (the udev rules grant `input` access to
  uinput, the LED, and the raw USB node).
- WoW is launched via Steam Proton; SteamInput may grab the virtual gamepad in
  "gamepad" thumbstick mode.
