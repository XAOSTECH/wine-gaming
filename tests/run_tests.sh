#!/usr/bin/env bash
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! command -v bats >/dev/null 2>&1; then
    echo "Bats is required to run the test suite. Install it with: sudo apt-get install bats" >&2
    exit 127
fi

exec bats --tap "$TEST_DIR"/*.bats
