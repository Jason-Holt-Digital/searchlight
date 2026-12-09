"""Ranks pages for every model, fuses with text search, and writes the blind
judging pool.

    uv run fuse.py arctic-xs me5-small ...
"""
import json, random, re, struct, sys
import numpy as np

OUT = '/tmp/sl5/out'
models = sys.argv[1:]
pages = [json.loads(l) for l in open(f'{OUT}/pages.jsonl')]
ids = [p['id'] for p in pages]
text_of = {p['id']: p['text'] for p in pages}
questions = json.load(open('questions.json'))
text_rank = json.load(open(f'{OUT}/text_top50.json'))


def int8(P):
    scale = np.abs(P).max(1, keepdims=True) / 127
    return np.clip(np.round(P / scale), -127, 127).astype(np.int8), scale[:, 0].astype(np.float32)


def write_slv(path, codes, scales):
    groups, gidx = [], {}
    with open(path, 'wb') as f:
        f.write(struct.pack('<Iii', 0x31564C53, codes.shape[1], codes.shape[0]))
        for i, pid in enumerate(ids):
            book, page = pid.rsplit(':', 1)
            g = gidx.setdefault(book, len(groups))
            if g == len(groups):
                groups.append(book)
            f.write(struct.pack('<iif', g, int(page), scales[i]))
            f.write(codes[i].tobytes())
        names = '\n'.join(groups).encode()
        f.write(struct.pack('<i', len(names)))
        f.write(names)


def rrf(lists, k=60):
    s = {}
    for l in lists:
        for r, x in enumerate(l):
            s[x] = s.get(x, 0) + 1 / (k + r + 1)
    return sorted(s, key=lambda x: -s[x])


results = {}
for m in models:
    P = np.load(f'{OUT}/{m}_pages.npy')
    Q = np.load(f'{OUT}/{m}_queries.npy')
    codes, scales = int8(P)
    write_slv(f'{OUT}/{m}.slv', codes, scales)
    rows = []
    for i, q in enumerate(questions):
        row = {'id': q['id']}
        for j, form in enumerate(('question', 'keywords')):
            scores = (codes.astype(np.float32) @ Q[2 * i + j]) * scales
            vec = [ids[k] for k in np.argsort(-scores)[:50]]
            row[form] = {'vector': vec[:5], 'hybrid': rrf([text_rank[i][form]['ids'], vec])[:5]}
        rows.append(row)
    results[m] = rows

json.dump({'text': [{'id': t['id'], 'question': t['question']['ids'][:5], 'keywords': t['keywords']['ids'][:5],
                     'totals': [t['question']['total'], t['keywords']['total']]} for t in text_rank],
           'models': results}, open(f'{OUT}/ranked.json', 'w'))

# Blind pool: every page any system put in a top 5, shuffled, with no labels.
random.seed(5)
stop = set('a an and the of to in is it i my me do does what when how can their they for on at as be by or with without into from after before this that there are was who which should next know get gets go far much someone'.split())
pool = {}
for i, q in enumerate(questions):
    s = set(text_rank[i]['question']['ids'][:5]) | set(text_rank[i]['keywords']['ids'][:5])
    for m in models:
        for form in ('question', 'keywords'):
            s |= set(results[m][i][form]['hybrid'])
    s = sorted(s)
    random.shuffle(s)
    pool[q['id']] = s
json.dump(pool, open(f'{OUT}/pool.json', 'w'))
words = {q['id']: [w for w in re.findall(r'[a-z]+', (q['question'] + ' ' + q['keywords']).lower()) if w not in stop and len(w) > 2] for q in questions}
with open(f'{OUT}/judge.txt', 'w') as f:
    for q in questions:
        f.write(f"\n### Q{q['id']}: {q['question']} | {q['keywords']} | expect: {q['expect']}\n")
        for pid in pool[q['id']]:
            t = text_of[pid]
            best, at = 0, 0
            for k in range(0, max(1, len(t) - 200), 40):
                w = t[k:k + 210].lower()
                c = sum(w.count(x[:5]) for x in words[q['id']])
                if c > best:
                    best, at = c, k
            f.write(f"{pid} | {t[:70]} ... {t[at:at + 210]}\n")
print({q: len(v) for q, v in pool.items()}, sum(len(v) for v in pool.values()))
