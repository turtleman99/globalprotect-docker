#!/usr/bin/env bash
# Install the persistent gpagent log-tail launchd job for the current user.
#
# Same TCC workaround as install-snapshot-job.sh: copies the script to
# ~/.local/bin so launchd (sandboxed) can execute it.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE="$SCRIPT_DIR/com.gpdocker.logtail.plist"
SCRIPT_SRC="$SCRIPT_DIR/tail-gpagent-log.sh"

LAUNCH_AGENTS="$HOME/Library/LaunchAgents"
LOG_DIR="$HOME/Library/Logs"
INSTALL_BIN="$HOME/.local/bin"
SCRIPT_PATH="$INSTALL_BIN/gpdocker-tail-gpagent-log.sh"
PLIST_DST="$LAUNCH_AGENTS/com.gpdocker.logtail.plist"
LABEL="com.gpdocker.logtail"

if [ ! -x "$SCRIPT_SRC" ]; then
    echo "ERROR: $SCRIPT_SRC not found or not executable" >&2
    exit 1
fi

mkdir -p "$LAUNCH_AGENTS" "$LOG_DIR" "$INSTALL_BIN"

cp "$SCRIPT_SRC" "$SCRIPT_PATH"
chmod +x "$SCRIPT_PATH"

sed -e "s|__SCRIPT_PATH__|$SCRIPT_PATH|g" \
    -e "s|__LOG_DIR__|$LOG_DIR|g" \
    "$TEMPLATE" > "$PLIST_DST"

launchctl unload "$PLIST_DST" 2>/dev/null || true
launchctl load "$PLIST_DST"

echo "Installed launchd job: $LABEL"
echo "  plist: $PLIST_DST"
echo "  script: $SCRIPT_PATH (copied from $SCRIPT_SRC)"
echo "  gpagent logs: $HOME/Library/Logs/gpdocker-snapshots/gpagent-YYYYMMDD.log"
echo "  job stdout/err: $LOG_DIR/gpdocker-logtail.{out,err}.log"
echo
echo "Verify: launchctl list | grep $LABEL"
echo "Uninstall: launchctl unload $PLIST_DST && rm $PLIST_DST $SCRIPT_PATH"
