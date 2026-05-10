#!/usr/bin/env bash
# Test for scripts/tail-gpagent-log.sh
#
# Validates the script is well-formed and produces a daily-rotated log
# file when given a fake docker binary.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LOGTAIL="$REPO_ROOT/scripts/tail-gpagent-log.sh"

PASS=0
FAIL=0

ok()   { echo "  PASS: $1"; PASS=$((PASS + 1)); }
bad()  { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

echo "Test 1: script exists, executable, syntax-valid"
[ -f "$LOGTAIL" ] && ok "file present" || bad "file missing"
[ -x "$LOGTAIL" ] && ok "executable" || bad "not executable"
bash -n "$LOGTAIL" 2>&1 && ok "bash syntax valid" || bad "bash syntax error"

echo
echo "Test 2: script writes daily-rotated log when fed via fake docker"
TMPDIR_OUT="$(mktemp -d)"
FAKE_BIN="$(mktemp -d)"
trap "rm -rf $TMPDIR_OUT $FAKE_BIN" EXIT

# Fake docker: ps lists our chosen container; logs emits 3 lines and exits.
cat > "$FAKE_BIN/docker" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    ps) echo "test-container" ;;
    logs)
        echo "line-one"
        echo "line-two"
        echo "line-three"
        ;;
esac
EOF
chmod +x "$FAKE_BIN/docker"

# Portable timeout: macOS has no `timeout` binary by default. Run in
# background and kill if still alive after 5s.
PATH="$FAKE_BIN:$PATH" "$LOGTAIL" test-container "$TMPDIR_OUT" >/dev/null 2>&1 &
LOGTAIL_PID=$!
for _ in 1 2 3 4 5; do
    sleep 1
    kill -0 "$LOGTAIL_PID" 2>/dev/null || break
done
kill "$LOGTAIL_PID" 2>/dev/null || true
wait "$LOGTAIL_PID" 2>/dev/null || true

LOG_FILE="$(ls "$TMPDIR_OUT"/gpagent-*.log 2>/dev/null | head -1)"
if [ -n "$LOG_FILE" ] && [ -s "$LOG_FILE" ]; then
    ok "daily-rotated log created: $(basename "$LOG_FILE")"
else
    bad "no log file in $TMPDIR_OUT"
fi

if [ -n "$LOG_FILE" ] && grep -q "line-one" "$LOG_FILE"; then
    ok "log content matches docker output"
else
    bad "log missing expected content"
fi

# Filename pattern: gpagent-YYYYMMDD.log
if [ -n "$LOG_FILE" ] && echo "$(basename "$LOG_FILE")" | grep -Eq '^gpagent-[0-9]{8}\.log$'; then
    ok "filename matches gpagent-YYYYMMDD.log pattern"
else
    bad "filename does not match expected pattern"
fi

echo
echo "===================="
echo "PASS: $PASS"
echo "FAIL: $FAIL"
echo "===================="
exit $FAIL
