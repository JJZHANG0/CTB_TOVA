"""Run the Debug HTTPS backend on the selected Mac LAN interface as DHCP changes."""
import argparse
import ipaddress
from pathlib import Path
import signal
import subprocess
import sys
import threading


PRIVATE_NETWORKS = tuple(ipaddress.ip_network(net) for net in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))


def lan_address(interface):
    result = subprocess.run(["/usr/sbin/ipconfig", "getifaddr", interface], text=True, capture_output=True)
    if result.returncode:
        return None
    try:
        address = ipaddress.IPv4Address(result.stdout.strip())
    except ValueError:
        return None
    return str(address) if any(address in network for network in PRIVATE_NETWORKS) else None


def stop(child):
    if child and child.poll() is None:
        child.terminate()
        try:
            child.wait(timeout=6)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--interface", default="en0")
    parser.add_argument("--port", type=int, default=8766)
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error("Invalid port")
    folder = Path(__file__).resolve().parent
    stopping = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: stopping.set())
    signal.signal(signal.SIGINT, lambda *_: stopping.set())
    child, bound = None, None
    try:
        while not stopping.is_set():
            address = lan_address(args.interface)
            if address != bound or (child and child.poll() is not None):
                stop(child)
                child, bound = None, address
                if address:
                    child = subprocess.Popen([
                        sys.executable, "-m", "uvicorn", "app:app", "--app-dir", str(folder),
                        "--host", address, "--port", str(args.port), "--ssl-keyfile", str(folder / "server.key"),
                        "--ssl-certfile", str(folder / "server.pem"), "--ssl-ciphers", "ECDHE+AESGCM:ECDHE+CHACHA20",
                        "--no-access-log",
                    ])
            stopping.wait(5)
    finally:
        stop(child)


if __name__ == "__main__":
    main()
