#!/usr/bin/env bash
# Install the llama.cpp SYCL start scripts and systemd units for the current
# user. The unit files in systemd/ are written for the user "hal9000aiml";
# this renders them for whoever runs it, so no path has to be edited by hand.
#
# Usage:
#   sudo ./install_llama_services.sh            # install, do not enable
#   sudo ./install_llama_services.sh --enable   # install and enable at boot
#
# Prerequisites (not installed by this script, it only warns):
#   - llama.cpp SYCL build at /opt/llama.cpp/llama-sycl-build
#   - the GGUF files named in start_*.sh under /mnt/models
set -euo pipefail

TEMPLATE_USER="hal9000aiml"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNIT_DIR="${UNIT_DIR:-/etc/systemd/system}"   # override for testing
ENABLE=false
[[ "${1:-}" == "--enable" ]] && ENABLE=true

if [[ $EUID -ne 0 && "$UNIT_DIR" == "/etc/systemd/system" ]]; then
    echo "ERROR: run with sudo: sudo ./install_llama_services.sh" >&2
    exit 1
fi
REAL_USER="${SUDO_USER:-$(id -un)}"
if [[ "$REAL_USER" == "root" ]]; then
    echo "ERROR: run with sudo from your normal account, not as root directly." >&2
    exit 1
fi
REAL_HOME="${TARGET_HOME:-$(getent passwd "$REAL_USER" | cut -d: -f6)}"
if [[ -z "$REAL_HOME" || ! -d "$REAL_HOME" ]]; then
    echo "ERROR: no home directory found for '${REAL_USER}'" >&2
    exit 1
fi

for script in start_gemma.sh start_coder.sh start_fast.sh start_pentest.sh; do
    install -m 755 "$SRC_DIR/$script" "$REAL_HOME/$script"
    [[ $EUID -eq 0 ]] && chown "$REAL_USER:" "$REAL_HOME/$script"
    model=$(sed -n 's/^ *--model \([^ ]*\).*/\1/p' "$SRC_DIR/$script" | head -1)
    if [[ -n "$model" && ! -f "$model" ]]; then
        echo "WARNING: $script expects $model, which does not exist yet."
    fi
done

units=()
for unit in "$SRC_DIR"/systemd/llama-*.service; do
    name=$(basename "$unit")
    sed -e "s#^User=${TEMPLATE_USER}\$#User=${REAL_USER}#" \
        -e "s#/home/${TEMPLATE_USER}/#${REAL_HOME}/#g" \
        "$unit" > "$UNIT_DIR/$name"
    chmod 644 "$UNIT_DIR/$name"
    if grep -q "$TEMPLATE_USER" "$UNIT_DIR/$name"; then
        echo "ERROR: $name still references ${TEMPLATE_USER} after rendering." >&2
        exit 1
    fi
    units+=("$name")
done
echo "Installed for ${REAL_USER}: ${units[*]}"

if [[ ! -x /opt/llama.cpp/llama-sycl-build/bin/llama-server ]]; then
    echo "WARNING: /opt/llama.cpp/llama-sycl-build/bin/llama-server not found."
    echo "         Build llama.cpp with the SYCL backend before starting the units."
fi

if [[ "$UNIT_DIR" == "/etc/systemd/system" ]]; then
    systemctl daemon-reload
    if [[ "$ENABLE" == "true" ]]; then
        systemctl enable "${units[@]}"
        echo "Enabled at boot. Start now with: sudo systemctl start ${units[*]}"
    else
        echo "Not enabled. Enable with: sudo systemctl enable --now ${units[*]}"
    fi
fi
