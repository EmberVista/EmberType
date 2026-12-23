#!/usr/bin/env python3
"""Run release ETHarness or the app's Whisper runner on the exact same local inputs."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time

APP = Path(__file__).resolve().parents[1]
CORE = ('v2', 'v3', 'ultra', 'nano', 'cohere')
WHISPER = {'turbo':'large-v3-turbo-q5_0', 'tiny':'tiny', 'base':'base',
           'base_en':'base.en', 'tiny_en':'tiny.en', 'large2':'large-v2',
           'large3':'large-v3', 'turbo_full':'large-v3-turbo'}
PARAKEET = 'en es de fr it pt nl pl el ru uk'.split()
COHERE = 'en es de fr it pt nl pl el ja zh ko ar vi'.split()
ALL = list(dict.fromkeys(PARAKEET + COHERE + ['hi']))


def run(root, model, lang, download):
    out = root/'results'/f'{model}-{lang}.jsonl'
    out.parent.mkdir(exist_ok=True)
    meta = json.loads((root/'refs'/(lang+'.json')).read_text())
    rows = meta['rows']
    files = [root/'audio'/lang/name for name in rows]
    if len(rows) != 30 or not all(f.is_file() and f.parent == root/'audio'/lang and
                hashlib.sha256(f.read_bytes()).hexdigest() == rows[f.name]['sha256'] for f in files):
        raise ValueError('Invalid recording set')
    if out.exists() and [json.loads(row)['file'] for row in out.read_text().splitlines()] == list(rows):
        print(model, lang, 'already measured', flush=True)
        return
    env = dict(os.environ, ETHARNESS_LANGUAGE=lang, ETHARNESS_TOKENS='0', ETHARNESS_MODELS=str(root/'checkpoints'),
               ETHARNESS_DOWNLOAD=('1' if download else '0'), CFFIXED_USER_HOME=str(root/'profile'))
    (root/'profile').mkdir(exist_ok=True)
    if model in CORE:
        command = [APP/'.build/release/ETHarness', model]
    else:
        command = [root/'WhisperBenchmark', root/'checkpoints'/('ggml-'+WHISPER[model]+'.bin')]
    started = time.monotonic()
    print(model, lang, 'starting', flush=True)
    result = subprocess.run([*command, *files], env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, timeout=1800)
    lines = result.stdout if model in CORE else result.stderr
    # Whisper diagnostics can include incomplete UTF-8 token fragments.
    # Parse only the separate, complete JSON records, keeping decoding strict.
    measured = [json.loads(row.decode('utf-8')) for row in lines.split(b'\n') if row.startswith(b'{"file":')]
    if result.returncode or [r['file'] for r in measured] != list(rows) or any('raw' not in r for r in measured):
        (root/'results'/f'{model}-{lang}.error').write_bytes(result.stderr + b'\n' + result.stdout)
        raise RuntimeError(f'{model}/{lang} failed or incomplete. No score. See local diagnostic file.')
    formatted = [{k:r[k] for k in ['file','raw','seconds']} for r in measured]
    out.write_text(''.join(json.dumps(r, ensure_ascii=False)+'\n' for r in formatted))
    print(model, lang, len(measured), 'clips in', round(time.monotonic()-started, 1), 'seconds', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root', type=Path)
    parser.add_argument('models', nargs='+', choices=list(CORE)+list(WHISPER))
    parser.add_argument('--download', action='store_true', help='Allow ETHarness to retrieve missing pinned Core ML weights')
    parser.add_argument('--languages', nargs='+', choices=ALL)
    args = parser.parse_args()
    for model in args.models:
        languages = (['en'] if model in ('v2', 'base_en', 'tiny_en') else PARAKEET if model in ('v3','ultra')
                     else COHERE if model in ('nano','cohere') else ALL)
        for lang in languages:
            if not args.languages or lang in args.languages:
                run(args.root.resolve(), model, lang, args.download)
