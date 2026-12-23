#!/usr/bin/env python3
"""Fetch only the named public benchmark weights. Verify each before use."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

meta = json.loads(Path(__file__).with_name('whisper-benchmark.json').read_text())
cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument('root', type=Path)
cli.add_argument('files', nargs='+', choices=meta['files'])
args = cli.parse_args()
out = args.root/'checkpoints'
out.mkdir(parents=True, exist_ok=True)
for name in args.files:
    expected = meta['files'][name]
    target = out/name
    temp = out/(name+'.partial')
    if not target.exists():
        if shutil.disk_usage(out).free < 7_000_000_000:
            raise OSError('Low disk space')
        url = 'https://huggingface.co/ggerganov/whisper.cpp/resolve/'+meta['revision']+'/'+name
        subprocess.run(['curl','-q','--proto','=https','--proto-redir','=https','--max-time','900',
                        '-fsSL','--retry','2','--max-filesize','3110000000',url,'-o',temp], check=True)
    with (target if target.exists() else temp).open('rb') as f:
        checksum = hashlib.sha256()
        for chunk in iter(lambda:f.read(1<<20), b''):
            checksum.update(chunk)
    if checksum.hexdigest() != expected:
        raise ValueError(f'{name} checksum mismatch')
    if not target.exists():
        temp.rename(target)
    print(name, 'verified', flush=True)
