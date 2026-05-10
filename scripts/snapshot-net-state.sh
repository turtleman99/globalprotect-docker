#!/usr/bin/env bash
# Capture host network state for diagnosing macOS networking corruption
# triggered by the GlobalProtect Docker container.
#
# Usage: snapshot-net-state.sh [output_dir]
#   Default output_dir: ~/Library/Logs/gpdocker-snapshots
#
# Each invocation appends a timestamped .txt file. Run before/after the
# corruption hits to diff resource counters and identify the wedged subsystem.
#
# Some sections (PF state, system extensions) require sudo. The script
# notes whether each section was captured with elevated privileges so the
# diff is honest about what was visible at capture time.

set -u

OUT_DIR="${1:-$HOME/Library/Logs/gpdocker-snapshots}"
mkdir -p "$OUT_DIR"

TS="$(date -u +%Y%m%dT%H%M%SZ)"
OUT_FILE="$OUT_DIR/snapshot-$TS.txt"

run() {
    local label="$1"
    shift
    echo "--- $label ---"
    "$@" 2>&1 || echo "(command failed: $*)"
    echo
}

# Run a command with a soft timeout, portable across macOS (no `timeout` binary).
# Usage: run_to <seconds> <label> <command...>
run_to() {
    local secs="$1"; shift
    local label="$1"; shift
    echo "--- $label ---"
    (
        "$@" &
        local cpid=$!
        ( sleep "$secs"; kill "$cpid" 2>/dev/null ) &
        local wpid=$!
        wait "$cpid" 2>/dev/null
        kill "$wpid" 2>/dev/null || true
    ) 2>&1 || echo "(command failed or timed out: $*)"
    echo
}

is_root() {
    [ "$(id -u)" = "0" ]
}

{
    echo "TIMESTAMP: $TS"
    echo "HOST: $(hostname)"
    echo "UNAME: $(uname -a)"
    echo "UPTIME: $(uptime)"
    echo "PRIV: $(is_root && echo root || echo user)"
    echo

    echo "=== ROUTING ==="
    run "netstat -rn" netstat -rn
    run "route get 1.1.1.1" route get 1.1.1.1
    run "route get github.com" route get github.com
    echo

    echo "=== DNS ==="
    run "scutil --dns" scutil --dns
    run "dscacheutil -q host -a name github.com" dscacheutil -q host -a name github.com
    run "dig +short +time=2 +tries=1 github.com" dig +short +time=2 +tries=1 github.com
    if command -v dns-sd >/dev/null 2>&1; then
        run_to 5 "dns-sd -G v4 github.com (5s timeout)" \
            dns-sd -G v4 github.com
    fi
    run "scutil --nwi" scutil --nwi
    run "networksetup -listallnetworkservices" networksetup -listallnetworkservices
    PRIMARY_IF="$(route get 1.1.1.1 2>/dev/null | awk '/interface:/{print $2}')"
    if [ -n "${PRIMARY_IF:-}" ]; then
        run "networksetup -getdnsservers (primary)" \
            sh -c "for s in \$(networksetup -listallnetworkservices 2>/dev/null | tail -n +2); do printf '[%s] ' \"\$s\"; networksetup -getdnsservers \"\$s\" 2>/dev/null; done"
    fi
    echo

    echo "=== SOCKETS ==="
    run "netstat -an | wc -l" sh -c "netstat -an | wc -l"
    run "netstat -m" netstat -m
    run "netstat -s" netstat -s
    run "sysctl net.inet.tcp" sysctl net.inet.tcp 2>/dev/null
    run "sysctl kern.ipc.somaxconn kern.ipc.maxsockets kern.maxfiles kern.num_files" \
        sysctl kern.ipc.somaxconn kern.ipc.maxsockets kern.maxfiles kern.num_files
    if command -v lsof >/dev/null 2>&1; then
        run "lsof -i -n -P | wc -l" sh -c "lsof -i -n -P 2>/dev/null | wc -l"
        run "top 10 socket-holders" sh -c "lsof -i -n -P 2>/dev/null | awk 'NR>1{c[\$1]++} END{for (p in c) print c[p], p}' | sort -rn | head -10"
    fi
    echo

    echo "=== INTERFACES ==="
    run "ifconfig -a" ifconfig -a
    run "netstat -I (per-interface error/drop counters)" \
        sh -c "for i in \$(ifconfig -l 2>/dev/null); do netstat -I \"\$i\" 2>/dev/null | head -3; done"
    echo

    echo "=== UTUN ==="
    run "utun count (ifconfig | grep -c utun)" sh -c "ifconfig 2>/dev/null | grep -c '^utun' || true"
    run "utun list" sh -c "ifconfig 2>/dev/null | grep '^utun' || true"
    echo

    echo "=== PF ==="
    if is_root; then
        run "pfctl -s info" pfctl -s info
        run "pfctl -s states | wc -l" sh -c "pfctl -s states 2>/dev/null | wc -l"
        run "pfctl -a '*' -s states | wc -l" sh -c "pfctl -a '*' -s states 2>/dev/null | wc -l"
    else
        echo "(skipped - run as root for PF state)"
    fi
    echo

    echo "=== MDNS ==="
    run "ps -p mDNSResponder" sh -c "pgrep -lf mDNSResponder || echo 'no mDNSResponder process'"
    if is_root; then
        run "mDNSResponder log (last 5min)" \
            log show --last 5m --style compact --predicate 'process == "mDNSResponder"'
    else
        echo "(mDNSResponder log requires sudo)"
    fi
    echo

    echo "=== SYSTEM_EXTENSIONS ==="
    if command -v systemextensionsctl >/dev/null 2>&1; then
        run "systemextensionsctl list" systemextensionsctl list
    fi
    echo

    echo "=== NetworkExtension ==="
    if is_root; then
        run "NetworkExtension log (last 10min)" \
            log show --last 10m --style compact \
                --predicate 'process == "nesessionmanager" OR process == "networkextensiond" OR process == "sysextd"'
    else
        echo "(NetworkExtension log requires sudo)"
    fi
    echo

    echo "=== DOCKER ==="
    if command -v docker >/dev/null 2>&1; then
        run "docker version (client)" docker version --format '{{.Client.Version}}'
        run "docker info (top)" sh -c "docker info 2>&1 | head -25"
        run "docker ps" docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
        run "com.docker.* processes" sh -c "ps aux | grep -E 'com\.docker|Docker\.app' | grep -v grep | awk '{print \$2, \$11}' | head -20"
    fi

    DD_LOG="$HOME/Library/Containers/com.docker.docker/Data/log"
    if [ -d "$DD_LOG" ]; then
        run "Docker Desktop log dir contents" ls -la "$DD_LOG"
        # vpnkit / vmnet backend logs are the most likely smoking gun for
        # macOS host networking corruption. Capture the tail of each.
        for f in "$DD_LOG"/host/vpnkit*.log "$DD_LOG"/host/com.docker.backend.log "$DD_LOG"/vm/vpnkit*.log; do
            [ -f "$f" ] || continue
            run "tail -n 60 $(basename "$f") (vpnkit/vmnet)" tail -n 60 "$f"
        done
    fi
    echo

    echo "=== CONNECTIVITY ==="
    # Direct IP (no DNS)
    run "curl -sS -m 5 -o /dev/null -w 'http://1.1.1.1 -> code=%{http_code} time=%{time_total}\n' http://1.1.1.1" \
        curl -sS -m 5 -o /dev/null -w 'http://1.1.1.1 -> code=%{http_code} time=%{time_total}\n' http://1.1.1.1
    # DNS-resolved hostname
    run "curl -sS -m 5 -o /dev/null -w 'github.com -> code=%{http_code} time=%{time_total}\n' https://github.com" \
        curl -sS -m 5 -o /dev/null -w 'github.com -> code=%{http_code} time=%{time_total}\n' https://github.com
    run "curl -sS -m 5 -o /dev/null -w 'api.anthropic.com -> code=%{http_code} time=%{time_total}\n' https://api.anthropic.com" \
        curl -sS -m 5 -o /dev/null -w 'api.anthropic.com -> code=%{http_code} time=%{time_total}\n' https://api.anthropic.com
    # Container port-forward (host -> Docker -> container)
    run "curl 127.0.0.1:8083" \
        curl -sS -m 5 -o /dev/null -w '127.0.0.1:8083 -> code=%{http_code} time=%{time_total}\n' http://127.0.0.1:8083 || true
    # Container internal connectivity (bypasses Docker port-forward)
    if docker ps --format '{{.Names}}' 2>/dev/null | grep -q globalprotect; then
        CNAME="$(docker ps --format '{{.Names}}' | grep globalprotect | head -1)"
        run "container internal localhost:8083" \
            docker exec "$CNAME" sh -c "command -v curl >/dev/null && curl -sS -m 3 -o /dev/null -w 'container 8083 -> code=%{http_code}\n' http://localhost:8083 || echo 'no curl in container'"
    fi
    echo

    echo "=== END ==="
} > "$OUT_FILE" 2>&1

echo "Snapshot written: $OUT_FILE"
echo "Size: $(wc -c < "$OUT_FILE") bytes"
