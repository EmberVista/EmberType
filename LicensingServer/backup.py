"""Online SQLite backup and restore checks. Never copy the signing secret."""
from contextlib import closing
import os
from pathlib import Path
import sqlite3
import sys
import tempfile

from trials import Service


def readonly(path):
    return sqlite3.connect(Path(path).resolve().as_uri() + "?mode=ro")


def check(directory, backup):
    expected = Service(directory).fingerprint
    with closing(readonly(backup)) as db:
        if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
            raise RuntimeError("Ledger integrity check failed")
        rows = db.execute("SELECT fingerprint, last_time FROM identity").fetchall()
        if len(rows) != 1 or rows[0][0] != expected:
            raise RuntimeError("The signing identity and ledger do not match")
        bad = db.execute("""SELECT 1 FROM trials WHERE length(mac) != 32 OR started < 0
                            OR started > ? LIMIT 1""", (rows[0][1],)).fetchone()
        if bad:
            raise RuntimeError("Invalid trial record")


def backup(directory, destination):
    destination = Path(destination)
    # Exclusive publication prevents an operator typo from replacing either
    # the live database or a prior good copy. Only a checked snapshot appears.
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        staged = Path(tmp) / "ledger.db"
        staged.touch(mode=0o600, exist_ok=False)
        with closing(readonly(Path(directory) / "ledger.db")) as src, closing(sqlite3.connect(staged)) as dst:
            src.backup(dst)
        check(directory, staged)
        os.link(staged, destination)


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in {"create", "check"}:
        raise SystemExit("Usage: python3 backup.py create|check /protected/path/to/snapshot.db")
    os.umask(0o077)
    action = backup if sys.argv[1] == "create" else check
    action(os.environ["EMBER_TRIAL_DIRECTORY"], sys.argv[2])
    print("PASS trial ledger snapshot matches the configured identity")
