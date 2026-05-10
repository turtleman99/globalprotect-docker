#!/bin/sh
# HIP report stub for openconnect's --csd-wrapper, GlobalProtect mode.
#
# openconnect invokes the wrapper with arguments such as
#     --cookie "<authcookie>" --client-ip <ip> --md5 <hash> ...
# (the exact set varies by version), and reads the HIP report XML from
# the wrapper's stdout. openconnect then POSTs that XML itself to
#     https://<gateway>/ssl-vpn/hipreport.esp
# so the wrapper must NOT try to POST again — that just races and fails.
#
# We ignore positional args completely. Token / cookie / gateway info
# may be present in argv or in environment depending on openconnect
# version; for the report payload we only need fields the gateway can
# verify locally. Anything missing is filled with reasonable defaults.

set -u

# Pull the md5 challenge from argv (--md5 <hex>) or env (CSD_TOKEN)
# without using the value of $1 as a filename.
MD5=""
prev=""
for arg; do
    case "$prev" in
        --md5) MD5="$arg" ;;
    esac
    prev="$arg"
done
[ -z "$MD5" ] && MD5="${CSD_TOKEN:-}"

HOSTNAME_VAL="$(hostname 2>/dev/null || echo gpagent)"
USER_VAL="${USER:-${USERNAME:-gpagent}}"
HOST_ID="$(cat /etc/machine-id 2>/dev/null || \
           ip link show 2>/dev/null | awk '/ether/{print $2; exit}' | tr -d ':' || \
           echo deadbeefcafe)"
IPV4="$(ip -4 -o addr show tun0 2>/dev/null | awk '{print $4}' | cut -d/ -f1)"
[ -z "$IPV4" ] && IPV4="$(ip -4 -o addr show 2>/dev/null | awk '$2!="lo"{print $4; exit}' | cut -d/ -f1)"
[ -z "$IPV4" ] && IPV4="127.0.0.1"

IFACE_NAME="tun0"
IFACE_MAC="$(ip link show "$IFACE_NAME" 2>/dev/null | awk '/ether/{print $2}')"
[ -z "$IFACE_MAC" ] && IFACE_MAC="00:00:00:00:00:00"

NOW="$(date '+%m/%d/%Y %H:%M:%S')"

cat <<EOF
<hip-report name="hip-report">
  <md5-sum>${MD5}</md5-sum>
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
      <os>Apple Mac OS X 14.5.0</os>
      <os-vendor>Apple</os-vendor>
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
exit 0
