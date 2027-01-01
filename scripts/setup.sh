#!/usr/bin/env bash
# Per-workspace setup for the Arch environment image: the toolchain packages are
# baked into the base snapshot, so refresh the Go module cache if the checkout
# changed and verify the build dependencies are present.
set -euo pipefail
cd "$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"

if [ -f services/data-service/go.mod ]; then
    (cd services/data-service && go mod download)
fi

./tools/kosctl doctor
