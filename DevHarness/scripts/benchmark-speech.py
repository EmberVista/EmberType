#!/usr/bin/env python3
"""Compare raw local ASR on a fixed 33-speaker sample of LibriSpeech test-other."""
import argparse
import collections
import hashlib
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import tarfile
import tempfile
import wave

ROOT = Path(__file__).resolve().parents[1]
MODELS = ["v2", "v3", "ultra", "nano", "cohere"]


def sample(archive):
    checksum = hashlib.md5()  # OpenSLR's published dataset identifier
    with archive.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    if checksum.hexdigest() != "fb5a50374b501bb3bac4815ee91d3135":
        raise ValueError("Expected the original OpenSLR test-other.tar.gz")
    speakers = collections.defaultdict(dict)
    with tarfile.open(archive) as data:
        for item in data:
            if item.name.endswith(".trans.txt"):
                for line in data.extractfile(item).read().decode().splitlines():
                    key, text = line.split(" ", 1)
                    speakers[key.split("-")[0]][key + ".wav"] = text
    selected = {}
    for utterances in speakers.values():
        for quarter in (1, 2, 3):
            name = sorted(utterances)[len(utterances) * quarter // 4]
            selected[name] = utterances[name]
    if len(selected) != 99:
        raise ValueError("Incomplete sample")
    return selected


def convert(archive, sample_names, folder):
    with tarfile.open(archive) as data:
        for item in data:
            name = Path(item.name).stem + ".wav"
            if not item.name.endswith(".flac") or name not in sample_names:
                continue
            audio = subprocess.run(
                ["ffmpeg", "-loglevel", "error", "-i", "pipe:0", "-f", "s16le", "-ar", "16000", "-ac", "1", "pipe:1"],
                input=data.extractfile(item).read(), stdout=subprocess.PIPE, check=True)
            with wave.open(str(folder / name), "wb") as output:
                output.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
                output.writeframes(audio.stdout)


def words(text):
    text = re.sub("[’']", "", text.lower())
    for abbreviation, full in [("mr.", "mister"), ("mrs.", "missus"), ("dr.", "doctor"), ("st.", "saint")]:
        text = text.replace(abbreviation, full)
    return text.translate(str.maketrans({k: " " for k in '.,!?:;“”"()–—-'})).split()


def distance(reference, hypothesis):
    previous = list(range(len(hypothesis) + 1))
    for i, ref in enumerate(reference):
        current = [i + 1]
        for j, hyp in enumerate(hypothesis):
            current.append(min(previous[j] + (ref != hyp), current[-1] + 1, previous[j + 1] + 1))
        previous = current
    return previous[-1]


def score(name, lines, refs):
    results = {}
    for line in lines:
        if not line.startswith('{"file":'):
            continue
        item = json.loads(line)
        filename = item["file"]
        if filename in refs:
            if filename in results or "raw" not in item:
                raise ValueError(f"Duplicate or failed transcription for {filename}")
            results[filename] = item
    if results.keys() != refs.keys():
        raise ValueError(f"Missing {len(refs) - len(results)} transcripts for {name}")
    count = sum(len(words(text)) for text in refs.values())
    errors = sum(distance(words(ref), words(results[key]["raw"])) for key, ref in refs.items())
    timing = [float(row["seconds"]) for row in list(results.values())[1:] if "seconds" in row]
    median = f"{1000 * statistics.median(timing):.1f} ms" if timing else "unavailable"
    print(f"{name}   {errors}/{count}   {100 * errors / count:.2f}% WER   median {median}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--logs", nargs="+", type=Path, help="Score saved ETHarness JSON lines instead of running inference")
    group.add_argument("--models", nargs="+", choices=MODELS, default=MODELS)
    args = parser.parse_args()
    refs = sample(args.archive)
    if args.logs:
        for path in args.logs:
            with path.open() as stream:
                score(path.stem, stream, refs)
        return
    subprocess.run(["swift", "build", "-c", "release"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        convert(args.archive, refs, folder)
        for model in args.models:
            output = subprocess.run([ROOT / ".build/release/ETHarness", model, *sorted(folder.glob("*.wav"))],
                                    env=dict(os.environ, ETHARNESS_LANGUAGE="en", ETHARNESS_DOWNLOAD="0", ETHARNESS_TOKENS="0"),
                                    text=True, stdout=subprocess.PIPE, check=True)
            score(model, output.stdout.splitlines(), refs)


if __name__ == "__main__":
    main()
