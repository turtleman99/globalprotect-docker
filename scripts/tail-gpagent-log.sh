#!/usr/bin/env bash
# Tail the gpagent container log to a persistent file with rotation.
#
# Usage: tail-gpagent-log.sh [container_name] [log_dir]
#   container_name default: globalprotect-docker-globalprotect-1
#   log_dir default: ~/Library/Logs/gpdocker-snapshots
#
# State file (override via $GPDOCKER_LOGTAIL_STATE):
#   $LOG_DIR/.gpagent-last-ts  — RFC3339 timestamp of the last line written.
#
# When the state file is present, `docker logs --since=<ts>` is used so a
# launchd restart does not replay every retained line. The state file is
# updated as each new line is parsed (docker logs --timestamps prefixes
# every line with an RFC3339 timestamp we read directly).
#
# Daily-rotated output:  gpagent-YYYYMMDD.log

set -u

CONTAINER="${1:-globalprotect-docker-globalprotect-1}"
LOG_DIR="${2:-$HOME/Library/Logs/gpdocker-snapshots}"
STATE_FILE="${GPDOCKER_LOGTAIL_STATE:-$LOG_DIR/.gpagent-last-ts}"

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

# Build docker logs invocation. Use --since to skip already-captured lines
# on launchd restart. Without this, every restart replays the entire
# retained log, producing massive duplicates in the rotated files.
DOCKER_ARGS=(logs -f --timestamps)
if [ -s "$STATE_FILE" ]; then
    LAST_TS="$(head -1 "$STATE_FILE" | tr -d '[:space:]')"
    if [ -n "$LAST_TS" ]; then
        DOCKER_ARGS+=(--since="$LAST_TS")
    fi
fi
DOCKER_ARGS+=("$CONTAINER")

# Daily-rotated output. awk parses the RFC3339 timestamp emitted by
# `docker logs --timestamps` (always the first whitespace-delimited
# field) and writes it to the state file every line.
docker "${DOCKER_ARGS[@]}" 2>&1 | \
    awk -v dir="$LOG_DIR" -v statefile="$STATE_FILE" '
        BEGIN {
            "date -u +%Y%m%d" | getline today
            close("date -u +%Y%m%d")
            day_check = 0
        }
        {
            # Refresh the day bucket once every ~100 lines to avoid
            # forking date(1) per line under heavy log rates.
            if (++day_check % 100 == 1) {
                "date -u +%Y%m%d" | getline today
                close("date -u +%Y%m%d")
            }
            file = dir "/gpagent-" today ".log"
            print $0 >> file
            fflush(file)

            # Persist the docker timestamp so the next run can resume.
            if ($1 ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}T/) {
                print $1 > statefile
                close(statefile)
            }
        }
    '
