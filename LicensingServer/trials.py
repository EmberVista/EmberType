"""Single-host WSGI service for EmberType's one-time, pseudonymous Mac trial.

The reverse proxy terminates TLS, rate-limits and disables request logging.
The service never reads cookies or accepts account, license or speech data.
"""
import base64
from contextlib import closing
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import sqlite3
import sys
import time

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

DURATION = 7 * 86400
PATH = "/api/v1/trial"
HEX_DIGEST = re.compile(r"[a-f0-9]{64}")
NONCE = re.compile(r"[a-f0-9]{32}")


def encode(value):
    return base64.b64encode(value).decode("ascii")


def initialize(directory):
    """One explicit provisioning step. A missing store at runtime is an error."""
    directory = Path(directory)
    directory.mkdir(mode=0o700, parents=True, exist_ok=False)
    secret = secrets.token_bytes(32)
    signer = Ed25519PrivateKey.generate()
    public_key = encode(signer.public_key().public_bytes_raw())
    with (directory / "secret").open("xb") as f:
        f.write(secret + signer.private_bytes_raw())
    (directory / "secret").chmod(0o600)
    with closing(sqlite3.connect(directory / "ledger.db")) as db, db:
        db.execute("CREATE TABLE identity (fingerprint BLOB NOT NULL, last_time INTEGER NOT NULL)")
        db.execute("INSERT INTO identity VALUES (?, 0)",
                   (hashlib.sha256(secret + signer.public_key().public_bytes_raw()).digest(),))
        db.execute("""CREATE TABLE trials (
                       mac BLOB PRIMARY KEY NOT NULL, started INTEGER NOT NULL
                       CHECK (started >= 0)) WITHOUT ROWID""")
    return public_key


class Service:
    def __init__(self, directory, clock=time.time):
        directory = Path(directory)
        data = (directory / "secret").read_bytes()
        if len(data) != 64:
            raise RuntimeError("Invalid trial configuration")
        self.secret = data[:32]
        self.signer = Ed25519PrivateKey.from_private_bytes(data[32:])
        self.fingerprint = hashlib.sha256(self.secret + self.signer.public_key().public_bytes_raw()).digest()
        self.db = (directory / "ledger.db").resolve().as_uri() + "?mode=rw"
        self.clock = clock

    def issue(self, request):
        if type(request) is not dict or request.keys() - {"device", "nonce", "prior_start"}:
            raise ValueError
        device, nonce = request.get("device"), request.get("nonce")
        if not isinstance(device, str) or not HEX_DIGEST.fullmatch(device):
            raise ValueError
        if not isinstance(nonce, str) or not NONCE.fullmatch(nonce):
            raise ValueError
        prior = request.get("prior_start")
        if prior is not None and (type(prior) is not int or not 0 <= prior < 2**53):
            raise ValueError
        mac = hmac.digest(self.secret, device.encode("ascii"), "sha256")
        with closing(sqlite3.connect(self.db, uri=True, timeout=2)) as db, db:
            db.execute("BEGIN IMMEDIATE")
            fingerprint, last = db.execute("SELECT fingerprint, last_time FROM identity").fetchone()
            if fingerprint != self.fingerprint:
                raise RuntimeError("Incorrect trial configuration")
            now = int(self.clock())
            if now < max(1700000000, last):
                raise RuntimeError("Clock unavailable")
            db.execute("UPDATE identity SET last_time=?", (now,))
            # A previous local start can only shorten a trial. Conflict resolution
            # is atomic even when two users on the same Mac start simultaneously.
            start = min(prior, now) if prior is not None else now
            db.execute("""INSERT INTO trials (mac, started) VALUES (?, ?)
                          ON CONFLICT(mac) DO UPDATE SET started=min(started, excluded.started)
                          WHERE excluded.started < started""", (mac, start))
            start, = db.execute("SELECT started FROM trials WHERE mac=?", (mac,)).fetchone()
            if start > now:
                raise RuntimeError("Clock moved backwards")
        payload = json.dumps(dict(version=1, device=device, nonce=nonce, issued=now,
                                  started=start, expires=start + DURATION),
                             separators=(",", ":"), sort_keys=True).encode("ascii")
        return dict(payload=encode(payload), signature=encode(self.signer.sign(payload)))

    def __call__(self, env, respond):
        def send(status, obj):
            data = json.dumps(obj, separators=(",", ":")).encode()
            respond(status, [("Content-Type", "application/json"), ("Cache-Control", "no-store"),
                             ("Content-Length", str(len(data)))])
            return [data]

        if env["PATH_INFO"] != PATH or env.get("QUERY_STRING"):
            return send("404 Not Found", {})
        if env["REQUEST_METHOD"] != "POST":
            return send("405 Method Not Allowed", {})
        if env.get("CONTENT_TYPE", "").split(";")[0].strip() != "application/json":
            return send("415 Unsupported Media Type", {})
        try:
            length = int(env.get("CONTENT_LENGTH", ""))
            if length < 1 or length > 512:
                return send("413 Content Too Large", {})
            body = env["wsgi.input"].read(length)
            if len(body) != length:
                raise ValueError
            return send("200 OK", self.issue(json.loads(body)))
        except (TypeError, ValueError):
            return send("400 Bad Request", {})
        except (OSError, sqlite3.Error, RuntimeError):
            return send("503 Service Unavailable", {})


def application():
    return Service(os.environ["EMBER_TRIAL_DIRECTORY"])


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] != "init":
        raise SystemExit("Usage: python3 trials.py init /path/to/NEW-private-directory")
    os.umask(0o077)
    print(initialize(sys.argv[2]))  # Public verification key only.
