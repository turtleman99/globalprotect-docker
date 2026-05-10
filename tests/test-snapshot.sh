#!/usr/bin/env bash
# Test for scripts/snapshot-net-state.sh
# Verifies the snapshot script produces output containing every required diagnostic section.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SNAPSHOT_SCRIPT="$REPO_ROOT/scripts/snapshot-net-state.sh"

PASS=0
FAIL=0

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local label="$3"
    if echo "$haystack" | grep -qF "$needle"; then
        echo "  PASS: $label"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: $label (missing '$needle')"
        FAIL=$((FAIL + 1))
    fi
}

assert_file_exists() {
    local path="$1"
    local label="$2"
    if [ -f "$path" ]; then
        echo "  PASS: $label"
        PASS=$((PASS + 1))
    else
        echo "  FAIL: $label (missing $path)"
        FAIL=$((FAIL + 1))
    fi
}

echo "Test 1: snapshot script exists and is executable"
assert_file_exists "$SNAPSHOT_SCRIPT" "script file present"
if [ -x "$SNAPSHOT_SCRIPT" ]; then
    echo "  PASS: script is executable"
    PASS=$((PASS + 1))
else
    echo "  FAIL: script not executable"
    FAIL=$((FAIL + 1))
fi

echo
echo "Test 2: snapshot script runs and produces output file"
TMPDIR_OUT="$(mktemp -d)"
trap "rm -rf $TMPDIR_OUT" EXIT
OUTPUT="$("$SNAPSHOT_SCRIPT" "$TMPDIR_OUT" 2>&1)"
RC=$?
if [ "$RC" -eq 0 ]; then
    echo "  PASS: exit code 0"
    PASS=$((PASS + 1))
else
    echo "  FAIL: exit code $RC"
    echo "$OUTPUT"
    FAIL=$((FAIL + 1))
fi

SNAP_FILE="$(ls -t "$TMPDIR_OUT"/*.txt 2>/dev/null | head -1)"
if [ -n "$SNAP_FILE" ] && [ -s "$SNAP_FILE" ]; then
    echo "  PASS: non-empty snapshot file produced ($SNAP_FILE)"
    PASS=$((PASS + 1))
else
    echo "  FAIL: no non-empty snapshot file in $TMPDIR_OUT"
    FAIL=$((FAIL + 1))
fi

echo
echo "Test 3: snapshot contains all required diagnostic sections"
SNAP_CONTENT="$(cat "$SNAP_FILE" 2>/dev/null)"

assert_contains "$SNAP_CONTENT" "=== ROUTING ===" "routing section"
assert_contains "$SNAP_CONTENT" "=== DNS ===" "DNS section"
assert_contains "$SNAP_CONTENT" "=== SOCKETS ===" "sockets section"
assert_contains "$SNAP_CONTENT" "=== INTERFACES ===" "interfaces section"
assert_contains "$SNAP_CONTENT" "=== PF ===" "PF section"
assert_contains "$SNAP_CONTENT" "=== DOCKER ===" "Docker section"
assert_contains "$SNAP_CONTENT" "=== CONNECTIVITY ===" "connectivity test section"
assert_contains "$SNAP_CONTENT" "=== UTUN ===" "utun count section"
assert_contains "$SNAP_CONTENT" "=== MDNS ===" "mDNS section"

echo
echo "Test 4: snapshot contains direct-IP-vs-DNS isolation tests"
assert_contains "$SNAP_CONTENT" "1.1.1.1" "direct IP test (1.1.1.1)"
assert_contains "$SNAP_CONTENT" "github.com" "DNS-name test (github.com)"
assert_contains "$SNAP_CONTENT" "127.0.0.1:8083" "container port-forward test"

echo
echo "Test 5: snapshot has timestamp header"
assert_contains "$SNAP_CONTENT" "TIMESTAMP:" "timestamp header"

echo
echo "Test 6: expanded macOS network coverage"
assert_contains "$SNAP_CONTENT" "scutil --nwi" "network info (scutil --nwi)"
assert_contains "$SNAP_CONTENT" "netstat -s" "protocol stats (netstat -s)"
assert_contains "$SNAP_CONTENT" "netstat -I" "per-interface counters (netstat -I)"
assert_contains "$SNAP_CONTENT" "networksetup" "network services (networksetup)"
assert_contains "$SNAP_CONTENT" "NetworkExtension" "NetworkExtension log section"
assert_contains "$SNAP_CONTENT" "vpnkit" "Docker Desktop vpnkit/vmnet log section"

echo
echo "Test 7: dns-sd capture has portable timeout (no GNU 'timeout' command)"
if grep -q "^[[:space:]]*timeout " "$SNAPSHOT_SCRIPT"; then
    echo "  FAIL: snapshot uses GNU 'timeout' which is absent on macOS"
    FAIL=$((FAIL + 1))
else
    echo "  PASS: no GNU timeout dependency"
    PASS=$((PASS + 1))
fi

echo
echo "===================="
echo "PASS: $PASS"
echo "FAIL: $FAIL"
echo "===================="
exit $FAIL
