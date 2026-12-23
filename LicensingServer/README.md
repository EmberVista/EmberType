# Trial verification tests

The desktop app and this service share a trial verification protocol. The [integration suite](../DevHarness/README.md) runs the service locally on loopback with temporary keys, a synthetic clock and a disposable SQLite ledger. The server is separate from the Mac app build.

No production state or credentials are required. Keep test data and any private configuration outside Git. See [trial privacy](https://embertype.com/privacy/#trial) for what the official service processes.
