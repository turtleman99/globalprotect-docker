#!/usr/bin/env bash
# Install the hourly snapshot launchd job for the current user.
#
# Generates ~/Library/LaunchAgents/com.gpdocker.snapshot.plist from the
# template, substituting the absolute path of snapshot-net-state.sh and
# the user's log directory, then loads it via launchctl.
#
# Re-running installs a fresh plist (idempotent: removes any prior load).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE="$SCRIPT_DIR/com.gpdocker.snapshot.plist"
SCRIPT_SRC="$SCRIPT_DIR/snapshot-net-state.sh"

LAUNCH_AGENTS="$HOME/Library/LaunchAgents"
LOG_DIR="$HOME/Library/Logs"
INSTALL_BIN="$HOME/.local/bin"
SCRIPT_PATH="$INSTALL_BIN/gpdocker-snapshot-net-state.sh"
PLIST_DST="$LAUNCH_AGENTS/com.gpdocker.snapshot.plist"
LABEL="com.gpdocker.snapshot"

if [ ! -x "$SCRIPT_SRC" ]; then
    echo "ERROR: $SCRIPT_SRC not found or not executable" >&2
    exit 1
fi

mkdir -p "$LAUNCH_AGENTS" "$LOG_DIR" "$INSTALL_BIN"

# Copy script to user-home location so launchd (sandboxed under TCC)
# can execute it. External volumes like /Volumes/* are blocked by
# default macOS security policy for launchd-spawned processes.
cp "$SCRIPT_SRC" "$SCRIPT_PATH"
chmod +x "$SCRIPT_PATH"

# Render template
sed -e "s|__SCRIPT_PATH__|$SCRIPT_PATH|g" \
    -e "s|__LOG_DIR__|$LOG_DIR|g" \
    "$TEMPLATE" > "$PLIST_DST"

# Reload (ignore errors if not loaded yet)
launchctl unload "$PLIST_DST" 2>/dev/null || true
launchctl load "$PLIST_DST"

echo "Installed launchd job: $LABEL"
echo "  plist: $PLIST_DST"
echo "  script: $SCRIPT_PATH (copied from $SCRIPT_SRC)"
echo "  snapshots: $HOME/Library/Logs/gpdocker-snapshots/"
echo "  job stdout/err: $LOG_DIR/gpdocker-snapshot.{out,err}.log"
echo
echo "Verify: launchctl list | grep $LABEL"
echo "Uninstall: launchctl unload $PLIST_DST && rm $PLIST_DST $SCRIPT_PATH"
echo
echo "Note: re-run this installer after editing $SCRIPT_SRC to refresh the copy."
