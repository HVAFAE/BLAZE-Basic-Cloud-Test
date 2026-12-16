#!/usr/bin/env bash
# =============================================================================
#  run-diagnostics.sh  (Linux)
#
#  Checks whether this machine can reach the Hanwha Vision cloud that BLAZE VMS
#  uses, and prints a report an integrator can photograph or copy/paste. The
#  report ends with an ANALYSIS section that explains, in plain English, what
#  any problem most likely means and what to do about it. The same report is
#  also saved to a text file in the current directory.
#
#  Usage:   sudo bash run-diagnostics.sh
#           (sudo is only needed if OpenSSL or another tool has to be installed)
#
#  Endpoint list source: "BLAZE: Network Requirements" (Hanwha Vision support),
#  https://support.hanwhavision.com/hc/en-001/articles/53117010617235
# =============================================================================
SCRIPT_VERSION="2026-12-16"

# -----------------------------------------------------------------------------
#  SETTINGS  --  change here if Hanwha's requirements change
# -----------------------------------------------------------------------------
# Main messaging server: gets the detailed step-by-step tests below.
TARGET="messaging.platform.hanwhavision.cloud"
PORT=443

# BLAZE services: any systemd service whose name contains this text.
BLAZE_SERVICE_PATTERN="blaze"
BLAZE_WEB_PORT=8000     # BLAZE's default port for incoming requests

# Every host BLAZE needs on TCP/TLS 443 (from the Hanwha article above).
# "|maybe_missing": this name was not in public DNS when the script was
# written, so "name not found" is reported as a warning instead of a failure.
ENDPOINTS=(
  "blaze.hanwhavision.cloud"                       # BLAZE application
  "blaze.oncloud.hanwhavision.cloud"               # BLAZE application
  "oncloud.hanwhavision.cloud"                     # BLAZE application
  "platform.hanwhavision.cloud"                    # Portal application
  "policies.hanwhavision.cloud"                    # Privacy policy / terms
  "api.platform.hanwhavision.cloud"                # Front-end
  "deviceapi.platform.hanwhavision.cloud"          # Device
  "auth.platform.hanwhavision.cloud"               # User authentication
  "cdncvr.platform.hanwhavision.cloud"             # Static assets / cloud recording
  "static.platform.hanwhavision.cloud"             # Static assets
  "updates.platform.hanwhavision.cloud"            # Firmware updates
  "auth-deviceapi.platform.hanwhavision.cloud"     # Device authentication
  "messaging.platform.hanwhavision.cloud"          # IoT messaging (MQTTS/WSS)
  "messaging-ext.platform.hanwhavision.cloud"      # IoT messaging (MQTTS/WSS)
  "messaging-hva.platform.hanwhavision.cloud"      # IoT messaging - SightMind, HealthPro
  "playback.oncloud.hanwhavision.cloud|maybe_missing"  # OnCloud playback (WSS)
  "fonts.gstatic.com"                              # Application font
)

# STUN/TURN control server (UDP).
STUN_HOST="link-secure.platform.hanwhavision.cloud"
STUN_PORT=33000

# Server used to compare this machine's clock with.
CLOCK_HOST="platform.hanwhavision.cloud"

# -----------------------------------------------------------------------------
#  DETAILED TESTS for the main messaging server  --  edit this list
#  Format:  "id|Label|exit codes that count as OK|text that must appear|command"
#  - id: used by the ANALYSIS section to find each result. Keep these ids.
#  - Exit codes: 0 means success. List extra codes (comma-separated) that also
#    count as a pass, e.g. curl's 52 = "connected, but empty reply".
#  - Text that must appear: optional; the test fails if the output lacks it.
#    (openssl exits with 0 even when it does not trust the certificate, so the
#    TLS test checks for "Verify return code: 0 (ok)" instead.)
#  - "timeout 20" stops a command after 20 seconds so the script can't hang.
# -----------------------------------------------------------------------------
COMMANDS=(
  "dns|Check DNS resolution|0||nslookup $TARGET"
  "tcp|Check TCP connectivity to port $PORT|0||nc -vz -w 5 $TARGET $PORT"
  "https|Test both resolution and HTTPS|0,52||curl -v -sS --max-time 20 https://$TARGET/"
  "tls|Verify TLS handshake and certificate|0|Verify return code: 0 (ok)|echo | timeout 20 openssl s_client -connect $TARGET:$PORT -servername $TARGET"
)
# Output that means a detailed test FAILED even if the exit code says OK.
declare -A FAIL_IF=(
  [dns]="can.t find|non-existent domain|nxdomain|timed out|no servers could be reached"
)

# -----------------------------------------------------------------------------
#  Nothing below this line normally needs changing
# -----------------------------------------------------------------------------
LINE="================================================================================"
SUB="--------------------------------------------------------------------------------"
REPORT_FILE="diagnostics_$(hostname)_$(date +%Y%m%d_%H%M%S).txt"

RESULTS=(); N_OK=0; N_WARN=0; N_FAIL=0

# Certificate issuers that belong to firewalls / security products that
# decrypt HTTPS traffic ("SSL inspection"). Hanwha's own certificates come from
# Amazon; other well-known public authorities are listed for the comparison host.
INSPECTION_RE='fortinet|fortigate|sophos|palo ?alto|zscaler|netskope|umbrella|forcepoint|websense|barracuda|watchguard|sonicwall|check ?point|kaspersky|\beset\b|avast|\bavg\b|bitdefender|mcafee|trend ?micro|symantec|blue ?coat|untangle|pfsense|opnsense|squid|smoothwall|lightspeed|goguardian|securly|iboss|menlo|webroot|norton|cyberoam|meraki|sangfor|hillstone|ironport|contentkeeper|gateway ca|cloudflare for teams|proxy|firewall|inspect|\bdpi\b|decrypt'
PUBLIC_CA_RE='amazon|digicert|sectigo|usertrust|comodo|let.s encrypt|isrg|globalsign|go ?daddy|starfield|entrust|google trust services|microsoft|baltimore|identrust|certum|quovadis|buypass|ssl\.com|thawte|geotrust|rapidssl|cloudflare|zerossl|harica|actalis|telia|swisssign'

# Facts collected along the way, used by the ANALYSIS section at the end.
declare -A OUT RC PASS
SVC_BAD=""; SVC_NONE=0; NET_NO_ROUTE=0; DNS_SERVERS=""; PROXY_FOUND=0; PROXY_TEXT=""
CLOCK_DIFF=""; NTP_OFF=0; STUN_RES=""
EP_H=(); EP_DNS=(); EP_TCP=(); EP_TLS=(); EP_ISS=(); EP_CODE=(); EP_MAYBE=()

# Record one line for the summary at the end. Status: OK, WARN or FAIL.
add_result() {
  case "$1" in
    OK)   RESULTS+=("  [ OK ]  $2"); N_OK=$((N_OK + 1)) ;;
    WARN) RESULTS+=("  [WARN]  $2"); N_WARN=$((N_WARN + 1)) ;;
    FAIL) RESULTS+=("  [FAIL]  $2"); N_FAIL=$((N_FAIL + 1)) ;;
  esac
}

section() { echo "$LINE"; echo " $1"; echo "$SUB"; }

# ------------------------------------------------------------------ Tools ----
# Run a command with root rights: directly if already root, otherwise via sudo.
as_root() {
  if [ "$(id -u)" -eq 0 ]; then "$@"
  elif command -v sudo >/dev/null 2>&1; then sudo "$@"
  else
    echo "ERROR: root rights are needed to install missing tools, and sudo is not available." >&2
    echo "       Re-run this script as root." >&2
    return 1
  fi
}

# Install a package with whichever package manager this distro uses.
# Arguments: package name for apt, dnf/yum, zypper, pacman, apk (in that order).
install_pkg() {
  if   command -v apt-get >/dev/null 2>&1; then as_root apt-get update -y && as_root apt-get install -y "$1"
  elif command -v dnf     >/dev/null 2>&1; then as_root dnf install -y "$2"
  elif command -v yum     >/dev/null 2>&1; then as_root yum install -y "$2"
  elif command -v zypper  >/dev/null 2>&1; then as_root zypper --non-interactive install "$3"
  elif command -v pacman  >/dev/null 2>&1; then as_root pacman -Sy --noconfirm "$4"
  elif command -v apk     >/dev/null 2>&1; then as_root apk add --no-cache "$5"
  else echo "ERROR: Could not find a supported package manager."; return 1
  fi
}

# Check that a command exists; if not, install the package that provides it.
# Arguments: command name, then the package names for install_pkg.
ensure_tool() {
  local tool="$1"; shift
  if command -v "$tool" >/dev/null 2>&1; then
    printf ' %-9s found\n' "$tool"
    return 0
  fi

  printf ' %-9s NOT installed - installing now (this can take a minute)...\n' "$tool"
  local log; log="$(mktemp)"
  install_pkg "$@" >"$log" 2>&1
  local rc=$?
  if [ $rc -eq 0 ] && command -v "$tool" >/dev/null 2>&1; then
    printf ' %-9s installed\n' "$tool"
  else
    # Keep the report tidy: only show installer output if something went wrong.
    echo " ERROR: could not install $tool. Installer output (last 15 lines):"
    tail -n 15 "$log"
    rc=1
  fi
  rm -f "$log"
  return $rc
}

check_tools() {
  section "Required tools"
  local ok=0
  #           command   apt             dnf/yum      zypper          pacman          apk
  ensure_tool openssl   openssl         openssl      openssl         openssl         openssl         || ok=1
  ensure_tool nslookup  dnsutils        bind-utils   bind-utils      bind            bind-tools      || ok=1
  ensure_tool nc        netcat-openbsd  nmap-ncat    netcat-openbsd  openbsd-netcat  netcat-openbsd  || ok=1
  ensure_tool curl      curl            curl         curl            curl            curl            || ok=1
  command -v openssl >/dev/null 2>&1 && echo " OpenSSL version: $(openssl version)"
  [ $ok -ne 0 ] && echo " Continuing anyway; tests that need a missing tool will fail."
  echo
}

# --------------------------------------------------------- BLAZE services ----
check_services() {
  section "BLAZE services"
  if ! command -v systemctl >/dev/null 2>&1; then
    echo " systemctl is not available, so services cannot be checked here."
    add_result WARN "BLAZE services: could not check (no systemctl)"
    echo; return
  fi
  local units u state
  units=$(systemctl list-units --all --type=service --no-legend --plain 2>/dev/null |
          awk '{print $1}' | grep -i -- "$BLAZE_SERVICE_PATTERN")
  if [ -z "$units" ]; then
    echo " No services with \"$BLAZE_SERVICE_PATTERN\" in their name were found."
    echo " If this machine is the BLAZE server, check the service names."
    add_result WARN "No BLAZE services found on this machine"
    SVC_NONE=1
    echo; return
  fi
  for u in $units; do
    state=$(systemctl is-active "$u" 2>/dev/null)
    printf ' %-45s %s\n' "$u" "$state"
    if [ "$state" = "active" ]; then add_result OK "$u : running"
    else add_result FAIL "$u : $state (start it with: sudo systemctl start $u)"; SVC_BAD+="${SVC_BAD:+, }$u ($state)"; fi
  done
  if command -v ss >/dev/null 2>&1 && ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$BLAZE_WEB_PORT\$"; then
    echo " BLAZE web port $BLAZE_WEB_PORT : listening"
    add_result OK "BLAZE web port $BLAZE_WEB_PORT is listening"
  else
    echo " BLAZE web port $BLAZE_WEB_PORT : NOT listening"
    add_result WARN "BLAZE web port $BLAZE_WEB_PORT is not listening (fine if the port was changed)"
  fi
  echo
}

# ------------------------------------------------------- Network settings ----
show_network() {
  section "Network settings"
  local have_route=0
  if command -v ip >/dev/null 2>&1; then
    echo " Addresses:"
    ip -4 -br addr show 2>/dev/null | grep -v '^lo ' | sed 's/^/   /'
    echo " Default route:"
    ip route show default 2>/dev/null | sed 's/^/   /'
    [ -n "$(ip route show default 2>/dev/null)" ] && have_route=1
  else
    echo " ('ip' command not available)"
    have_route=1
  fi
  echo " DNS servers:"
  if command -v resolvectl >/dev/null 2>&1 && resolvectl dns >/dev/null 2>&1; then
    resolvectl dns 2>/dev/null | sed 's/^/   /'
  else
    grep -E '^nameserver' /etc/resolv.conf 2>/dev/null | sed 's/^/   /'
  fi
  DNS_SERVERS="$(awk '/^nameserver/{print $2}' /etc/resolv.conf 2>/dev/null | paste -sd' ' -)"
  if [ $have_route -eq 0 ]; then
    add_result FAIL "Network: no default route (no internet gateway configured)"
    NET_NO_ROUTE=1
  fi
  echo
}

# ---------------------------------------------------------- Proxy settings ----
check_proxy() {
  section "Proxy settings"
  local found=0 v
  for v in https_proxy HTTPS_PROXY http_proxy HTTP_PROXY all_proxy ALL_PROXY no_proxy NO_PROXY; do
    if [ -n "${!v:-}" ]; then
      echo " Environment variable $v = ${!v}"
      case "$v" in no_proxy|NO_PROXY) ;; *) found=1; PROXY_TEXT+="${PROXY_TEXT:+; }$v=${!v}" ;; esac
    fi
  done
  if grep -qiE '^[^#]*_proxy=' /etc/environment 2>/dev/null; then
    echo " /etc/environment:"
    grep -iE '^[^#]*_proxy=' /etc/environment | sed 's/^/   /'
    found=1; PROXY_TEXT+="${PROXY_TEXT:+; }set in /etc/environment"
  fi
  if [ -n "${SUDO_USER:-}" ]; then
    echo " Note: running under sudo, so proxy variables set only in $SUDO_USER's"
    echo "       own shell are not passed through to this check."
  fi
  PROXY_FOUND=$found
  if [ $found -eq 1 ]; then
    add_result WARN "Proxy configured: it must allow the BLAZE hosts plus MQTT and WebSocket traffic"
  else
    echo " Result: no proxy configured (direct connection)"
    add_result OK "No proxy configured (direct connection)"
  fi
  echo
}

# ------------------------------------------------------------- Clock check ----
check_clock() {
  section "Clock check (TLS and cloud logins fail if the clock is wrong)"
  if command -v timedatectl >/dev/null 2>&1; then
    case "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" in
      yes) echo " Time sync (NTP)   : synchronized" ;;
      no)  echo " Time sync (NTP)   : NOT synchronized"
           add_result WARN "Clock is not NTP-synchronized: it will drift (check chrony / systemd-timesyncd)"; NTP_OFF=1 ;;
    esac
  fi

  local hdr server_s local_s
  hdr=$(curl -sI --max-time 15 "https://$CLOCK_HOST/" 2>/dev/null | tr -d '\r' |
        grep -i '^date:' | head -n 1 | sed 's/^[Dd][Aa][Tt][Ee]:[[:space:]]*//')
  local_s=$(date -u +%s)
  server_s=""
  [ -n "$hdr" ] && server_s=$(date -u -d "$hdr" +%s 2>/dev/null)
  if [ -z "$server_s" ]; then
    echo " Could not read the time from $CLOCK_HOST."
    add_result WARN "Clock: could not compare with the server time"
    echo; return
  fi

  local diff=$((local_s - server_s)) abs dir
  CLOCK_DIFF=$diff
  abs=${diff#-}
  if [ "$diff" -lt 0 ]; then dir="behind"; else dir="ahead of"; fi
  echo " Hanwha server     : $(date -u -d "@$server_s" '+%Y-%m-%d %H:%M:%S') UTC"
  echo " This machine      : $(date -u -d "@$local_s" '+%Y-%m-%d %H:%M:%S') UTC"
  echo " Difference        : $abs seconds ($dir the server)"
  if   [ "$abs" -le 60 ];  then add_result OK "Clock is within $abs seconds of the server"
  elif [ "$abs" -le 300 ]; then add_result WARN "Clock is $abs seconds $dir the server: check time sync"
  else                          add_result FAIL "Clock is $abs seconds $dir the server: fix time sync"
  fi
  echo
}

# --------------------------------------------------- Detailed command tests ----
hide_certs() {   # replace the long block of certificate data with one line
  awk '/-----BEGIN CERTIFICATE-----/{print "   [certificate data hidden]"; skip=1; next}
       /-----END CERTIFICATE-----/{skip=0; next} !skip'
}

run_commands() {
  local total=${#COMMANDS[@]} n=0 entry id label rest okcodes must cmd out rc
  for entry in "${COMMANDS[@]}"; do
    n=$((n + 1))
    id="${entry%%|*}";     rest="${entry#*|}"
    label="${rest%%|*}";   rest="${rest#*|}"
    okcodes="${rest%%|*}"; rest="${rest#*|}"
    must="${rest%%|*}";    cmd="${rest#*|}"

    echo "$LINE"
    echo " Detailed test $n/$total : $label"
    echo " \$ $cmd"
    echo "$SUB"
    # Run the command, merging errors into the output so nothing is hidden.
    out=$(bash -c "$cmd" 2>&1); rc=$?
    OUT[$id]="$out"; RC[$id]=$rc; PASS[$id]=0
    printf '%s\n' "$out" | hide_certs
    echo "$SUB"
    if [ $rc -ne 0 ] && [[ ",$okcodes," != *",$rc,"* ]]; then
      echo " Result: FAILED (exit code $rc)"
      add_result FAIL "$TARGET : $label (exit code $rc)"
    elif [ -n "${FAIL_IF[$id]:-}" ] && grep -qiE "${FAIL_IF[$id]}" <<<"$out"; then
      echo " Result: FAILED (the output reports an error)"
      add_result FAIL "$TARGET : $label (lookup failed)"
    elif [ -n "$must" ] && ! grep -qF -- "$must" <<<"$out"; then
      echo " Result: FAILED (expected to see \"$must\")"
      add_result FAIL "$TARGET : $label (expected \"$must\")"
    elif [ $rc -eq 0 ]; then
      echo " Result: OK (exit code 0)"
      add_result OK "$TARGET : $label"; PASS[$id]=1
    else
      echo " Result: OK (exit code $rc is expected for this check)"
      add_result OK "$TARGET : $label"; PASS[$id]=1
    fi
    echo
  done
}

# ------------------------------------------------------- Endpoint table ----
# Tests one host: DNS lookup, TCP connect, TLS handshake with certificate check.
# Sets R_DNS, R_TCP, R_TLS, R_ISSUER (short name), R_ISSUER_FULL, R_CODE and R_NOTE.
test_endpoint() {
  local h="$1" p="$2" out code
  R_DNS='-'; R_TCP='-'; R_TLS='-'; R_ISSUER=''; R_ISSUER_FULL=''; R_CODE=''; R_NOTE=''
  if getent ahostsv4 "$h" >/dev/null 2>&1 || getent hosts "$h" >/dev/null 2>&1; then R_DNS=OK
  else R_DNS=FAIL; R_NOTE="name not found in DNS"; return; fi

  if timeout 5 bash -c "exec 3<>/dev/tcp/$h/$p" 2>/dev/null; then R_TCP=OK
  else R_TCP=FAIL; R_NOTE="no connection on port $p within 5 seconds (blocked by a firewall?)"; return; fi

  out=$(echo | timeout 15 openssl s_client -connect "$h:$p" -servername "$h" 2>&1)
  R_ISSUER_FULL=$(printf '%s\n' "$out" | grep -m1 '^issuer=' | sed 's/^issuer= *//')
  R_ISSUER=$(sed 's/.*CN *= *//; s/[,\/].*//' <<<"$R_ISSUER_FULL")
  code=$(printf '%s\n' "$out" | grep -m1 'Verify return code:' | sed 's/.*Verify return code: *//')
  R_CODE="$code"
  if [ -z "$code" ]; then R_TLS=FAIL; R_NOTE="TLS handshake failed or was cut off"
  elif [[ "$code" == "0 (ok)"* ]]; then R_TLS=OK
  else R_TLS=FAIL; R_NOTE="certificate not trusted ($code): SSL inspection, or a bad/expired certificate"
  fi
}

check_endpoints() {
  section "Hanwha cloud endpoints (TCP $PORT / TLS), per Hanwha's BLAZE requirements"
  printf ' %-43s %-4s %-4s %-4s %s\n' "Host" "DNS" "TCP" "TLS" "Certificate issuer"
  local entry h flag ok_count=0 total=${#ENDPOINTS[@]}
  for entry in "${ENDPOINTS[@]}"; do
    h="${entry%%|*}"; flag=""; [[ "$entry" == *"|"* ]] && flag="${entry#*|}"
    test_endpoint "$h" "$PORT"
    EP_H+=("$h"); EP_DNS+=("$R_DNS"); EP_TCP+=("$R_TCP"); EP_TLS+=("$R_TLS")
    EP_ISS+=("$R_ISSUER_FULL"); EP_CODE+=("$R_CODE"); EP_MAYBE+=("$flag")
    printf ' %-43s %-4s %-4s %-4s %s\n' "$h" "$R_DNS" "$R_TCP" "$R_TLS" "$R_ISSUER"
    [ -n "$R_NOTE" ] && echo "     -> $R_NOTE"

    if [ "$R_DNS" = OK ] && [ "$R_TCP" = OK ] && [ "$R_TLS" = OK ]; then
      if [[ "$h" == *.hanwhavision.cloud ]] && [[ "$R_ISSUER" != *Amazon* ]]; then
        echo "     -> unexpected certificate issuer: a firewall/antivirus may be inspecting SSL"
        add_result WARN "$h : unexpected certificate issuer '$R_ISSUER' (SSL inspection?)"
      else
        ok_count=$((ok_count + 1))
      fi
    elif [ "$R_DNS" = FAIL ] && [ "$flag" = "maybe_missing" ]; then
      echo "     -> this name was also missing from public DNS when this script was written;"
      echo "        it may not be in use yet. Confirm with Hanwha if OnCloud playback fails."
      add_result WARN "$h : name not found in DNS (may not be in use)"
    else
      add_result FAIL "$h : $R_NOTE"
    fi
  done
  if [ $ok_count -eq "$total" ]; then add_result OK "Cloud endpoints: $ok_count of $total fully OK"
  else add_result WARN "Cloud endpoints: $ok_count of $total fully OK"; fi
  echo
}

# ------------------------------------------------------------- STUN test ----
# Sends a STUN "binding request" and waits for the server's answer. The answer
# also says which public IP address the Hanwha cloud sees this site as.
check_stun() {
  section "STUN / TURN (UDP $STUN_PORT, used for live video connections)"
  local res=""
  if command -v python3 >/dev/null 2>&1; then
    res=$(python3 -I - "$STUN_HOST" "$STUN_PORT" <<'PY'
import os, socket, struct, sys
host, port = sys.argv[1], int(sys.argv[2])
try:
    addr = socket.getaddrinfo(host, port, socket.AF_INET, socket.SOCK_DGRAM)[0][4]
except Exception:
    print("NONAME"); sys.exit()
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(3)
req = struct.pack('!HHI', 1, 0, 0x2112A442) + os.urandom(12)
for _ in range(3):                      # UDP can drop packets: try 3 times
    s.sendto(req, addr)
    try:
        data, frm = s.recvfrom(2048)
    except socket.timeout:
        continue
    if len(data) >= 20 and data[0:2] == b'\x01\x01':
        pub, pos = '-', 20
        while pos + 4 <= len(data):     # find XOR-MAPPED-ADDRESS (0x0020)
            t, l = struct.unpack('!HH', data[pos:pos + 4])
            if t == 0x20 and l >= 8 and data[pos + 5] == 1:
                pub = '.'.join(str(b ^ m) for b, m in zip(data[pos + 8:pos + 12], b'\x21\x12\xa4\x42'))
            pos += 4 + (l + 3) // 4 * 4
        print('OK %s:%d %s' % (frm[0], frm[1], pub)); sys.exit()
print('NOREPLY')
PY
)
  elif command -v nc >/dev/null 2>&1; then
    local hex
    hex=$(printf '\x00\x01\x00\x00\x21\x12\xa4\x42BLAZEdiag123' |
          timeout 6 nc -u -w 3 "$STUN_HOST" "$STUN_PORT" 2>/dev/null | head -c 2 | od -An -tx1 | tr -d ' \n')
    if [ "$hex" = "0101" ]; then res="OK $STUN_HOST -"; else res="NOREPLY"; fi
  else
    res="NOTOOL"
  fi

  local word from pub
  read -r word from pub <<<"$res"
  STUN_RES="$word"
  case "$word" in
    OK)
      echo " Request to $STUN_HOST:$STUN_PORT -> answered by $from"
      [ -n "$pub" ] && [ "$pub" != "-" ] && echo " Public IP address the Hanwha cloud sees for this site: $pub"
      add_result OK "STUN on UDP $STUN_PORT to $STUN_HOST answered" ;;
    NONAME)
      echo " Request to $STUN_HOST:$STUN_PORT -> name not found in DNS"
      add_result FAIL "STUN on UDP $STUN_PORT to $STUN_HOST : name not found in DNS" ;;
    NOREPLY)
      echo " Request to $STUN_HOST:$STUN_PORT -> NO answer after 3 tries"
      echo "     -> outbound UDP port $STUN_PORT is probably blocked by a firewall"
      add_result FAIL "STUN on UDP $STUN_PORT to $STUN_HOST : no answer (UDP $STUN_PORT blocked?)" ;;
    *)
      echo " Could not test: needs python3 or nc."
      add_result WARN "STUN on UDP $STUN_PORT: could not test (needs python3 or nc)" ;;
  esac
  echo " Note: video relay also needs outbound UDP 49152-65535 to the servers"
  echo "       turn-*-us / -eu / -sg .p2p.platform.hanwhavision.cloud. Those names"
  echo "       change constantly, so that range cannot be tested here: make sure"
  echo "       the firewall allows it."
  echo
}

# ---------------------------------------------------------------- Analysis ----
# Turns the facts collected above into plain-English findings:
# what is wrong, what it most likely means, and what to do about it.
FINDINGS=()
add_finding() { FINDINGS+=("$1"$'\x1f'"$2"$'\x1f'"$3"$'\x1f'"$4"); }   # level, title, meaning, action
out_has() { grep -qiE "$2" <<<"${OUT[$1]:-}"; }                         # does detailed test $1 match regex $2?

classify_issuer() {   # full issuer text -> inspection | amazon | public | unknown | none
  if   [ -z "$1" ]; then echo none
  elif grep -qiE "$INSPECTION_RE" <<<"$1"; then echo inspection
  elif grep -qi 'amazon' <<<"$1"; then echo amazon
  elif grep -qiE "$PUBLIC_CA_RE" <<<"$1"; then echo public
  else echo unknown; fi
}
short_list() {   # "a b c d e f" -> "a, b, c, d (+2 more)"; "all N Hanwha hosts" if $2 = count
  local -a a; read -r -a a <<<"$1"
  local n=${#a[@]} s
  if [ -n "${2:-}" ] && [ "$n" -ge "$2" ] && [ "$n" -gt 1 ]; then echo "all $n Hanwha hosts"; return; fi
  if [ "$n" -le 4 ]; then s="${a[*]}"; else s="${a[*]:0:4} (+$((n - 4)) more)"; fi
  echo "${s// /, }" | sed 's/, (+/ (+/; s/, more)/ more)/'
}
count_words() { local -a a; read -r -a a <<<"$1"; echo ${#a[@]}; }

analyse() {
  local i h c cls needed=0 ok=0
  local dns_fail="" tcp_fail="" hs_fail="" inspected="" untrusted="" odd_issuer="" insp_name="" odd_name="" genuine_name=""
  local ctl_seen=0 ctl_dns=0 ctl_reach=0 ctl_ok=0 ctl_cls="none" target_ok=0

  # ---- BLAZE services
  if [ -n "$SVC_BAD" ]; then
    add_finding PROBLEM "BLAZE service not running: $SVC_BAD" \
      "BLAZE cannot connect to the cloud while its services are stopped." \
      "Start the service (sudo systemctl start <name>) and check why it stopped (journalctl -u <name>)."
  fi
  if [ "$SVC_NONE" = 1 ]; then
    add_finding WARNING "This may not be the BLAZE server" \
      "No BLAZE services were found here. Firewall and proxy rules often differ between machines, so these results may not match the BLAZE server." \
      "Run this script on the BLAZE server itself."
  fi

  # ---- Network and clock
  if [ "$NET_NO_ROUTE" = 1 ]; then
    add_finding PROBLEM "No internet gateway configured" \
      "This machine has no default route, so it cannot reach anything outside the local network." \
      "Check the network settings (default gateway) of this machine."
  fi
  if [ -n "$CLOCK_DIFF" ]; then
    local abs=${CLOCK_DIFF#-} dir="fast"; [ "$CLOCK_DIFF" -lt 0 ] && dir="slow"
    if [ "$abs" -gt 300 ]; then
      add_finding PROBLEM "The clock on this machine is wrong ($abs seconds $dir)" \
        "Certificates and cloud logins are only valid for set times, so a wrong clock makes secure connections and BLAZE cloud logins fail." \
        "Set the correct date, time and time zone, and turn on automatic time sync (NTP)."
    elif [ "$abs" -gt 60 ]; then
      add_finding WARNING "The clock is $abs seconds $dir" \
        "Not enough to break connections yet, but it may keep drifting." \
        "Check that automatic time sync (NTP) is working."
    fi
  fi
  if [ "$NTP_OFF" = 1 ]; then
    add_finding WARNING "Automatic time sync is not working" \
      "The clock is not synchronized with a time server, so it will drift over time. A wrong clock breaks secure connections." \
      "Enable time sync (chrony or systemd-timesyncd) and allow NTP (UDP 123) to a time server."
  fi

  # ---- Endpoint table: group hosts by what went wrong
  for i in "${!EP_H[@]}"; do
    h="${EP_H[$i]}"
    if [[ "$h" != *.hanwhavision.cloud ]]; then      # not Hanwha: used for comparison
      ctl_seen=1
      [ "${EP_DNS[$i]}" = OK ] && ctl_dns=1
      [ "${EP_DNS[$i]}${EP_TCP[$i]}" = OKOK ] && ctl_reach=1
      [ "${EP_DNS[$i]}${EP_TCP[$i]}${EP_TLS[$i]}" = OKOKOK ] && ctl_ok=1
      ctl_cls="$(classify_issuer "${EP_ISS[$i]}")"
      continue
    fi
    if [ "${EP_DNS[$i]}" = FAIL ]; then
      [ "${EP_MAYBE[$i]}" = maybe_missing ] || { needed=$((needed + 1)); dns_fail+=" $h"; }
      continue
    fi
    needed=$((needed + 1))
    if [ "${EP_TCP[$i]}" = FAIL ]; then tcp_fail+=" $h"; continue; fi
    cls="$(classify_issuer "${EP_ISS[$i]}")"
    case "$cls" in
      none)       hs_fail+=" $h" ;;
      inspection) inspected+=" $h"; insp_name="${EP_ISS[$i]}" ;;
      amazon)     if [ "${EP_TLS[$i]}" = OK ]; then ok=$((ok + 1)); [ "$h" = "$TARGET" ] && target_ok=1
                  else untrusted+=" $h"; genuine_name="${EP_ISS[$i]}"; fi ;;
      *)          odd_issuer+=" $h"; odd_name="${EP_ISS[$i]}" ;;
    esac
  done
  local hanwha_bad=0;  [ -n "$dns_fail$tcp_fail$hs_fail$inspected$untrusted" ] && hanwha_bad=1
  local conn_bad=0;    [ -n "$dns_fail$tcp_fail$hs_fail" ] && conn_bad=1   # cannot connect at all
  local elsewhere="fonts.gstatic.com (a Google server) can be reached, so the block is specific to Hanwha's servers."
  [ $ctl_reach = 0 ] && elsewhere="fonts.gstatic.com (a Google server) cannot be reached either, so this is not specific to Hanwha."

  # ---- DNS
  if [ -n "$dns_fail" ]; then
    local nd; nd=$(count_words "$dns_fail")
    if [ "$nd" -ge "$needed" ] && [ $ctl_seen = 1 ] && [ $ctl_dns = 0 ]; then
      if out_has dns 'timed out|no servers could be reached|no response'; then
        add_finding PROBLEM "DNS is not working: the DNS server does not answer" \
          "No internet names could be looked up, not even fonts.gstatic.com. The DNS server (${DNS_SERVERS:-unknown}) did not respond." \
          "Check the DNS server setting and that the network allows DNS (UDP/TCP 53) to it."
      else
        add_finding PROBLEM "DNS is not working for internet names" \
          "No internet names could be looked up, not even fonts.gstatic.com. The DNS server (${DNS_SERVERS:-unknown}) is probably internal-only or filtered." \
          "Make sure this machine uses a DNS server that can resolve internet names."
      fi
    else
      add_finding PROBLEM "DNS: Hanwha cloud names cannot be found ($nd of $needed hosts)" \
        "Not found: $(short_list "$dns_fail" "$needed"). Other names resolve, so a DNS filter is probably blocking Hanwha's domain, or the DNS server has a wrong local entry." \
        "Ask IT to allow *.hanwhavision.cloud on the DNS server / DNS filter."
    fi
  fi
  local priv; priv="$(sed -n '/^Name:/,$p' <<<"${OUT[dns]:-}" | grep -oE '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' | grep -E '^(10\.|127\.|0\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|169\.254\.)' | sort -u | paste -sd' ' -)"
  if [ -n "$priv" ]; then
    add_finding WARNING "DNS returns a private/blocked address for $TARGET ($priv)" \
      "The real server is on the internet, but DNS gave a local or blocked address. A DNS filter is probably redirecting the name, or a local DNS entry (e.g. /etc/hosts) overrides it." \
      "Ask IT to check DNS filtering for $TARGET, and check /etc/hosts."
  fi

  # ---- TCP 443
  if [ -n "$tcp_fail" ]; then
    local nt; nt=$(count_words "$tcp_fail")
    add_finding PROBLEM "Port $PORT blocked to $nt of $needed Hanwha hosts" \
      "No connection on TCP $PORT to: $(short_list "$tcp_fail" "$needed"). This almost always means a firewall is blocking them. $elsewhere" \
      "Ask IT to allow outgoing TCP $PORT to all hosts in Hanwha's 'BLAZE: Network Requirements' (all *.hanwhavision.cloud). Use rules by name (FQDN): the IP addresses change."
  fi

  # ---- TLS / certificates
  if [ -n "$hs_fail" ]; then
    add_finding PROBLEM "Secure connection is cut off ($(count_words "$hs_fail") hosts)" \
      "Port $PORT connects, but the secure (TLS) handshake fails for: $(short_list "$hs_fail" "$needed"). This is typical of a firewall with web filtering or application control blocking these sites by name." \
      "Ask IT to allow these hosts in the firewall's web filter / application control, and to exclude them from HTTPS inspection."
  fi
  if [ -n "$inspected" ]; then
    local scope="Other sites look normal, so the inspection is applied to Hanwha's servers specifically."
    [ "$ctl_cls" = inspection ] && scope="fonts.gstatic.com is inspected too, so all HTTPS traffic from this machine is being inspected."
    add_finding PROBLEM "SSL inspection: a firewall is intercepting Hanwha traffic" \
      "Certificates for $(short_list "$inspected" "$needed") were issued by '$insp_name', a firewall or security product, instead of Amazon (Hanwha's certificate authority). It decrypts and re-checks the traffic; BLAZE's MQTT and WebSocket connections usually break under this. $scope" \
      "Ask IT to exclude *.hanwhavision.cloud from SSL / HTTPS inspection (also called SSL decryption or deep inspection)."
  fi
  if [ -n "$untrusted" ]; then
    add_finding PROBLEM "Genuine Hanwha certificate, but this machine does not trust it" \
      "The certificate for $(short_list "$untrusted" "$needed") comes from '$genuine_name', the normal public authority, but this machine's list of trusted authorities does not include it, usually because the list is out of date." \
      "Update the trusted certificate list: install or update the 'ca-certificates' package (for example: sudo apt-get install --reinstall ca-certificates)."
  fi
  if [ -n "$odd_issuer" ]; then
    add_finding WARNING "Unexpected certificate issuer for $(count_words "$odd_issuer") Hanwha hosts" \
      "Hosts: $(short_list "$odd_issuer" "$needed"). Hanwha's certificates come from Amazon, but these came from '$odd_name'. This is often a sign of SSL inspection by a firewall or security software." \
      "Ask IT whether HTTPS inspection is active, and if so to exclude *.hanwhavision.cloud."
  fi

  # ---- Detailed curl test of the messaging server
  if [ "${PASS[https]:-1}" = 0 ] && [ $target_ok = 1 ] && [ "${RC[https]}" != 127 ]; then
    add_finding PROBLEM "HTTPS request to $TARGET failed (curl error ${RC[https]})" \
      "DNS, port $PORT and the certificate all work for this host, but the HTTPS request still failed. See the curl output in the detailed tests; the line starting with 'curl:' gives the reason." \
      "Send this report to Hanwha support or your IT team."
  fi
  if out_has https 'from (127\.0\.0\.1|::1) port'; then
    add_finding WARNING "Connections are handled by software on this machine" \
      "curl reports the connection as coming from 127.0.0.1 (this machine itself). Antivirus web protection, a VPN client or a security agent is probably intercepting network traffic." \
      "Check for such software and, if present, ask IT to exclude *.hanwhavision.cloud from it."
  fi

  # ---- STUN
  case "$STUN_RES" in
    NOREPLY) add_finding PROBLEM "UDP $STUN_PORT is blocked (live video)" \
               "The STUN server $STUN_HOST did not answer on UDP $STUN_PORT after 3 tries. BLAZE uses this to set up live video through the cloud; without it, remote live video may fail." \
               "Ask IT to allow outgoing UDP $STUN_PORT to $STUN_HOST, and UDP 49152-65535 to the *.p2p.platform.hanwhavision.cloud relay servers." ;;
    NONAME)  add_finding PROBLEM "STUN server name not found in DNS" \
               "$STUN_HOST could not be looked up, so live video setup through the cloud will fail." \
               "Ask IT to allow *.hanwhavision.cloud on the DNS server / DNS filter." ;;
    OK)      add_finding OK "STUN answered on UDP $STUN_PORT (live video setup works)" "" "" ;;
  esac

  # ---- Proxy
  if [ "$PROXY_FOUND" = 1 ]; then
    if [ $hanwha_bad = 1 ]; then
      add_finding WARNING "A proxy is configured, and direct connections fail" \
        "Proxy: ${PROXY_TEXT:-see Proxy settings}. The endpoint tests connect directly. If this network only allows internet access through the proxy, direct connections fail." \
        "Check whether BLAZE must use this proxy, and that the proxy allows the BLAZE hosts plus MQTT and WebSocket traffic."
    else
      add_finding INFO "A proxy is configured" \
        "Proxy: ${PROXY_TEXT:-see Proxy settings}. Direct connections work. If BLAZE is set to use the proxy, it must also allow the BLAZE hosts plus MQTT and WebSocket traffic." ""
    fi
  fi

  # ---- Comparison host and overall
  if [ $ctl_seen = 1 ] && [ $ctl_reach = 0 ] && [ $conn_bad = 1 ]; then
    add_finding PROBLEM "General internet access problem" \
      "fonts.gstatic.com (a Google server) fails as well, so this machine's internet access is the problem in general, not only Hanwha's servers." \
      "Check the network connection, default gateway, DNS and proxy settings shown above, and the firewall rules for this machine."
  elif [ $ctl_seen = 1 ] && [ $ctl_ok = 1 ] && [ $hanwha_bad = 1 ] && [ "$ctl_cls" != inspection ]; then
    add_finding INFO "Other internet sites work" \
      "fonts.gstatic.com (a Google server) works, so this machine has internet access and the problem is specific to Hanwha's servers." ""
  fi
  if [ $needed -gt 0 ] && [ $ok -eq $needed ]; then
    add_finding OK "All $needed Hanwha cloud hosts work" "DNS, port $PORT and genuine trusted certificates for every required host." ""
  elif [ $ok -gt 0 ]; then
    add_finding OK "$ok of $needed Hanwha cloud hosts work" "" ""
  fi

  # ---- Safety net: something failed but no rule above explained it
  local f n=0
  for f in "${FINDINGS[@]}"; do case "${f%%$'\x1f'*}" in PROBLEM|WARNING) n=$((n + 1));; esac; done
  if [ $n -eq 0 ] && [ "$N_FAIL" -gt 0 ]; then
    add_finding PROBLEM "A check failed for a reason this script does not recognise" \
      "See the [FAIL] lines in the SUMMARY above and the output of those checks." \
      "Send this whole report to Hanwha support or your IT team."
  fi
}

wrap() {   # $1 = first-line prefix, $2 = text; later lines line up under the text
  local prefix="$1" pad; pad="$(printf '%*s' "${#prefix}" '')"
  printf '%s\n' "$2" | fold -s -w $((79 - ${#prefix})) | sed 's/ *$//' |
    awk -v p="$prefix" -v q="$pad" 'NR==1{print p $0; next}{print q $0}'
}

print_analysis() {
  local problems=0 warnings=0 f level want t title meaning action rest mlabel
  for f in "${FINDINGS[@]}"; do
    level="${f%%$'\x1f'*}"
    [ "$level" = PROBLEM ] && problems=$((problems + 1))
    [ "$level" = WARNING ] && warnings=$((warnings + 1))
  done
  echo
  echo "$LINE"
  echo " ANALYSIS - what the results mean"
  echo "$LINE"
  if [ $problems -eq 0 ] && [ $warnings -eq 0 ]; then
    wrap " " "No problems found. This machine can reach the Hanwha cloud and the secure connections work."
  else
    echo " Found: $problems problem(s), $warnings warning(s). Most important first."
  fi
  echo
  for want in PROBLEM WARNING INFO OK; do
    for f in "${FINDINGS[@]}"; do
      [ "${f%%$'\x1f'*}" = "$want" ] || continue
      rest="${f#*$'\x1f'}"; title="${rest%%$'\x1f'*}"
      rest="${rest#*$'\x1f'}"; meaning="${rest%%$'\x1f'*}"; action="${rest#*$'\x1f'}"
      case "$want" in PROBLEM) t="[PROBLEM]";; WARNING) t="[WARNING]";; INFO) t="[ INFO  ]";; OK) t="[  OK   ]";; esac
      mlabel="           What it means: "; [ "$want" = OK ] && mlabel="           Details:       "
      wrap " $t " "$title"
      [ -n "$meaning" ] && wrap "$mlabel" "$meaning"
      [ -n "$action" ]  && wrap "           What to do:    " "$action"
      echo
    done
  done
  echo "$LINE"
}

# ------------------------------------------------------------------ Report ----
main() {
  local os_name="unknown" ips
  [ -r /etc/os-release ] && os_name="$(. /etc/os-release && echo "${PRETTY_NAME:-$NAME}")"
  ips=$(hostname -I 2>/dev/null | xargs)
  [ -z "$ips" ] && command -v ip >/dev/null 2>&1 &&
    ips=$(ip -4 -o addr show 2>/dev/null | awk '$2 != "lo" {sub(/\/.*/, "", $4); print $4}' | xargs)

  echo "$LINE"
  echo " BLAZE CLOUD CONNECTIVITY REPORT   (script version $SCRIPT_VERSION)"
  echo "$LINE"
  echo " Host     : $(hostname)"
  echo " IP       : ${ips:-unknown}"
  echo " OS       : $os_name ($(uname -r))"
  echo " User     : $(id -un)"
  echo " Date     : $(date '+%Y-%m-%d %H:%M:%S %Z')"
  echo "$LINE"
  echo

  check_tools
  check_services
  show_network
  check_proxy
  check_clock
  run_commands
  check_endpoints
  check_stun

  echo "$LINE"
  echo " SUMMARY: $N_OK OK, $N_WARN warnings, $N_FAIL failed"
  echo "$LINE"
  printf '%s\n' "${RESULTS[@]}"
  echo "$LINE"

  analyse
  print_analysis
}

# Show everything on screen AND save a copy to the report file.
main 2>&1 | tee "$REPORT_FILE"
echo
echo "Report saved to: $(pwd)/$REPORT_FILE"
