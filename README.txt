BLAZE CLOUD CONNECTIVITY DIAGNOSTICS - HOW TO RUN
=================================================
Use these when a BLAZE VMS server has trouble connecting to the Hanwha Vision
cloud portal. Run the script ON THE BLAZE SERVER itself (firewall and proxy
rules often differ between machines). It prints a report you can photograph
or copy/paste, and also saves it as diagnostics_<host>_<time>.txt.

WHAT IT CHECKS
  - BLAZE server service and BLAZE CloudConnector Service are running,
    and the BLAZE web port (8000) is listening
  - Network settings (IP address, gateway, DNS servers)
  - Proxy settings (including the system proxy Windows services use)
  - Clock: compares this server's time with Hanwha's (wrong time breaks TLS
    and cloud logins) and whether time sync is running
  - Detailed DNS / TCP / HTTPS / TLS tests for messaging.platform.hanwhavision.cloud
  - Every host in Hanwha's "BLAZE: Network Requirements" article on TCP 443:
    DNS, connection, and whether the certificate is trusted (catches SSL
    inspection by firewalls or antivirus)
  - STUN on UDP 33000 (live video), which also shows the site's public IP
  The SUMMARY near the end lists every result as OK, WARN or FAIL.
  The ANALYSIS at the very end explains each problem in plain English:
  "What it means" (the most likely cause, e.g. a firewall blocking a port,
  SSL inspection, DNS filtering, a wrong clock or an out-of-date certificate
  list) and "What to do". It compares with fonts.gstatic.com (a Google
  server) to tell a general internet problem from one specific to Hanwha.
  Source of the endpoint list:
  https://support.hanwhavision.com/hc/en-001/articles/53117010617235

WINDOWS
  1. Copy run-diagnostics.bat to the BLAZE server (it is the only file needed).
  2. Right-click run-diagnostics.bat > "Run as administrator"
     (administrator rights are only needed if OpenSSL must be installed).
  3. When it finishes (about 30 seconds), the window stays open. Photograph
     the ANALYSIS at the end (and the SUMMARY above it), or better, send the
     saved .txt file from the same folder as the .bat.

  Or download and run in one step from Command Prompt:
  curl -fsSLo run-diagnostics.bat https://raw.githubusercontent.com/HVAFAE/BLAZE-Basic-Cloud-Test/main/run-diagnostics.bat && .\run-diagnostics.bat

LINUX
  1. Copy run-diagnostics.sh to the machine.
  2. Run:   sudo bash run-diagnostics.sh
     (sudo is only needed if openssl / nslookup / nc must be installed).
  3. Photograph the ANALYSIS at the end (and the SUMMARY above it), or better,
     send the saved .txt file from the current folder.

  Or download and run in one step:
  curl -fsSL -o run-diagnostics.sh https://raw.githubusercontent.com/HVAFAE/BLAZE-Basic-Cloud-Test/main/run-diagnostics.sh && sudo bash run-diagnostics.sh

The source/ folder is for maintainers only (editable PowerShell source and the
script that builds run-diagnostics.bat from it).
