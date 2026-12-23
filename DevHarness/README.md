# Testing EmberType 2.0

The Swift package links to the app’s source files. Use a checkout that preserves symbolic links. The package tests cover text insertion, punctuation, speech models, the model comparison, license state and update requirements. They do not launch the installed app.

```sh
swift test --package-path DevHarness
```

One integration case needs a local trial fixture. To include it, start in the project root with Python 3.11 or later, the dependencies from [the fixture](../LicensingServer/requirements.txt) in a virtual environment and Xcode 26.2 selected.

```sh
python3 -B DevHarness/scripts/test-trials.py
```

This runs the Python tests and the Swift suite with a temporary loopback server, synthetic identifiers and an isolated database. Keep customer records, real licenses and signing keys out of tests.

[Model test methodology](MODEL-GUIDE.md) explains how the benchmark results in [ModelComparison.json](../VoiceInk/Resources/ModelComparison.json) were produced. Repeating the benchmarks downloads large datasets and optional model weights. The unit tests do not need these downloads.
