"""Grades each model's hybrid top 5 against text search using the blind judgments.

better: first relevant page moves up, or 2+ more relevant pages in the top 5.
worse: the opposite. Both at once counts as same.
"""
import json

OUT = '/tmp/sl5/out'
r = json.load(open(f'{OUT}/ranked.json'))
J = {int(k): set(v) for k, v in json.load(open(f'{OUT}/judgments.json')).items()}


def stats(top, rel):
    hits = [i for i, p in enumerate(top) if p in rel]
    return (hits[0] if hits else 5), len(hits)


def cmp(new, old):
    b = new[0] < old[0] or new[1] - old[1] >= 2
    w = new[0] > old[0] or old[1] - new[1] >= 2
    return 'same' if b == w else ('better' if b else 'worse')


out = {}
for form in ('question', 'keywords'):
    base = [stats(t[form], J[t['id']]) for t in r['text']]
    row = {'text': {'p5': sum(s[1] for s in base) / 100, 'mrr': sum(1 / (s[0] + 1) for s in base if s[0] < 5) / 20}}
    for m, rows in r['models'].items():
        new = [stats(x[form]['hybrid'], J[x['id']]) for x in rows]
        verdict = [cmp(n, o) for n, o in zip(new, base)]
        row[m] = {'p5': sum(s[1] for s in new) / 100, 'mrr': sum(1 / (s[0] + 1) for s in new if s[0] < 5) / 20,
                  **{k: verdict.count(k) for k in ('better', 'same', 'worse')},
                  'worse_q': [x['id'] for x, v in zip(rows, verdict) if v == 'worse']}
    out[form] = row
json.dump(out, open(f'{OUT}/grades.json', 'w'), indent=1)
for form, row in out.items():
    print(form)
    for m, s in row.items():
        print(f'  {m:10} {s}')
