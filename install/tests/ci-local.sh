#!/usr/bin/env bash
# Run the CI checks (.github/workflows/lint.yml) locally in a runner-like environment.
#
# GitHub's ubuntu runner differs from a dev machine in ways that have hidden bugs
# before: GNU awk (gawk) instead of mawk, a bare PATH (no mise shims / Homebrew),
# an empty HOME (no installed mise tools), and GNU parallel for `bats --jobs`. This script reproduces those, then runs the
# same commands as the workflow's `shellcheck` and `test` jobs.
#
# For a byte-for-byte run of the workflow in containers, use `make -f test.mk act`.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

missing=()
command -v gawk >/dev/null 2>&1 || missing+=(gawk)
command -v parallel >/dev/null 2>&1 || missing+=(parallel)
if [[ ${#missing[@]} -gt 0 ]]; then
    echo "❌ Missing runner tools: ${missing[*]}" >&2
    echo "   Install with: sudo apt install -y ${missing[*]}" >&2
    exit 1
fi

# Resolve a tool: PATH first, then mise
find_tool() {
    command -v "$1" 2>/dev/null || mise which "$1" 2>/dev/null || true
}

TMP_BIN="$(mktemp -d)"
# Empty HOME like a fresh runner: no installed mise tools, no personal config
TMP_HOME="$(mktemp -d)"
trap 'rm -rf "$TMP_BIN" "$TMP_HOME"' EXIT

# Tools the workflow installs on the runner (bats, mikefarah yq, mise, check-jsonschema, shellcheck)
for tool in bats yq mise check-jsonschema shellcheck; do
    path="$(find_tool "$tool")"
    if [[ -z "$path" ]]; then
        echo "❌ $tool not found (install with: mise install $tool)" >&2
        exit 1
    fi
    ln -s "$path" "$TMP_BIN/$tool"
done

yq_version="$("$TMP_BIN/yq" --version 2>&1)"
if [[ "$yq_version" != *mikefarah* ]]; then
    echo "❌ yq must be mikefarah/yq v4 (apt's yq is a different tool)" >&2
    exit 1
fi

# Runner's awk is gawk
ln -s "$(command -v gawk)" "$TMP_BIN/awk"

# Bare runner-like environment: only system dirs plus the tools above
run_ci() {
    env -i \
        PATH="$TMP_BIN:/usr/local/bin:/usr/bin:/bin" \
        HOME="$TMP_HOME" TERM="${TERM:-dumb}" CI=true GITHUB_ACTIONS=true \
        "$@"
}

cd "$REPO_DIR"

echo "▶ Job: shellcheck"
find . -type f -name "*.sh" ! -path "*/node_modules/*" ! -path "*/.git/*" -print0 |
    run_ci xargs -0 shellcheck
echo "✅ shellcheck passed"

echo ""
echo "▶ Job: test (awk=$(run_ci awk --version | head -n1))"
run_ci env BATS="$TMP_BIN/bats" make -f test.mk test
echo "✅ test suite passed"
