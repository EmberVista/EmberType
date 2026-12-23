# Build notes for EmberType 2.0 (216)

For normal use, [download the signed app](https://embertype.com/download-started/). The builds below are for inspecting or modifying the source. They are unsigned, use placeholder service settings and do not install anything.

## Source for this release

The [versioned package](https://embertype.com/source/) contains the Mac app source, dependencies, license notices, a file manifest and a build script. The package was frozen before publication, so its internal notes refer to a release candidate. The app sources match the released build 216. The GitHub tag uses the same app files, with updated documentation and a smaller set of development and test tools.

Use an Apple silicon Mac, Xcode 26.2 with the command line tools selected, CMake, Git and Python 3.11 or later. The deployment target is macOS 14. The build tools may require a newer system.

Download the [source archive](https://embertype.com/download/EmberType-2.0-216-source.tar.gz) and its [checksum](https://embertype.com/download/EmberType-2.0-216-source.tar.gz.sha256) into an empty directory. Run these commands from there.

```sh
shasum -a 256 -c EmberType-2.0-216-source.tar.gz.sha256
tar -xzf EmberType-2.0-216-source.tar.gz
cd EmberType-2.0-216-source
python3 -B build.py --verify-only
python3 -B build.py ../EmberType-local-build
```

The last command requires a new output directory. It prepares a separate working tree with local dependencies and compiles the Release configuration. Build logs and the Derived directory are in the output directory. See the archive README for the preparation step if you want to edit the project first.

## Working from the repository

The checkout uses network access for the pinned Swift packages and whisper.cpp. The local Swift package in `LocalSpeech` is shared with the [test suite](DevHarness/README.md). The Xcode project keeps the original VoiceInk name and uses the EmberType scheme.

For a clean checkout, create an ignored file at `VoiceInk/Services/Secrets.swift` with the following placeholder. Never add an API token, private key or customer data to the tree.

```swift
enum Secrets {
    static let polarOrganizationId = "00000000-0000-0000-0000-000000000000"
}
```

From the repository root, build the macOS framework and compile with the checked-in package versions.

```sh
make check setup
xcodebuild -project VoiceInk.xcodeproj -scheme EmberType \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath .build/Derived -onlyUsePackageVersionsFromResolvedFile \
  ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM= EMBER_TRIAL_PUBLIC_KEY= \
  EMBER_POLAR_BENEFIT_IDS= SKIP_INSTALL=YES build
```

The output is `.build/Derived/Build/Products/Release/EmberType.app`. Keep development builds separate from your installed copy and use a distinct bundle identifier and your own signing identity for local development. The official app uses EmberType’s signing, update and activation services. Private credentials are separate from this source.

## Licenses

The [GPLv3](LICENSE) covers the EmberType application. See the [component credits](VoiceInk/Resources/SoftwareLicenses.txt) and [speech model notices](VoiceInk/Resources/SpeechModelNotices.txt) for upstream terms. Optional speech model downloads are separate from the application source.
