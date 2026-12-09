#!/bin/bash
# Downloads the prebuilt tools and SDK that BlackParrot builds and simulates
# with, from the black-parrot-tools and black-parrot-sdk GitHub releases.
#
#   ci/deps.sh <platform> [dir]
#
# Unpacks into <dir> (default: work/deps):
#   <dir>/tools   black-parrot-tools (Verilator, ...)   -> BP_TOOLS_INSTALL_DIR
#   <dir>/sdk     black-parrot-sdk tools (Dromajo, ...) -> BP_SDK_INSTALL_DIR
#   <dir>/riscv   black-parrot-sdk RISC-V programs      -> BP_RISCV_DIR
# TOOLS_TAG and SDK_TAG pick releases; the default is each repo's latest.
set -euo pipefail

platform=$1
top=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
dir=${2:-$top/work/deps}

fetch() { # <repo> <tag> <asset> <dest dir>
    local url
    if [ -n "$2" ]; then
        url=https://github.com/$1/releases/download/$2/$3
    else
        url=https://github.com/$1/releases/latest/download/$3
    fi
    echo "fetching $url"
    rm -rf "$4"
    mkdir -p "$4"
    curl -fsSL --retry 3 "$url" | tar -C "$4" -xz
}

fetch black-parrot/black-parrot-tools "${TOOLS_TAG:-}" "tools-$platform.tar.gz" "$dir/tools"
fetch black-parrot-sdk/black-parrot-sdk "${SDK_TAG:-}" "tools-$platform.tar.gz" "$dir/sdk"
fetch black-parrot-sdk/black-parrot-sdk "${SDK_TAG:-}" riscv.tar.gz "$dir/riscv"

cat <<EOF
Use them with:
  export BP_TOOLS_INSTALL_DIR=$dir/tools
  export BP_SDK_INSTALL_DIR=$dir/sdk
  export BP_RISCV_DIR=$dir/riscv
EOF
