"""Embeds the SL-5 corpus and questions with one candidate model.

    uv run embed.py MODEL full     # every page, batched, for retrieval quality
    uv run embed.py MODEL timing   # 300 sample pages, one at a time, plus load time
    uv run embed.py MODEL xl       # German and Spanish versions of the questions
"""
import json, sys, time, os
import numpy as np

MODELS = {
    'arctic-xs': dict(file='model_quantized.onnx', max=512, q='Represent this sentence for searching relevant passages: ', d='', pool='cls'),
    'me5-small': dict(file='model_quantized.onnx', max=512, q='query: ', d='passage: ', pool='mean'),
    'gemma': dict(file='model_quantized.onnx', max=2048, q='task: search result | query: ', d='title: none | text: ', pool='sentence'),
    'arctic-m2': dict(file='model_int8.onnx', max=2048, q='query: ', d='', pool='cls'),
    'potion-ml': dict(file=None, max=None, q='', d='', pool='static'),
}
OUT = '/tmp/sl5/out'
name, mode = sys.argv[1], sys.argv[2]
cfg = MODELS[name]
mdir = f'/tmp/sl5/models/{name}'
pages = [json.loads(l) for l in open(f'{OUT}/pages.jsonl')]
questions = json.load(open('questions.json'))
queries = [q[f] for q in questions for f in ('question', 'keywords')]
sample = pages[::35][:300]


class Static:
    def __init__(self):
        from model2vec import StaticModel
        self.m = StaticModel.from_pretrained('minishlab/potion-multilingual-128M')
    def embed(self, texts, prefix=''):
        return self.m.encode([prefix + t for t in texts], max_length=None)
    def lengths(self, texts):
        return [len(self.m.tokenizer.encode(t, add_special_tokens=False).ids) for t in texts]


class Onnx:
    def __init__(self):
        import onnxruntime as ort
        from tokenizers import Tokenizer
        self.tok = Tokenizer.from_file(f'{mdir}/tokenizer.json')
        self.full = Tokenizer.from_file(f'{mdir}/tokenizer.json')
        self.full.no_truncation()
        self.tok.enable_truncation(cfg['max'])
        t0 = time.perf_counter()
        self.sess = ort.InferenceSession(f'{mdir}/{cfg["file"]}', providers=['CPUExecutionProvider'])
        self.load_ms = (time.perf_counter() - t0) * 1000
        self.inputs = [i.name for i in self.sess.get_inputs()]
        self.outputs = [o.name for o in self.sess.get_outputs()]
    def ids(self, text):
        return self.tok.encode(text).ids
    def run(self, batch_ids):
        n = max(len(x) for x in batch_ids)
        ids = np.zeros((len(batch_ids), n), dtype=np.int64)
        mask = np.zeros_like(ids)
        for i, x in enumerate(batch_ids):
            ids[i, :len(x)] = x
            mask[i, :len(x)] = 1
        feeds = {'input_ids': ids, 'attention_mask': mask}
        if 'token_type_ids' in self.inputs:
            feeds['token_type_ids'] = np.zeros_like(ids)
        if cfg['pool'] == 'sentence':
            v = self.sess.run(['sentence_embedding'], feeds)[0]
        else:
            h = self.sess.run([self.outputs[0]], feeds)[0]
            if cfg['pool'] == 'cls':
                v = h[:, 0]
            else:
                v = (h * mask[..., None]).sum(1) / mask.sum(1, keepdims=True)
        return v / np.linalg.norm(v, axis=1, keepdims=True)
    def embed(self, texts, prefix=''):
        all_ids = [self.ids(prefix + t) for t in texts]
        order = np.argsort([len(x) for x in all_ids])
        vecs = [None] * len(texts)
        budget = 16384
        i = 0
        while i < len(order):
            j = i
            while j < len(order) and (j - i + 1) * len(all_ids[order[j]]) <= budget:
                j += 1
            j = max(j, i + 1)
            batch = [all_ids[k] for k in order[i:j]]
            v = self.run(batch)
            for k, row in zip(order[i:j], v):
                vecs[k] = row
            i = j
            if i % 1000 < (j - i + 1):
                print(f'{name} {i}/{len(texts)}', file=sys.stderr, flush=True)
        return np.stack(vecs).astype(np.float32)
    def lengths(self, texts):
        return [len(self.full.encode(cfg['d'] + t).ids) for t in texts]


model = Static() if cfg['pool'] == 'static' else Onnx()

if mode == 'xl':
    xl = json.load(open('questions-xl.json'))
    np.save(f'{OUT}/{name}_xl.npy', model.embed([q[l] for q in xl for l in ('de', 'es')], cfg['q']))
elif mode == 'full':
    t0 = time.perf_counter()
    P = model.embed([p['text'] for p in pages], cfg['d'])
    Q = model.embed(queries, cfg['q'])
    lens = np.array(model.lengths([p['text'] for p in pages]))
    np.save(f'{OUT}/{name}_pages.npy', P)
    np.save(f'{OUT}/{name}_queries.npy', Q)
    json.dump({'model': name, 'dims': int(P.shape[1]), 'fullSeconds': time.perf_counter() - t0,
               'tokens': {q: int(np.percentile(lens, q)) for q in (50, 90, 99, 100)},
               'max': cfg['max'], 'truncated': int((lens > (cfg['max'] or 10**9)).sum()), 'pages': len(pages)},
              open(f'{OUT}/{name}_full.json', 'w'))
else:
    loads = []
    if cfg['pool'] != 'static':
        import onnxruntime as ort
        for _ in range(5):
            t0 = time.perf_counter()
            ort.InferenceSession(f'{mdir}/{cfg["file"]}', providers=['CPUExecutionProvider'])
            loads.append((time.perf_counter() - t0) * 1000)
    ms = []
    toks = []
    model.embed([sample[0]['text']], cfg['d'])
    for p in sample:
        t0 = time.perf_counter()
        if cfg['pool'] == 'static':
            model.embed([p['text']], cfg['d'])
        else:
            ids = model.ids(cfg['d'] + p['text'])
            toks.append(len(ids))
            model.run([ids])
        ms.append((time.perf_counter() - t0) * 1000)
    qms = []
    for q in queries:
        t0 = time.perf_counter(); model.embed([q], cfg['q']); qms.append((time.perf_counter() - t0) * 1000)
    pct = lambda xs, p: round(float(np.percentile(xs, p)), 2)
    json.dump({'model': name, 'loadMs': [round(x, 1) for x in loads], 'pageMs': {'p50': pct(ms, 50), 'p90': pct(ms, 90), 'max': pct(ms, 100)},
               'queryMs': {'p50': pct(qms, 50)}, 'tokensP50': int(np.median(toks)) if toks else None, 'pages': len(sample)},
              open(f'{OUT}/{name}_timing.json', 'w'))
    if cfg['pool'] != 'static':
        os.makedirs(f'/tmp/sl5/phone/{name}', exist_ok=True)
        json.dump({'pages': [model.ids(cfg['d'] + p['text']) for p in sample],
                   'queries': [model.ids(cfg['q'] + q) for q in queries]},
                  open(f'/tmp/sl5/phone/{name}/tokens.json', 'w'))
