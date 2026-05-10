#!/bin/sh
# HIP report submitter for GlobalProtect, invoked by openconnect's
# --csd-wrapper. The Palo Alto gateway can deny or curtail tunnel
# lifetime when no HIP report is received; the gpagent log shows
#   "Server asked us to submit HIP report ... VPN connectivity may
#    be disabled or limited without HIP report submission."
# This stub posts a minimal but well-formed report so the server
# considers the host compliant. It is not a security solution; the
# host is still inside a container without the host-posture tooling
# a real PA endpoint agent would inspect.
#
# Environment passed by openconnect when --csd-wrapper is set:
#   CSD_TOKEN     server-supplied MD5 challenge to echo back
#   CSD_HOSTNAME  VPN gateway hostname
#   COOKIE        session cookie used to POST the HIP report back
#   USER          username (also visible to the wrapper)
#
# The wrapper writes XML to the path requested by openconnect when
# the tool's protocol expects it on stdout. For GlobalProtect we
# additionally POST the report to /ssl-vpn/hipreport.esp because
# openconnect does not always submit it itself.

set -u

OUTPUT_FILE="${1:-/tmp/hip-report.xml}"

HOSTNAME_VAL="$(hostname 2>/dev/null || echo gpagent)"
USER_VAL="${USER:-${USERNAME:-gpagent}}"
HOST_ID="$(cat /etc/machine-id 2>/dev/null || \
           ip link show 2>/dev/null | awk '/ether/{print $2; exit}' | tr -d ':' || \
           echo deadbeefcafe)"
IPV4="$(ip -4 -o addr show tun0 2>/dev/null | awk '{print $4}' | cut -d/ -f1)"
[ -z "$IPV4" ] && IPV4="127.0.0.1"

# Discover the primary tun interface MAC, fall back to a stable
# placeholder when openconnect's TUN device has no MAC.
IFACE_NAME="tun0"
IFACE_MAC="$(ip link show "$IFACE_NAME" 2>/dev/null | awk '/ether/{print $2}')"
[ -z "$IFACE_MAC" ] && IFACE_MAC="00:00:00:00:00:00"

NOW="$(date '+%m/%d/%Y %H:%M:%S')"
TOKEN="${CSD_TOKEN:-}"

cat > "$OUTPUT_FILE" <<EOF
<hip-report name="hip-report">
  <md5-sum>${TOKEN}</md5-sum>
  <user-name>${USER_VAL}</user-name>
  <domain></domain>
  <host-name>${HOSTNAME_VAL}</host-name>
  <host-id>${HOST_ID}</host-id>
  <ip-address>${IPV4}</ip-address>
  <ipv6-address></ipv6-address>
  <generate-time>${NOW}</generate-time>
  <hip-report-version>4</hip-report-version>
  <categories>
    <entry name="host-info">
      <client-version>5.1.5-8</client-version>
      <os>Linux Generic</os>
      <os-vendor>Linux</os-vendor>
      <network-interface>
        <entry name="${IFACE_NAME}">
          <description>${IFACE_NAME}</description>
          <mac-address>${IFACE_MAC}</mac-address>
        </entry>
      </network-interface>
    </entry>
    <entry name="antivirus"><list></list></entry>
    <entry name="anti-malware"><list></list></entry>
    <entry name="disk-backup"><list></list></entry>
    <entry name="disk-encryption"><list></list></entry>
    <entry name="firewall"><list></list></entry>
    <entry name="patch-management"><list></list></entry>
    <entry name="data-loss-prevention"><list></list></entry>
  </categories>
</hip-report>
EOF

# Best-effort POST so the server records receipt. Soft-fail if the
# gateway/cookie env are not set (e.g. when the script is invoked
# during openconnect's own dry-run of the wrapper).
if [ -n "${CSD_HOSTNAME:-}" ] && [ -n "${COOKIE:-}" ]; then
    curl -sS -k --cookie "$COOKIE" \
        --data-urlencode "report=$(cat "$OUTPUT_FILE")" \
        "https://${CSD_HOSTNAME}/ssl-vpn/hipreport.esp" \
        > /dev/null 2>&1 || true
fi

# Echo to stdout too: openconnect captures wrapper output for some
# protocols, and this is harmless for GP.
cat "$OUTPUT_FILE"
exit 0
