"""Copies models, pre-tokenized pages and vector files into the iOS app's
asset folder and writes its manifest.

    python3 phone_assets.py ASSET_DIR arctic-xs me5-small ...
"""
import json, os, shutil, sys

SPEC = {
    'arctic-xs': dict(files=['model_quantized.onnx'], inputs=['input_ids', 'attention_mask', 'token_type_ids'], output='last_hidden_state', pool='cls', dims=384),
    'me5-small': dict(files=['model_quantized.onnx'], inputs=['input_ids', 'attention_mask', 'token_type_ids'], output='last_hidden_state', pool='mean', dims=384),
    'gemma': dict(files=['model_quantized.onnx', 'model_quantized.onnx_data'], inputs=['input_ids', 'attention_mask'], output='sentence_embedding', pool='sentence', dims=768),
    'arctic-m2': dict(files=['model_int8.onnx'], inputs=['input_ids', 'attention_mask'], output='sentence_embedding', pool='sentence', dims=768),
}
dest, names = sys.argv[1], sys.argv[2:]
manifest = []
for n in names:
    s = SPEC[n]
    d = f'{dest}/{n}'
    os.makedirs(d, exist_ok=True)
    for f in s['files']:
        if not os.path.exists(f'{d}/{f}'):
            os.link(f'/tmp/sl5/models/{n}/{f}', f'{d}/{f}')
    shutil.copy(f'/tmp/sl5/phone/{n}/tokens.json', f'{d}/tokens.json')
    shutil.copy(f'/tmp/sl5/out/{n}.slv', f'{d}/vectors.slv')
    if n == 'arctic-xs':
        pages = [json.loads(l) for l in open('/tmp/sl5/out/pages.jsonl')]
        json.dump([p['text'] for p in pages[::35][:300]], open(f'{d}/texts.json', 'w'))
    manifest.append({'name': n, 'file': s['files'][0], 'inputs': s['inputs'], 'output': s['output'], 'pool': s['pool'], 'dims': s['dims']})
json.dump(manifest, open(f'{dest}/manifest.json', 'w'), indent=1)
print(manifest)
