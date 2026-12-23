# How to verify the local speech comparison

The app loads `VoiceInk/Resources/ModelComparison.json` directly from its bundle. The website builder embeds those same counts into its page and produces the companion CSV. Browsing the comparison in the app never sends a language preference, starts a download or changes the active model. “Show model” opens that model's normal card.

## Scope and limits

The December 2026 run used an Apple M4 Pro with 24 GB of memory and macOS 27.2.1. The five Core ML options run through the app's local speech package. The eight Whisper files run through its Whisper context with voice activity detection enabled. Speech was 16 kHz mono, with the spoken language selected when supported. V3 and Ultra detected the language automatically. The comparison covers all 13 bundled download choices. Apple Speech, user imports and cloud services are outside the experiment.

- We sampled the first 30 distinct prompt IDs in each of 17 [Google FLEURS](https://huggingface.co/datasets/google/fleurs) test archives by Conneau and colleagues. The revision is pinned in `scripts/fleurs-sample.py`. This gave 510 public recordings, about 99.7 minutes. We ran only supported combinations, for 155 measurements and 4,650 transcripts. The test does not measure code-switching, live dictation or every dialect of a language.
- We used [LibriSpeech](https://www.openslr.org/12/) by Panayotov, Chen, Povey and Khudanpur. For test-other we picked the quarter, halfway and three-quarter indices among each speaker's sorted filenames, giving 99 clips from 33 speakers and 1,800 words. For dev-clean we used all 73 clips from speaker 1272 and 1,150 words, matching [this subset](https://huggingface.co/datasets/hf-internal-testing/librispeech_asr_dummy). The five Core ML results come from the prior December run using the same local engines. The eight Whisper runs used the same 172 reference keys in the same order. This added 26 measurements and 2,236 transcripts.
- Both sources are licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). We converted the audio and normalized text for scoring. Individual test transcripts and mixed-case spellings are machine output. No customer speech, licenses, machine identities or account data are involved.

We use total token edit distance divided by total reference tokens. We count substitutions, insertions and deletions, which allows error rates above 100%. FLEURS text uses Unicode NFKC and case folding. We ignore punctuation and formatting, join apostrophes and remove common Arabic vowel marks and tatweel, retaining letters, marks, digits and accents. Mandarin with simplified references and Japanese use non-space character units. Other languages use words. English audiobooks use the original word normalization, including expansion of four English abbreviations. No spelling fix, text enhancement or app dictionary runs before scoring. Different normalizations or language varieties can materially affect results.

Timing is the median over the final 98 harder English clips, excluding the first and any model preparation. The median recording was 5.43 seconds. Core ML includes opening and reading the WAV. Whisper starts with decoded samples. Download estimates for Whisper include the benchmark weights and, where applicable, the compressed Core ML encoder from the same pinned revision. They use decimal MB. The other five estimates use the app labels. Leave additional room on disk for installation. Timings vary with load, hardware and thermal state. Differences of a few milliseconds or a single word may be noise.

## Reproduce locally

Start from the app repository on Apple silicon with Xcode, Python 3, curl and ffmpeg. Use a new scratch directory for each measurement so an old run cannot satisfy a new one. First run `make setup` if the pinned Whisper framework is absent. Only the preparation and download commands need the internet. Allow several tens of GB of free space for the model files, compiled caches and audio. This shell example uses Bash.

```bash
set -euo pipefail
base="$(mktemp -d /private/tmp/EmberType-benchmark.XXXXXX)"
scripts=DevHarness/scripts
swift build --package-path DevHarness -c release
bash "$scripts/fleurs-whisper.sh" "$base"
mkdir -p "$base/libri"
for set in test-other dev-clean; do
  curl -q --proto '=https' --proto-redir '=https' -fLSs --retry 2 \
    "https://www.openslr.org/resources/12/$set.tar.gz" -o "$base/libri/$set.tar.gz"
done
python3 -B "$scripts/guide-english.py" "$base" --prepare
python3 -B "$scripts/fleurs-sample.py" "$base" en es fr de pt it ja zh ko ar vi nl el pl ru uk hi
python3 -B "$scripts/whisper-weights.py" "$base" ggml-{base,base.en,tiny,tiny.en,large-v2,large-v3,large-v3-turbo,large-v3-turbo-q5_0}.bin
models=(v2 v3 ultra nano cohere turbo tiny tiny_en base base_en turbo_full large3 large2)
python3 -B "$scripts/fleurs-run.py" "$base" "${models[@]}" --download
python3 -B "$scripts/guide-english.py" "$base" --models "${models[@]}"
python3 -B "$scripts/score-model-guide.py" "$base" "$base/libri" "$base/recount.json"
```

The scorer also accepts the two evidence folders in the private release review as the first two arguments, without audio or an inference run. It fails on empty or duplicate measurements, missing model files, mismatched clips, invalid timing or incomplete English runs. Never publish output from `--partial`. Review any change to language IDs, coverage, sample counts, scores, model names and timings together. Update the native tests and rebuild the site and CSV from the reviewed resource. Keep raw recordings and the model cache out of Git.
