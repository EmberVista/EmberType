import base64
import concurrent.futures
import io
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from cryptography.exceptions import InvalidSignature
from trials import Service, initialize, DURATION, PATH
from backup import backup, check


class TrialTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.directory = Path(tmp.name) / "state"
        self.verify = Ed25519PublicKey.from_public_bytes(base64.b64decode(initialize(self.directory)))
        self.now = 1900000000
        self.service = Service(self.directory, lambda: self.now)
        self.request = {"device": "a"*64, "nonce": "b"*32}

    def claims(self, **kwargs):
        reply = self.service.issue(self.request | kwargs)
        raw = base64.b64decode(reply["payload"])
        sig = base64.b64decode(reply["signature"])
        self.verify.verify(sig, raw)
        with self.assertRaises(InvalidSignature):
            self.verify.verify(sig, raw + b"x")
        return json.loads(raw)

    def test_deadline_survives_reinstall_and_server_restart(self):
        first = self.claims()
        self.now += DURATION
        self.service = Service(self.directory, lambda: self.now)
        again = self.claims(nonce="c"*32)
        self.assertEqual(again["expires"], first["expires"])
        self.assertEqual(again["expires"], self.now)
        self.assertNotEqual(again["nonce"], first["nonce"])
        self.assertEqual(self.claims(device="d"*64)["expires"], self.now + DURATION)

    def test_prior_state_cannot_extend(self):
        self.assertEqual(self.claims(prior_start=self.now + DURATION)["started"], self.now)
        earlier = self.now - DURATION - 100
        self.assertEqual(self.claims(prior_start=earlier)["started"], earlier)
        self.assertEqual(self.claims(prior_start=self.now)["started"], earlier)
        self.assertEqual(self.claims()["started"], earlier)

    def test_simultaneous_enrollments(self):
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            results = list(pool.map(lambda i: self.claims(nonce=f"{i:032x}"), range(32)))
        self.assertEqual(len({r["nonce"] for r in results}), 32)
        self.assertEqual(len({r["started"] for r in results}), 1)
        with sqlite3.connect(self.directory / "ledger.db") as db:
            rows = db.execute("SELECT mac, started FROM trials").fetchall()
            self.assertEqual(len(rows), 1)
            self.assertEqual(len(rows[0][0]), 32)
            self.assertNotEqual(rows[0][0], bytes.fromhex(self.request["device"]))
            self.assertNotIn(b"a"*64, (self.directory / "ledger.db").read_bytes())

    def call(self, data=None, **kwargs):
        status = []
        raw = json.dumps(self.request if data is None else data).encode()
        env = {"PATH_INFO": PATH, "REQUEST_METHOD": "POST", "CONTENT_TYPE": "application/json",
               "wsgi.input": io.BytesIO(raw), "CONTENT_LENGTH": str(len(raw))}
        payload = self.service(env | kwargs, lambda s, h: status.append((s, dict(h))))
        self.assertEqual(status[0][1]["Cache-Control"], "no-store")
        self.assertNotIn(b"a"*64, payload[0])
        return int(status[0][0][:3]), json.loads(payload[0])

    def test_contract(self):
        status, reply = self.call()
        self.assertEqual(status, 200)
        self.verify.verify(base64.b64decode(reply["signature"]), base64.b64decode(reply["payload"]))
        self.assertEqual(self.call(REQUEST_METHOD="GET")[0], 405)
        self.assertEqual(self.call(QUERY_STRING="debug=1")[0], 404)
        self.assertEqual(self.call(CONTENT_TYPE="text/plain")[0], 415)
        self.assertEqual(self.call(CONTENT_LENGTH="513")[0], 413)
        self.assertEqual(self.call(CONTENT_LENGTH="11")[0], 400)

    def test_no_extra_data_or_bad_input(self):
        for patch in ({"device":"x"*64}, {"nonce":"short"}, {"device":12}, {"audio":"x"},
                      {"email":"x"}, {"prior_start":True}, {"prior_start":-1}, {"prior_start":1<<64}):
            self.assertEqual(self.call(self.request | patch), (400, {}))
        self.assertEqual(self.call([]), (400, {}))

    def test_missing_database_is_never_recreated(self):
        self.claims()
        path = self.directory / "ledger.db"
        path.rename(self.directory / "old")
        self.assertEqual(self.call(), (503, {}))
        self.assertFalse(path.exists())

    def test_clock_or_secret_mismatch_denies(self):
        self.claims()
        self.now -= 1
        self.assertEqual(self.call(), (503, {}))
        self.now += 2
        (self.directory / "secret").write_bytes(b"x"*64)
        self.service = Service(self.directory, lambda: self.now)
        self.assertEqual(self.call(), (503, {}))
        with self.assertRaises(FileExistsError):
            initialize(self.directory)

    def test_consistent_private_snapshot_preserves_expiration(self):
        first = self.claims()
        target = self.directory.parent / "restore"
        target.mkdir()
        snapshot = target / "ledger.db"
        backup(self.directory, snapshot)
        self.assertEqual(snapshot.stat().st_mode & 0o777, 0o600)
        self.assertEqual(list(target.iterdir()), [snapshot])
        with self.assertRaises(FileExistsError):
            backup(self.directory, snapshot)
        other = self.directory.parent / "other"
        initialize(other)
        with self.assertRaises(RuntimeError):
            check(other, snapshot)
        (target / "secret").write_bytes((self.directory / "secret").read_bytes())
        check(target, snapshot)
        self.service = Service(target, lambda: self.now)
        self.now += DURATION
        self.assertEqual(self.claims()["expires"], first["expires"])
