#!/usr/bin/env bash
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAILED=0

for test_file in "$TEST_DIR"/*.test.sh; do
    [ -f "$test_file" ] || continue
    echo "Running $(basename "$test_file")"
    if bash "$test_file"; then
        echo "  PASS"
    else
        echo "  FAIL"
        FAILED=$((FAILED + 1))
    fi
done

[ "$FAILED" -eq 0 ] || exit 1
