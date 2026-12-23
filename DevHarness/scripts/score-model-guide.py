#!/usr/bin/env python3
"""Generate the app's comparison from public test logs. No network or app data."""
import argparse
import json
import math
from pathlib import Path
import re
import runpy
import statistics
import unicodedata

HERE = Path(__file__).resolve().parent
APP = HERE.parents[1]
RUN = runpy.run_path(str(HERE/'fleurs-run.py'))
SAMPLE = runpy.run_path(str(HERE/'fleurs-sample.py'))
BENCHMARK = runpy.run_path(str(HERE/'benchmark-speech.py'))
distance = BENCHMARK['distance']
words = BENCHMARK['words']
SIZES = {'v2':466, 'v3':485, 'ultra':634, 'nano':457, 'cohere':4300, 'turbo':574,
         'tiny_en':93, 'tiny':93, 'base_en':186, 'base':186, 'large2':4269, 'large3':4271, 'turbo_full':2798}
CORE_IDS = {'v2':'parakeet-tdt-0.6b-v2', 'v3':'parakeet-tdt-0.6b-v3', 'ultra':'parakeet-ultra',
            'nano':'cohere-transcribe-2.0-nano', 'cohere':'cohere-transcribe-2.0'}
IDS = {**CORE_IDS, **{k:'ggml-'+v for k,v in RUN['WHISPER'].items()}}
NAMES = {'v2':'Parakeet V2', 'v3':'Parakeet V3', 'ultra':'Parakeet Ultra',
         'nano':'Cohere Transcribe 2 Nano', 'cohere':'Cohere Transcribe 2',
         'turbo':'Whisper Large v3 Turbo (Quantized)', 'tiny_en':'Whisper Tiny (English)',
         'tiny':'Whisper Tiny', 'base_en':'Whisper Base (English)', 'base':'Whisper Base',
         'large2':'Whisper Large v2', 'large3':'Whisper Large v3', 'turbo_full':'Whisper Large v3 Turbo'}
NOTES = {
    'v2':'A quick choice for English dictation. It skips language detection.',
    'v3':'Detects 25 European languages automatically, so you can switch languages between recordings.',
    'ultra':'Detects the same 25 languages as V3. It made fewer mistakes on our harder English clips.',
    'nano':'A compact option for 14 languages. Select the language for short phrases.',
    'cohere':'The full model uses more memory than Nano. Try it if you often have to correct words.',
    'turbo':'A smaller download than full Turbo with the same language choices. Set the spoken language for short clips.',
    'tiny_en':'A very small English-only download. Check names and short phrases carefully.',
    'tiny':'The smallest multilingual download. Expect more corrections on difficult speech.',
    'base_en':'A small English-only option for Macs with limited storage.',
    'base':'A smaller multilingual option to try if storage is tight.',
    'large2':'An earlier multilingual model. It supports 99 languages and needs more space than Turbo.',
    'large3':'A full-size multilingual model. Allow extra space and time for processing.',
    'turbo_full':'A larger version of Turbo. Compare it with the smaller quantized version on the same recording.'
}
ORDER = ['v3','ultra','v2','nano','cohere','turbo','base_en','base','tiny_en','tiny','turbo_full','large3','large2']



def units(text, code):
    # Keep accents and digits. Do not translate, spell out numbers, strip
    # fillers, or change script variants to improve the model's score.
    source = unicodedata.normalize('NFKC', text).casefold()
    normalized = []
    for c in source:
        if c in "'‘’ʼ" or (code == 'ar' and (c == 'ـ' or '\u064b' <= c <= '\u065f')):
            continue
        cat = unicodedata.category(c)
        if cat == 'Cf':
            continue
        normalized.append(c if cat[0] in 'LMN' else ' ')
    tokens = ''.join(normalized).split()
    return list(''.join(tokens)) if code in ('ja','zh') else tokens


def read(path):
    return json.loads(path.read_text(encoding='utf-8'))


def score(log, refs, tokenize, order=None):
    rows = {}
    for raw in log.read_text(encoding='utf-8').splitlines():
        item = json.loads(raw)
        key = item['file']
        if (key in rows or not isinstance(item.get('raw'), str) or
                not math.isfinite(float(item['seconds'])) or float(item['seconds']) <= 0):
            raise ValueError(f'Duplicate or failed transcription in {log.name}')
        rows[key] = item
    if order is not None:
        if list(rows) != order:
            raise ValueError(f'Wrong sequence, missing or extra recordings in {log.name}')
        rows = {key:rows[key] for key in order if key in refs}
    if rows.keys() != refs.keys() or not refs:
        raise ValueError(f'Incomplete or mismatched {log.name}')
    total = sum(len(tokenize(ref)) for ref in refs.values())
    edits = sum(distance(tokenize(ref), tokenize(rows[k]['raw'])) for k,ref in refs.items())
    if total == 0:
        raise ValueError('No reference tokens')
    return {'edits':edits, 'units':total}, list(rows.values())


def coverage(model, langs):
    if model in ('v2','base_en','tiny_en'):
        return ['en']
    if model in ('v3','ultra'):
        return 'bg hr cs da nl en et fi fr de el hu it lv lt mt pl pt ro sk sl es sv ru uk'.split()
    if model in ('nano','cohere'):
        return RUN['COHERE']
    if model in ('tiny', 'base', 'large2'):
        return [k for k in langs if k != 'yue']
    return list(langs)


def collect(root, english, partial=False):
    source = (APP/'VoiceInk/Models/PredefinedModels.swift').read_text()
    languages = dict(re.findall(r'"([a-z]{2,3})":\s*"(.+?)"', source.split('static let allLanguages = [')[-1]))
    if len(languages) != 100 or 'auto' in languages:
        raise ValueError('Review app language identifiers')
    result = {'schema':1, 'languages':languages, 'samples':{}, 'models':[]}
    sets = {}
    for code, config in SAMPLE['CONFIGS'].items():
        batch = read(root/'refs'/(code+'.json'))
        rows = batch['rows']
        if (batch['revision'] != SAMPLE['REV'] or batch['config'] != config or
            len(rows) != SAMPLE['COUNT'] or len({r['prompt'] for r in rows.values()}) != len(rows)):
            raise ValueError(f'Invalid {code} reference')
        sets[code] = {key:r['reference'] for key,r in rows.items()}
        result['samples'][code] = {'config':config, 'clips':len(rows),
                                    'seconds':round(sum(r['frames'] for r in rows.values())/16000,1),
                                    'metric':'CER' if code in ('ja','zh') else 'WER'}
    libri = {k:read(english/(k+'-reference.json')) for k in ('test-other','clean')}
    ordered = [name for refs in libri.values() for name in sorted(refs)]
    if len(libri['test-other']) != 99 or len(libri['clean']) != 73 or len(set(ordered)) != 172:
        raise ValueError('Incorrect LibriSpeech sample')
    for model in ORDER:
        languages_for_model = sorted(coverage(model, languages))
        entry = dict(id=IDS[model], key=model, name=NAMES[model], mb=SIZES[model], note=NOTES[model],
                     languages=languages_for_model, tests={})
        result['models'].append(entry)
        log = english/f'2.0-{model}.jsonl'
        # The original five Core ML runs used these same engine and audio IDs.
        if not log.is_file() and model in CORE_IDS:
            log = english/f'1.2-{model}.jsonl'
        if log.is_file() or not partial:
            for sample, refs in libri.items():
                stats, records = score(log, refs, words, ordered)
                if stats['units'] != (1800 if sample == 'test-other' else 1150):
                    raise ValueError('Incorrect LibriSpeech word count')
                entry['tests'][sample] = stats
                if sample == 'test-other':
                    entry['warmMS'] = round(1000*statistics.median(float(x['seconds']) for x in records[1:]))
        for code, refs in sets.items():
            if code not in languages_for_model:
                continue
            log = root/'results'/f'{model}-{code}.jsonl'
            if not log.is_file() and partial:
                continue
            stats, _ = score(log, refs, lambda t:units(t, code))
            entry['tests'][code] = stats
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('sample',type=Path)
    parser.add_argument('libri',type=Path)
    parser.add_argument('out',type=Path)
    parser.add_argument('--partial', action='store_true',help='Inspect runs in progress, never ship this output')
    args = parser.parse_args()
    data = collect(args.sample, args.libri, args.partial)
    for sample in ['test-other','clean',*data['samples']]:
        scores = {m['key']:m['tests'][sample] for m in data['models'] if sample in m['tests']}
        print(sample,*(f"{k} {100*s['edits']/s['units']:.2f}" for k,s in scores.items()))
    args.out.write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
