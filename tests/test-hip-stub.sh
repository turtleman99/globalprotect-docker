#!/usr/bin/env bash
# Test for the HIP report stub wiring (Task 11).
#
# Validates:
#   1. docker/hip-report.sh exists and is well-formed.
#   2. docker/gp.conf has a [*] default section that points
#      openconnect --csd-wrapper at the installed hip-report.sh.
#   3. The Dockerfile copies both files into the runner image.
#   4. After image build, the running container has the files at the
#      right paths and gpservice can read them via /etc/gpservice/gp.conf.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

HIP_SH="$REPO_ROOT/docker/hip-report.sh"
GP_CONF="$REPO_ROOT/docker/gp.conf"
DOCKERFILE="$REPO_ROOT/docker/Dockerfile"

PASS=0
FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

echo "Test 1: docker/hip-report.sh"
[ -f "$HIP_SH" ] && ok "file present" || bad "file missing"
[ -x "$HIP_SH" ] && ok "executable" || bad "not executable"
sh -n "$HIP_SH" 2>&1 && ok "shell syntax valid" || bad "shell syntax error"

# Spot-check expected HIP XML fields. Minimal per Palo Alto spec.
# Top-level tags use `<tag>...`, category buckets use `<entry name="tag">`.
for field in md5-sum host-name host-id ip-address categories; do
    if grep -q "<$field" "$HIP_SH" 2>/dev/null; then
        ok "HIP XML contains <$field>"
    else
        bad "HIP XML missing <$field>"
    fi
done
for cat in host-info antivirus firewall patch-management; do
    if grep -q "name=\"$cat\"" "$HIP_SH" 2>/dev/null; then
        ok "HIP XML has category <entry name=\"$cat\">"
    else
        bad "HIP XML missing category $cat"
    fi
done

# openconnect passes the MD5 challenge either as `--md5 <hex>` in argv
# or as $CSD_TOKEN in the env, depending on version. The wrapper must
# read at least one of these. POSTing back is openconnect's job, so
# the script does NOT need to reference COOKIE or CSD_HOSTNAME.
if grep -q "\$CSD_TOKEN\|\${CSD_TOKEN" "$HIP_SH" 2>/dev/null; then
    ok "reads env \$CSD_TOKEN (MD5 challenge fallback)"
else
    bad "does not reference env \$CSD_TOKEN"
fi
if grep -q '\-\-md5' "$HIP_SH" 2>/dev/null; then
    ok "parses --md5 from argv"
else
    bad "does not parse --md5 from argv"
fi
# Must NOT contain `cat > "$1"` style usage — that broke the previous
# revision when openconnect passed --cookie as the first argv.
if grep -q 'cat *> *"\$OUTPUT_FILE"\|cat *> *"\$1"' "$HIP_SH" 2>/dev/null; then
    bad "still writes to a positional-arg path (will break on openconnect argv)"
else
    ok "does not redirect to a positional-arg path"
fi

echo
echo "Test 2: docker/gp.conf"
[ -f "$GP_CONF" ] && ok "file present" || bad "file missing"
grep -q '^\[\*\]' "$GP_CONF" 2>/dev/null && ok "has [*] default section" || bad "missing [*] section"
grep -q 'openconnect-args' "$GP_CONF" 2>/dev/null && ok "has openconnect-args key" || bad "missing openconnect-args"
grep -q 'csd-wrapper' "$GP_CONF" 2>/dev/null && ok "configures --csd-wrapper" || bad "no --csd-wrapper"
grep -q 'hip-report\.sh' "$GP_CONF" 2>/dev/null && ok "points at hip-report.sh" || bad "csd-wrapper does not reference hip-report.sh"

echo
echo "Test 3: Dockerfile wiring"
grep -q 'docker/hip-report\.sh' "$DOCKERFILE" 2>/dev/null && \
    ok "Dockerfile COPYs docker/hip-report.sh" || \
    bad "Dockerfile does not COPY docker/hip-report.sh"
grep -q 'docker/gp\.conf' "$DOCKERFILE" 2>/dev/null && \
    ok "Dockerfile COPYs docker/gp.conf" || \
    bad "Dockerfile does not COPY docker/gp.conf"
grep -q '/etc/gpservice/' "$DOCKERFILE" 2>/dev/null && \
    ok "Dockerfile installs gp.conf at /etc/gpservice/" || \
    bad "Dockerfile does not place gp.conf at /etc/gpservice/"

echo
echo "Test 4: container has files in place (requires built image)"
CNAME="globalprotect-docker-globalprotect-1"
if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$CNAME"; then
    if docker exec "$CNAME" sh -c 'test -f /etc/gpservice/gp.conf' 2>/dev/null; then
        ok "/etc/gpservice/gp.conf present in container"
    else
        bad "/etc/gpservice/gp.conf missing in container"
    fi
    if docker exec "$CNAME" sh -c 'test -x /usr/local/bin/hip-report.sh' 2>/dev/null; then
        ok "/usr/local/bin/hip-report.sh present + executable in container"
    else
        bad "/usr/local/bin/hip-report.sh missing or not executable in container"
    fi
    if docker exec "$CNAME" grep -q csd-wrapper /etc/gpservice/gp.conf 2>/dev/null; then
        ok "container's gp.conf has csd-wrapper line"
    else
        bad "container's gp.conf missing csd-wrapper"
    fi
else
    echo "  SKIP: container $CNAME not running (rebuild with new Dockerfile + restart)"
fi

echo
echo "===================="
echo "PASS: $PASS"
echo "FAIL: $FAIL"
echo "===================="
exit $FAIL
