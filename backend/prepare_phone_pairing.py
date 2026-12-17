"""Prepare an isolated Debug pairing for a Mac-hosted TOVA backend."""
import argparse
import base64
import ipaddress
import json
import os
from pathlib import Path
import subprocess
import tempfile

from dotenv import dotenv_values
from serve_phone import PRIVATE_NETWORKS


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("address", type=ipaddress.IPv4Address, help="Mac LAN IPv4 address")
    parser.add_argument("--port", type=int, default=8766)
    args = parser.parse_args()
    if not any(args.address in network for network in PRIVATE_NETWORKS):
        parser.error("Use the Mac's private LAN address")
    if not 1 <= args.port <= 65535:
        parser.error("Invalid port")
    config = dotenv_values(Path(__file__).with_name(".env"))
    token = (os.getenv("TOVA_CLIENT_TOKEN") or config.get("TOVA_CLIENT_TOKEN") or "").strip()
    if not token:
        parser.error("Configure TOVA_CLIENT_TOKEN in backend/.env first")

    os.umask(0o077)
    folder = Path(tempfile.mkdtemp(prefix="tova-phone-", dir="/private/tmp"))
    host = subprocess.check_output(["/usr/sbin/scutil", "--get", "LocalHostName"], text=True).strip() + ".local"
    cert = folder / "server.pem"
    key = folder / "server.key"
    subprocess.run([
        "/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048",
        "-sha256", "-nodes", "-days", "30", "-subj", f"/CN={host}",
        "-addext", f"subjectAltName=IP:{args.address},DNS:{host}", "-addext", "basicConstraints=critical,CA:FALSE",
        "-addext", "keyUsage=critical,digitalSignature", "-addext", "extendedKeyUsage=serverAuth",
        "-keyout", str(key), "-out", str(cert),
    ], check=True)
    der = folder / "server.der"
    subprocess.run(["/usr/bin/openssl", "x509", "-in", str(cert), "-outform", "DER", "-out", str(der)], check=True)
    pairing = {"url": f"https://{host}:{args.port}", "token": token,
               "certificate": base64.b64encode(der.read_bytes()).decode("ascii")}
    (folder / "pairing.json").write_text(json.dumps(pairing), encoding="utf-8")
    print(folder)


if __name__ == "__main__":
    main()
