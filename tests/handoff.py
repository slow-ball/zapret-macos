"""Intel e2e runner only. Switch strategies with one HTTPS connection open."""
import http.client
import os
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import time


def exchange(connection):
    connection.request("GET", "/generate_204", headers={"Connection": "keep-alive"})
    response = connection.getresponse()
    response.read()
    assert response.status == 204 and not response.will_close


def switch(script, strategy):
    guard = Path("/var/run/zapret-macos.guard")
    current = Path("/opt/zapret-macos/current")
    assert current.read_text().strip() != strategy
    owner, worker = guard.read_text().split()
    interface = socket.if_nametoindex("utun50")
    context = ssl.create_default_context(cafile="/etc/ssl/cert.pem")
    connection = http.client.HTTPSConnection("www.google.com", timeout=8, context=context)
    try:
        exchange(connection)
        before = connection.sock
        # Keep a response open across the handoff, then reuse the same TLS socket.
        connection.request("GET", "/robots.txt", headers={"Connection": "keep-alive"})
        download = connection.getresponse()
        assert download.status == 200 and not download.will_close
        assert download.read(1)
        with subprocess.Popen(["sudo", "-n", script, "start", strategy], stdout=subprocess.DEVNULL) as command:
            retained = True
            while command.poll() is None:
                try:
                    retained &= socket.if_nametoindex("utun50") == interface
                except OSError:
                    retained = False
                time.sleep(0.01)
            assert command.returncode == 0
        assert retained and socket.if_nametoindex("utun50") == interface
        next_owner, next_worker = guard.read_text().split()
        assert next_owner == owner and next_worker != worker
        assert current.read_text().strip() == strategy
        assert Path("/var/run/zapret-macos.nfqws-ready").exists()
        assert not Path("/var/run/zapret-macos.handoff").exists()
        assert download.read()
        exchange(connection)
        assert connection.sock is before
        print("Interface and HTTPS connection retained", flush=True)
    finally:
        connection.close()


if __name__ == "__main__":
    if os.environ.get("GITHUB_ACTIONS") != "true":
        sys.exit("Run in the disposable e2e environment only")
    switch(os.environ["Z"], "nfqws general (ALT13)")
