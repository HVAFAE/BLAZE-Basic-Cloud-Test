#!/usr/bin/env bash
# =============================================================================
#  run-diagnostics.sh  (Linux)
#
#  Checks whether this machine can reach the Hanwha Vision cloud that BLAZE VMS
#  uses, and prints a report an integrator can photograph or copy/paste. The
#  same report is also saved to a text file in the current directory.
#
#  Usage:   sudo bash run-diagnostics.sh
#           (sudo is only needed if OpenSSL or another tool has to be installed)
#
#  Endpoint list source: "BLAZE: Network Requirements" (Hanwha Vision support),
#  https://support.hanwhavision.com/hc/en-001/articles/53117010617235
# =============================================================================
SCRIPT_VERSION="2026-12-15"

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
#  Format:  "Label|exit codes that count as OK|text that must appear|command"
#  - Exit codes: 0 means success. List extra codes (comma-separated) that also
#    count as a pass, e.g. curl's 52 = "connected, but empty reply".
#  - Text that must appear: optional; the test fails if the output lacks it.
#    (openssl exits with 0 even when it does not trust the certificate, so the
#    TLS test checks for "Verify return code: 0 (ok)" instead.)
#  - "timeout 20" stops a command after 20 seconds so the script can't hang.
# -----------------------------------------------------------------------------
COMMANDS=(
  "Check DNS resolution|0||nslookup $TARGET"
  "Check TCP connectivity to port $PORT|0||nc -vz -w 5 $TARGET $PORT"
  "Test both resolution and HTTPS|0,52||curl -v --max-time 20 https://$TARGET/"
  "Verify TLS handshake and certificate|0|Verify return code: 0 (ok)|echo | timeout 20 openssl s_client -connect $TARGET:$PORT -servername $TARGET"
)

# -----------------------------------------------------------------------------
#  Nothing below this line normally needs changing
# -----------------------------------------------------------------------------
LINE="================================================================================"
SUB="--------------------------------------------------------------------------------"
REPORT_FILE="diagnostics_$(hostname)_$(date +%Y%m%d_%H%M%S).txt"

RESULTS=(); N_OK=0; N_WARN=0; N_FAIL=0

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
    echo; return
  fi
  for u in $units; do
    state=$(systemctl is-active "$u" 2>/dev/null)
    printf ' %-45s %s\n' "$u" "$state"
    if [ "$state" = "active" ]; then add_result OK "$u : running"
    else add_result FAIL "$u : $state (start it with: sudo systemctl start $u)"; fi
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
  if [ $have_route -eq 0 ]; then
    add_result FAIL "Network: no default route (no internet gateway configured)"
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
      case "$v" in no_proxy|NO_PROXY) ;; *) found=1 ;; esac
    fi
  done
  if grep -qiE '^[^#]*_proxy=' /etc/environment 2>/dev/null; then
    echo " /etc/environment:"
    grep -iE '^[^#]*_proxy=' /etc/environment | sed 's/^/   /'
    found=1
  fi
  if [ -n "${SUDO_USER:-}" ]; then
    echo " Note: running under sudo, so proxy variables set only in $SUDO_USER's"
    echo "       own shell are not passed through to this check."
  fi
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
           add_result WARN "Clock is not NTP-synchronized: it will drift (check chrony / systemd-timesyncd)" ;;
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
run_commands() {
  local total=${#COMMANDS[@]} n=0 entry label rest okcodes must cmd out rc
  for entry in "${COMMANDS[@]}"; do
    n=$((n + 1))
    label="${entry%%|*}";  rest="${entry#*|}"
    okcodes="${rest%%|*}"; rest="${rest#*|}"
    must="${rest%%|*}";    cmd="${rest#*|}"

    echo "$LINE"
    echo " Detailed test $n/$total : $label"
    echo " \$ $cmd"
    echo "$SUB"
    # Run the command, merging errors into the output so nothing is hidden.
    out=$(bash -c "$cmd" 2>&1); rc=$?
    printf '%s\n' "$out"
    echo "$SUB"
    if [ $rc -ne 0 ] && [[ ",$okcodes," != *",$rc,"* ]]; then
      echo " Result: FAILED (exit code $rc)"
      add_result FAIL "$TARGET : $label (exit code $rc)"
    elif [ -n "$must" ] && ! grep -qF -- "$must" <<<"$out"; then
      echo " Result: FAILED (expected to see \"$must\")"
      add_result FAIL "$TARGET : $label (expected \"$must\")"
    elif [ $rc -eq 0 ]; then
      echo " Result: OK (exit code 0)"
      add_result OK "$TARGET : $label"
    else
      echo " Result: OK (exit code $rc is expected for this check)"
      add_result OK "$TARGET : $label"
    fi
    echo
  done
}

# ------------------------------------------------------- Endpoint table ----
# Tests one host: DNS lookup, TCP connect, TLS handshake with certificate check.
# Sets R_DNS, R_TCP, R_TLS, R_ISSUER and R_NOTE.
test_endpoint() {
  local h="$1" p="$2" out code
  R_DNS='-'; R_TCP='-'; R_TLS='-'; R_ISSUER=''; R_NOTE=''
  if getent ahostsv4 "$h" >/dev/null 2>&1 || getent hosts "$h" >/dev/null 2>&1; then R_DNS=OK
  else R_DNS=FAIL; R_NOTE="name not found in DNS"; return; fi

  if timeout 5 bash -c "exec 3<>/dev/tcp/$h/$p" 2>/dev/null; then R_TCP=OK
  else R_TCP=FAIL; R_NOTE="no connection on port $p within 5 seconds (blocked by a firewall?)"; return; fi

  out=$(echo | timeout 15 openssl s_client -connect "$h:$p" -servername "$h" 2>&1)
  R_ISSUER=$(printf '%s\n' "$out" | grep -m1 '^issuer=' | sed 's/.*CN *= *//; s/[,\/].*//')
  code=$(printf '%s\n' "$out" | grep -m1 'Verify return code:' | sed 's/.*Verify return code: *//')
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
}

# Show everything on screen AND save a copy to the report file.
main 2>&1 | tee "$REPORT_FILE"
echo
echo "Report saved to: $(pwd)/$REPORT_FILE"
