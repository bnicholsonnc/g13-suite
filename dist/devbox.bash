#!/usr/bin/env bash
# Provision the distrobox build container for g13-suite on Bazzite.
# Creates a Fedora 44 container (matching Bazzite 44's glibc) with the Rust
# toolchain, so binaries built here run natively on the host.
set -euo pipefail

NAME="${1:-g13-dev}"
IMAGE="${G13_DEV_IMAGE:-registry.fedoraproject.org/fedora:44}"

present() {
    distrobox list --no-color 2>/dev/null \
        | awk -F'|' '{gsub(/^ +| +$/, "", $2); print $2}' \
        | grep -qx "$NAME"
}

if present; then
    echo "distrobox '$NAME' already exists"
else
    echo "creating distrobox '$NAME' from $IMAGE ..."
    distrobox create --name "$NAME" --image "$IMAGE" --yes
fi

echo "provisioning build deps in '$NAME' ..."
distrobox enter "$NAME" -- bash -lc '
    set -e
    # gcc/cc linker + pkg-config always needed (pure-Rust crates still link C).
    if ! command -v cc >/dev/null 2>&1; then
        sudo dnf install -y gcc gcc-c++ pkg-config
    fi
    # Rust: prefer an existing toolchain (e.g. host rustup in ~/.cargo/bin), else dnf.
    if ! command -v cargo >/dev/null 2>&1; then
        sudo dnf install -y rust cargo
    fi
    echo "cc:    $(command -v cc)"
    echo "rustc: $(rustc --version)"
    echo "cargo: $(cargo --version)"
'
echo "done. Build with: distrobox enter $NAME -- bash -lc 'cargo build --release'"
