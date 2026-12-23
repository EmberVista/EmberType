#!/usr/bin/env python3
"""Real, loopback-only app/service interoperability. No production identifiers."""
from contextlib import closing
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import threading
from wsgiref.simple_server import make_server, WSGIRequestHandler

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "LicensingServer"))

from trials import initialize, Service, DURATION


class Quiet(WSGIRequestHandler):
    def log_message(self, *args):
        pass


def main():
    subprocess.run([sys.executable, "-B", "-m", "unittest", "-v"], cwd=ROOT / "LicensingServer", check=True)
    with tempfile.TemporaryDirectory() as temporary:
        state = Path(temporary) / "fixtures"
        key = initialize(state)
        # The first two requests stand for a new installation and a reinstall.
        # The third request is on the expiry boundary and the fourth migrates.
        times = iter([1900000000, 1900000000 + 86400, 1900000000 + DURATION, 1900000000 + DURATION])
        with make_server("127.0.0.1", 0, Service(state, clock=lambda: next(times)), handler_class=Quiet) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                result = subprocess.run(["swift", "test"], cwd=ROOT / "DevHarness",
                    env=dict(os.environ, ET_TEST_PORT=str(server.server_port), ET_TEST_VERIFY_KEY=key))
            finally:
                server.shutdown()
                thread.join()
        if result.returncode:
            raise SystemExit(result.returncode)
        with closing(sqlite3.connect(state / "ledger.db")) as db:
            starts = db.execute("SELECT started FROM trials ORDER BY started").fetchall()
            if starts != [(1900000000,), (1900000000 + 86400,)]:
                raise SystemExit("Unexpected number of Macs or incorrect restored start")
    print("PASS ephemeral WSGI service → Swift trial lifecycle, including reinstall and legacy migration")


if __name__ == "__main__":
    main()
