"""Drive the compiled proxy transport with a local relay through loss and recovery."""
import socket
import subprocess
import sys

with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    listener.settimeout(4)
    for mode in ("pong", "silent", "pong"):
        with subprocess.Popen([sys.argv[1], str(listener.getsockname()[1]), mode]) as proc:
            try:
                with listener.accept()[0] as peer, peer.makefile("rb") as stream:
                    peer.settimeout(3)
                    count = 0
                    try:
                        while header := stream.read(2):
                            assert header == b"\x89\x88"
                            mask, payload = stream.read(4), stream.read(8)
                            count += 1
                            if mode == "pong":
                                peer.sendall(b"\x8a\x08" + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))
                    except (ConnectionResetError, BrokenPipeError):
                        pass
                assert proc.wait(timeout=4) == 0
                assert count == 1 if mode == "silent" else count >= 3
            finally:
                if proc.poll() is None:
                    proc.kill()
print("heartbeat: responsive, stalled, reconnected")
