#!/usr/bin/env bash
# Tail the gpagent container log to a persistent file with rotation.
#
# Usage: tail-gpagent-log.sh [container_name] [log_dir]
#   container_name default: globalprotect-docker-globalprotect-1
#   log_dir default: ~/Library/Logs/gpdocker-snapshots
#
# Designed to run as a launchd job that auto-restarts. Each invocation
# appends to a daily-rotated file:  gpagent-YYYYMMDD.log
#
# `docker logs -f` reconnects automatically when the container is
# restarted, so a single run captures across restart cycles.

set -u

CONTAINER="${1:-globalprotect-docker-globalprotect-1}"
LOG_DIR="${2:-$HOME/Library/Logs/gpdocker-snapshots}"

mkdir -p "$LOG_DIR"

# Wait for container to exist; retry every 30s up to 30min on cold boot.
for _ in $(seq 1 60); do
    if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$CONTAINER"; then
        break
    fi
    sleep 30
done

if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$CONTAINER"; then
    echo "ERROR: container $CONTAINER not running after 30min" >&2
    exit 1
fi

# Daily-rotated output. `awk` rewrites the open file handle each day
# so a single long-running tail does not need restart at midnight.
docker logs -f --timestamps "$CONTAINER" 2>&1 | \
    awk -v dir="$LOG_DIR" '
        {
            "date -u +%Y%m%d" | getline d
            close("date -u +%Y%m%d")
            file = dir "/gpagent-" d ".log"
            print $0 >> file
            fflush(file)
        }
    '
