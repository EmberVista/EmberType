#!/usr/bin/env python3
"""Use verified OpenSLR archives and the same speech and Whisper runners as the app.

The two public reference sets must match the 1.2 measurements byte for word.
Run after fleurs-whisper.sh, whisper-weights.py and swift build -c release.
No network, customer data or user model cache required.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import runpy
import subprocess
import tarfile
import wave

HERE = Path(__file__).resolve().parent
BENCH = runpy.run_path(str(HERE/'benchmark-speech.py'))
RUN = runpy.run_path(str(HERE/'fleurs-run.py'))
ALL = [*RUN['CORE'], *RUN['WHISPER']]


def clean_sample(archive):
    # OpenSLR's published archive identifier. Audio comes from the same complete
    # dev-clean source as the 73-row validation set used by the 1.2 benchmark.
    digest = hashlib.md5()
    with archive.open('rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            digest.update(chunk)
    if digest.hexdigest() != '42e2234ba48799c1f50f24a7926300a1':
        raise ValueError('Expected OpenSLR dev-clean.tar.gz')
    selected = {}
    with tarfile.open(archive) as data:
        for item in data:
            if not item.isfile() or not item.name.startswith('LibriSpeech/dev-clean/1272/') or not item.name.endswith('.trans.txt'):
                continue
            for line in data.extractfile(item).read().decode('utf-8').splitlines():
                key, text = line.split(' ', 1)
                selected[key+'.wav'] = text
    return selected


def prepare(root, reference):
    folder = root/'libri'/'audio'
    folder.mkdir(exist_ok=True, parents=True)
    checks = {}
    for name, archive, sample, count, words in (
        ('test-other', 'test-other.tar.gz', BENCH['sample'], 99, 1800),
        ('clean', 'dev-clean.tar.gz', clean_sample, 73, 1150)
    ):
        original = root/'libri'/archive
        result = sample(original)
        if (len(result) != count or sum(len(BENCH['words'](t)) for t in result.values()) != words or
            (reference and result != json.loads((reference/(name+'-reference.json')).read_text()))):
            raise ValueError('Review source text or audio IDs for '+name)
        (folder.parent/(name+'-reference.json')).write_text(json.dumps(result, sort_keys=True)+'\n')
        BENCH['convert'](original, result, folder)
        for key in sorted(result):
            with wave.open(str(folder/key)) as wav:
                if wav.getframerate() != 16000 or wav.getnchannels() != 1 or wav.getnframes() <= 0:
                    raise ValueError(key)
                checks[key] = dict(frames=wav.getnframes(),
                                   sha256=hashlib.sha256((folder/key).read_bytes()).hexdigest())
        print('Prepared',name,count,'recordings and',words,'reference words', flush=True)
    (folder.parent/'audio.json').write_text(json.dumps(checks, indent=2)+'\n')


def run(root, model):
    folder = root/'libri'
    inputs = json.loads((folder/'audio.json').read_text())
    names = [name for subset in ['test-other','clean']
             for name in sorted(json.loads((folder/(subset+'-reference.json')).read_text()))]
    if len(inputs) != 172 or list(inputs) != names:
        raise ValueError('Wrong number or order of English WAVs')
    files = [folder/'audio'/name for name in names]
    if not all(f.parent == folder/'audio' and f.is_file() and
               hashlib.sha256(f.read_bytes()).hexdigest() == inputs[f.name]['sha256'] for f in files):
        raise ValueError('Changed input file')
    env = dict(os.environ, ETHARNESS_LANGUAGE='en', ETHARNESS_TOKENS='0',
               ETHARNESS_MODELS=str(root/'checkpoints'), ETHARNESS_DOWNLOAD='0',
               CFFIXED_USER_HOME=str(root/'profile'))
    (root/'profile').mkdir(exist_ok=True)
    core = model in RUN['CORE']
    command = ([RUN['APP']/'.build/release/ETHarness', model] if core else
               [root/'WhisperBenchmark', root/'checkpoints'/('ggml-'+RUN['WHISPER'][model]+'.bin')])
    print('Running', model, flush=True)
    finished = subprocess.run([*command, *files], env=env, capture_output=True, timeout=1800)
    lines = finished.stdout if core else finished.stderr
    rows = [json.loads(line.decode('utf-8')) for line in lines.split(b'\n') if line.startswith(b'{"file":')]
    if finished.returncode or [r['file'] for r in rows] != names or any(
            not isinstance(r.get('raw'),str) or not math.isfinite(float(r['seconds'])) or
            float(r['seconds']) <= 0 for r in rows):
        raise RuntimeError('Incomplete or invalid measurement for '+model)
    output = ''.join(json.dumps({k:r[k] for k in ('file','raw','seconds')},
                                ensure_ascii=False)+'\n' for r in rows)
    (folder/f'2.0-{model}.jsonl').write_text(output)
    print('Measured',model,len(rows),'clips',flush=True)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('root', type=Path)
    cli.add_argument('--prepare', action='store_true')
    cli.add_argument('--reference', type=Path, help='Optional 1.2 evidence directory')
    cli.add_argument('--models', nargs='+', choices=ALL)
    args = cli.parse_args()
    if args.prepare:
        prepare(args.root.resolve(), args.reference)
    if not args.prepare and not args.models:
        cli.error('Choose --prepare, --models or both')
    for key in args.models or []:
        run(args.root.resolve(), key)
