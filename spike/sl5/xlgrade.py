"""Cross-language check: vector-only top 5 for the English, German and Spanish
question forms, scored against the blind judgments. Pages nobody judged yet go
to xl_judge.txt.

    python3 xlgrade.py MODEL ...
"""
import json, os, sys
import numpy as np

OUT = '/tmp/sl5/out'
models = sys.argv[1:]
ids = [json.loads(l)['id'] for l in open(f'{OUT}/pages.jsonl')]
J = {int(k): set(v) for k, v in json.load(open(f'{OUT}/judgments.json')).items()}
judged = {int(k): set(v) for k, v in json.load(open(f'{OUT}/pool.json')).items()}
extra = json.load(open(f'{OUT}/judged_extra.json')) if os.path.exists(f'{OUT}/judged_extra.json') else {}
for k, v in extra.items():
    judged[int(k)] |= set(v)
res, todo = {}, {}
for m in models:
    P = np.load(f'{OUT}/{m}_pages.npy')
    Q = np.load(f'{OUT}/{m}_queries.npy')[0::2]
    X = np.load(f'{OUT}/{m}_xl.npy')
    forms = {'en': Q, 'de': X[0::2], 'es': X[1::2]}
    res[m] = {}
    for lang, M in forms.items():
        tops = [[ids[k] for k in np.argsort(-(P @ M[i]))[:5]] for i in range(20)]
        hits = 0
        rel = 0
        for i, t in enumerate(tops):
            q = i + 1
            r = [p for p in t if p in J[q]]
            hits += bool(r)
            rel += len(r)
            for p in t:
                if p not in judged[q]:
                    todo.setdefault(q, set()).add(p)
        res[m][lang] = {'hit5': hits, 'p5': rel / 100}
json.dump(res, open(f'{OUT}/xl_grades.json', 'w'), indent=1)
for m, r in res.items():
    print(m, r)
pages = {p['id']: p['text'] for p in map(json.loads, open(f'{OUT}/pages.jsonl'))}
with open(f'{OUT}/xl_judge.txt', 'w') as f:
    for q in sorted(todo):
        f.write(f'\n### Q{q}\n')
        for p in sorted(todo[q]):
            f.write(f'{p} | {pages[p][:260]}\n')
print('unjudged', sum(len(v) for v in todo.values()))
