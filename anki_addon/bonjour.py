"""Bonjour/mDNS advertisement via macOS's built-in `dns-sd` tool.

Anki's bundled Python has no zeroconf, so we let the system mDNSResponder do
the work. The watch app reads `ip` and `port` from the TXT record.
"""

from __future__ import annotations

import socket
import subprocess

from aqt.addons import AddonManager

# Anki writes "addon.<module>" loggers to logs/addons/<module>/<module>.log
logger = AddonManager.get_logger(__name__)

SERVICE_TYPE = "_ankiremote._tcp"
SERVICE_NAME = "AnkiRemote"
STARTUP_CHECK_SECS = 0.5

# Runs dns-sd and kills it once our stdin pipe closes. The OS closes the pipe
# whenever Anki exits (even on a crash), so the advertisement never outlives
# Anki. The shell exits with dns-sd's exit code if dns-sd dies on its own.
_WRAPPER = '/usr/bin/dns-sd "$@" & pid=$!; (read _; kill $pid) <&0 & wait $pid'


class Advertisement:
    def __init__(self, port: int) -> None:
        local_ip = get_local_ip()
        self._proc = subprocess.Popen(
            [
                "/bin/sh", "-c", _WRAPPER, "dns-sd",
                "-R", SERVICE_NAME, SERVICE_TYPE, "local", str(port),
                f"ip={local_ip}", f"port={port}",
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
        )
        # Use wait(), not communicate(): communicate() closes stdin, which
        # would make the wrapper kill dns-sd right away.
        try:
            self._proc.wait(timeout=STARTUP_CHECK_SECS)
        except subprocess.TimeoutExpired:
            # Still running after the check window: registration is live.
            logger.info("Bonjour: advertising %s at %s:%d", SERVICE_TYPE, local_ip, port)
            return
        assert self._proc.stderr is not None
        raise RuntimeError(
            f"dns-sd exited with code {self._proc.returncode}: "
            f"{self._proc.stderr.read().decode(errors='replace')}"
        )

    def stop(self) -> None:
        """Close the pipe, which makes the wrapper kill dns-sd."""
        assert self._proc.stdin is not None
        self._proc.stdin.close()
        self._proc.wait(timeout=STARTUP_CHECK_SECS * 4)


def get_local_ip() -> str:
    """Get the local IP address used for LAN communication."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        return s.getsockname()[0]
    finally:
        s.close()
