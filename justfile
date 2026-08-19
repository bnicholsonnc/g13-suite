# g13-suite — task runner (https://just.systems)
#
# Bazzite is an immutable system: build inside a distrobox, install into the
# user's home (no layering, no root daemon). The only `sudo` is the one-time
# install of udev rules.

set shell := ["bash", "-uc"]

DEVBOX := env_var_or_default("G13_DEVBOX", "g13-dev")

# list available recipes
default:
    @just --list

# ---------------------------------------------------------------- dev env ---
# create + provision the Fedora 44 build container
devbox:
    @dist/devbox.bash {{DEVBOX}}

# ---------------------------------------------------------------- build ------
# build the daemon + web UI (workspace members)
build:
    @distrobox enter {{DEVBOX}} -- bash -lc 'cargo build --release'

# build the native egui GUI (excluded from the workspace; needs newer rustc)
build-gui:
    @distrobox enter {{DEVBOX}} -- bash -lc 'cd g13-gui && cargo build --release'

# build everything
build-all: build build-gui

# ------------------------------------------------------------------ test -----
test:
    @distrobox enter {{DEVBOX}} -- bash -lc 'cargo test -p g13-config'

lint:
    @distrobox enter {{DEVBOX}} -- bash -lc 'cargo clippy -- -D warnings'

fmt:
    @distrobox enter {{DEVBOX}} -- bash -lc 'cargo fmt'

# ----------------------------------------------------------------- install ---
# copy built binaries + unit + desktop + icon into the user's home
install-user:
    @dist/install.sh --user

# install udev rules (the only step that needs root; run once)
install-udev:
    @dist/install.sh --udev

# install everything (user files + one-time sudo for udev)
install:
    @dist/install.sh

# ------------------------------------------------------------------ run -------
enable:
    systemctl --user enable --now g13d

start:
    systemctl --user start g13d

restart:
    systemctl --user restart g13d

status:
    systemctl --user status g13d

logs:
    journalctl --user -u g13d -f
