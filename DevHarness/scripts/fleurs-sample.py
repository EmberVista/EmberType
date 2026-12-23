#!/usr/bin/env python3
"""Extract the first 30 distinct prompts per requested FLEURS test archive.
Public read speech by Conneau et al., CC BY 4.0. Only reads the beginning of each
archive. No uploads, inference service or authentication. Requires curl, ffmpeg.
"""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import subprocess
import tarfile
import wave

REV = '70bb2e84b976b7e960aa89f1c648e09c59f894dd'
CONFIGS = dict(en='en_us', es='es_419', fr='fr_fr', de='de_de', pt='pt_br', it='it_it',
               ja='ja_jp', zh='cmn_hans_cn', ko='ko_kr', ar='ar_eg', vi='vi_vn',
               nl='nl_nl', el='el_gr', pl='pl_pl', ru='ru_ru', uk='uk_ua', hi='hi_in')
COUNT = 30
CURL = ['curl', '-q', '--proto', '=https', '--proto-redir', '=https',
        '-fsSL', '--max-time', '180', '--connect-timeout', '12']


def prepare(root, language):
    target = root/'audio'/language
    target.mkdir(exist_ok=True, parents=True)
    (root/'refs').mkdir(exist_ok=True)
    config = CONFIGS[language]
    output = root/'refs'/(language+'.json')
    base = f'https://huggingface.co/datasets/google/fleurs/resolve/{REV}/data/{config}'
    refs = {}
    if output.is_file():
        saved = json.loads(output.read_text())
        if saved['revision'] == REV and len(saved['rows']) == COUNT and all(
            (target/k).is_file() and hashlib.sha256((target/k).read_bytes()).hexdigest() == r['sha256']
            for k, r in saved['rows'].items()
        ):
            print(language, 'already prepared', flush=True)
            return
    text = subprocess.check_output(CURL + ['--retry', '2', '--max-filesize', '12000000', base+'/test.tsv'])
    for line in text.decode('utf-8').splitlines():
        columns = line.split('\t')
        if len(columns) >= 6:
            refs[columns[1]] = (columns[0], columns[2])
    # Only stream regular WAV members. Never unpack untrusted paths or links.
    seen, rows = set(), {}
    fetch = subprocess.Popen(CURL + ['--range', '0-67108863', base+'/audio/test.tar.gz'],
                             stdout=subprocess.PIPE)
    try:
        with tarfile.open(fileobj=fetch.stdout, mode='r|gz') as archive:
            for entry in archive:
                if not entry.isfile() or not re.fullmatch(r'test/\d+\.wav', entry.name):
                    continue
                key = entry.name.split('/')[1]
                if key not in refs:
                    continue
                prompt, ref = refs[key]
                if prompt in seen:
                    continue
                if not (0 < entry.size < 16_000_000) or not ref.strip():
                    raise ValueError(f'Unexpected {language} input: {key}')
                seen.add(prompt)
                pcm = subprocess.check_output(['ffmpeg', '-loglevel', 'error', '-protocol_whitelist', 'pipe',
                        '-f', 'wav', '-i', 'pipe:0', '-ar', '16000', '-ac', '1', '-f', 's16le', 'pipe:1'],
                        input=archive.extractfile(entry).read())
                if not pcm:
                    raise ValueError(f'No samples: {key}')
                buffer = io.BytesIO()
                with wave.open(buffer, 'wb') as out:
                    out.setparams((1, 2, 16000, 0, 'NONE', 'not compressed'))
                    out.writeframes(pcm)
                wav = buffer.getvalue()
                (target/key).write_bytes(wav)
                rows[key] = dict(prompt=prompt, reference=ref, frames=len(pcm)//2,
                                 sha256=hashlib.sha256(wav).hexdigest())
                if len(rows) == COUNT:
                    break
    finally:
        if fetch.poll() is None:
            fetch.terminate()
        fetch.stdout.close()
        fetch.wait()
    if len(rows) != COUNT:
        raise ValueError(f'Partial {language} sample, got {len(rows)}/{COUNT}')
    output.write_text(json.dumps(dict(revision=REV, config=config, rows=rows), ensure_ascii=False, indent=2)+'\n')
    print(language, len(rows), 'distinct prompts,', round(sum(r['frames'] for r in rows.values())/16000, 1),
          'seconds', flush=True)


if __name__ == '__main__':
    cmd = argparse.ArgumentParser(description=__doc__)
    cmd.add_argument('root', type=Path)
    cmd.add_argument('language', choices=CONFIGS, nargs='+')
    args = cmd.parse_args()
    for code in args.language:
        prepare(args.root, code)
