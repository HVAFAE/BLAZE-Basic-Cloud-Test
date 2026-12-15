#!/usr/bin/env bash
# =============================================================================
#  run-diagnostics.sh  (Linux)
#
#  Runs a list of commands and prints the results in a clean, readable report
#  that an integrator can photograph or copy/paste. The same report is also
#  saved to a text file in the current directory.
#
#  Usage:   sudo bash run-diagnostics.sh
#           (sudo is only needed if OpenSSL or another tool has to be installed)
# =============================================================================

# -----------------------------------------------------------------------------
#  SERVER TO TEST  --  change here if the address ever changes
# -----------------------------------------------------------------------------
TARGET="messaging.platform.hanwhavision.cloud"
PORT=443

# -----------------------------------------------------------------------------
#  COMMANDS TO RUN  --  edit this list
#  Format:  "Short label|exit codes that count as OK|command to run"
#  The label is what appears in the report heading for that command.
#  Exit codes: 0 means success. List extra codes (comma-separated) that should
#  also count as a pass, e.g. curl's 52 = "connected, but empty reply".
#  ("timeout 20" stops a command after 20 seconds so the script can't hang.)
# -----------------------------------------------------------------------------
COMMANDS=(
  "Check DNS resolution|0|nslookup $TARGET"
  "Check TCP connectivity to port $PORT|0|nc -vz -w 5 $TARGET $PORT"
  "Test both resolution and HTTPS|0,52|curl -v --max-time 20 https://$TARGET/"
  "Verify TLS handshake|0|echo | timeout 20 openssl s_client -connect $TARGET:$PORT -servername $TARGET"
)

# -----------------------------------------------------------------------------
#  Nothing below this line normally needs changing
# -----------------------------------------------------------------------------
LINE="================================================================================"
SUB="--------------------------------------------------------------------------------"
REPORT_FILE="diagnostics_$(hostname)_$(date +%Y%m%d_%H%M%S).txt"

# Run a command with root rights: directly if already root, otherwise via sudo.
as_root() {
  if [ "$(id -u)" -eq 0 ]; then "$@"
  elif command -v sudo >/dev/null 2>&1; then sudo "$@"
  else
    echo "ERROR: root rights are needed to install OpenSSL, and sudo is not available." >&2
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

ensure_tools() {
  local ok=0
  #           command   apt             dnf/yum      zypper          pacman          apk
  ensure_tool openssl   openssl         openssl      openssl         openssl         openssl         || ok=1
  ensure_tool nslookup  dnsutils        bind-utils   bind-utils      bind            bind-tools      || ok=1
  ensure_tool nc        netcat-openbsd  nmap-ncat    netcat-openbsd  openbsd-netcat  netcat-openbsd  || ok=1
  ensure_tool curl      curl            curl         curl            curl            curl            || ok=1
  command -v openssl >/dev/null 2>&1 && echo " OpenSSL version: $(openssl version)"
  return $ok
}

main() {
  local os_name="unknown"
  [ -r /etc/os-release ] && os_name="$(. /etc/os-release && echo "${PRETTY_NAME:-$NAME}")"

  echo "$LINE"
  echo " DIAGNOSTIC REPORT"
  echo "$LINE"
  echo " Host     : $(hostname)"
  echo " OS       : $os_name ($(uname -r))"
  echo " User     : $(id -un)"
  echo " Date     : $(date '+%Y-%m-%d %H:%M:%S %Z')"
  echo "$LINE"
  echo

  echo "[ Required tools check ]"
  echo "$SUB"
  if ! ensure_tools; then
    echo " Continuing anyway; commands that need a missing tool will fail."
  fi
  echo

  local total=${#COMMANDS[@]} n=0 failed=0 summary=()
  for entry in "${COMMANDS[@]}"; do
    n=$((n + 1))
    local label="${entry%%|*}"
    local rest="${entry#*|}"
    local okcodes="${rest%%|*}"
    local cmd="${rest#*|}"

    echo "$LINE"
    echo "[$n/$total] $label"
    echo " \$ $cmd"
    echo "$SUB"
    # Run the command, merging errors into the output so nothing is hidden.
    bash -c "$cmd" 2>&1
    local rc=$?
    echo "$SUB"
    if [ $rc -eq 0 ]; then
      echo " Result: OK (exit code 0)"
      summary+=("  [ OK ]  $n. $label")
    elif [[ ",$okcodes," == *",$rc,"* ]]; then
      echo " Result: OK (exit code $rc is expected for this check)"
      summary+=("  [ OK ]  $n. $label")
    else
      echo " Result: FAILED (exit code $rc)"
      summary+=("  [FAIL]  $n. $label (exit code $rc)")
      failed=$((failed + 1))
    fi
    echo
  done

  echo "$LINE"
  echo " SUMMARY: $((total - failed)) of $total commands succeeded"
  echo "$LINE"
  printf '%s\n' "${summary[@]}"
  echo "$LINE"
}

# Show everything on screen AND save a copy to the report file.
main 2>&1 | tee "$REPORT_FILE"
echo
echo "Report saved to: $(pwd)/$REPORT_FILE"
