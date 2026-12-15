CONNECTIVITY DIAGNOSTICS - HOW TO RUN
=====================================
Tests whether this machine can reach messaging.platform.hanwhavision.cloud
(DNS, TCP port 443, HTTPS, TLS handshake) and prints a report you can
photograph or copy/paste. A copy is also saved as diagnostics_<host>_<time>.txt.

WINDOWS
  1. Copy run-diagnostics.bat to the PC (it is the only file needed).
  2. Right-click run-diagnostics.bat > "Run as administrator"
     (administrator rights are only needed if OpenSSL must be installed).
  3. When it finishes, the window stays open. Photograph it, or send the
     saved .txt file from the same folder as the .bat.

  Or download and run in one step from Command Prompt:
  curl -fsSLo run-diagnostics.bat https://raw.githubusercontent.com/JCEternal/BLAZE-Basic-Cloud-Test/main/run-diagnostics.bat && .\run-diagnostics.bat

LINUX
  1. Copy run-diagnostics.sh to the machine.
  2. Run:   sudo bash run-diagnostics.sh
     (sudo is only needed if openssl / nslookup / nc must be installed).
  3. Photograph the screen, or send the saved .txt file from the current folder.

  Or download and run in one step:
  curl -fsSL -o run-diagnostics.sh https://raw.githubusercontent.com/JCEternal/BLAZE-Basic-Cloud-Test/main/run-diagnostics.sh && sudo bash run-diagnostics.sh

The source/ folder is for maintainers only (editable PowerShell source and the
script that builds run-diagnostics.bat from it).
