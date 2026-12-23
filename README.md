# EmberType 2.0 for Mac

Hold Right Command, say what you want to write, then release the key. EmberType types the result where your cursor is. With a downloaded speech model, dictation runs on your Mac and works offline after setup.

**[Download EmberType for Mac](https://embertype.com/download-started/)** · [Setup guide](https://embertype.com/docs/) · [What changed in 2.0](CHANGELOG.md)

The signed, Apple-notarized app runs on Apple silicon with macOS 14 or later. Try it for seven days without an email address or payment card. A **[lifetime license is $39](https://embertype.com/#pricing)** for one person on up to three Macs, including future updates. Existing licenses include 2.0.

![EmberType Home with the Right Command shortcut, microphone, local speech model and recent transcripts](docs/screenshots/home.webp)

## Using EmberType

- **Start on Home.** Check your microphone and shortcut, then choose **Try dictation**. Your practice sentence stays out of History.
- **Choose a model for your languages.** Compare download sizes, processing times and recognition errors. The [published tests](https://embertype.com/recommended-models/) cover 13 models across 17 languages. Coverage varies by model.
- **Correct a name once.** Save a spelling or a phrase in [Dictionary](https://embertype.com/docs/#dictionary). For example, [a saved replacement](docs/screenshots/dictionary.webp) can expand “my studio” to “Brightside Studio” offline.
- **Reuse a transcript.** Search History, play back a recording, copy the text or export it. You can also transcribe an [audio or video file](https://embertype.com/docs/#transcribe-audio).

| Compare local speech models | Find a previous dictation |
| :--- | :--- |
| [![Spanish and Japanese benchmark results by model](docs/screenshots/model-comparison.webp)](docs/screenshots/model-comparison.webp) | [![History with a searchable list, transcript and playback controls](docs/screenshots/history.webp)](docs/screenshots/history.webp) |

## What stays on your Mac

Connect to the internet to start a trial or verify a license and download a model. A reinstall or a clock change may require another check. Activation does not use your recordings or transcripts.

For offline dictation, choose a downloaded model, turn off [text enhancement](https://embertype.com/docs/#enhancement) and check for **On this Mac** on Home. A cloud speech model sends audio to its provider. Optional cloud enhancement can send text and any context you enable. [Privacy details](https://embertype.com/privacy/)

## Source and credits

This repository contains the Mac app source for version 2.0, build 216. EmberVista adapted [VoiceInk](https://github.com/Beingpax/VoiceInk) and released the changes described in the [changelog](CHANGELOG.md) under the [GNU General Public License v3](LICENSE). The original project and folder names remain in the Xcode project.

[Build notes](BUILDING.md) · [Source package with dependencies](https://embertype.com/source/) · [Software and model credits](VoiceInk/Resources/SoftwareLicenses.txt)

For help with a purchase, use [license recovery](https://embertype.com/docs/#license-help) or email [contact@embertype.com](mailto:contact@embertype.com). Keep keys, receipts and transcripts out of public issues.
