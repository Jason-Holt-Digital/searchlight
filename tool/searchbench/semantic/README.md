# Semantic search evaluation data

Questions, judgments and the grader for semantic search (SEM-0 in
`docs/plans/2026-12-09-semantic-search-plan.md`). Book text never enters this
folder: pages are named by book slug and page number only, and the books stay
on the machine that runs the evaluation.

| File | What it holds |
| --- | --- |
| `questions.json` | The 20 tuning questions: as typed (`question`), as a rules keyword (`keywords`), in German (`de`) and Spanish (`es`), and where an answer was expected (`expect`) |
| `judgments.json` | Relevant pages per tuning question, as `<book>:<page>`, from the SL-5 trial's blind judging |
| `heldout.json` | 20 held-out questions (15 English; 5 French, Italian or Portuguese) and 10 questions with no answer in the library, written before any tuning. Not judged yet: SEM-6 judges every page a setting returns, blind |
| `trial.json` | The SL-5 trial's top 5 per question for text search, hybrid search and vector search with multilingual-e5-small |
| `grade.dart` | The grading rule |

The grading rule compares a ranking's top 5 with a baseline's. Better: the
first relevant page moves up, or at least two more relevant pages appear.
Worse: the opposite. A ranking that is both, or neither, is the same.

`test/tool/semantic_grade_test.dart` regrades `trial.json` and checks that it
reproduces the trial's results: 12 better, 8 same, 0 worse as typed; 8, 8, 4
by keyword (questions 6, 7, 12 and 18 worse); and a relevant page in the
vector top 5 for 18, 9 and 11 of 20 questions in English, German and Spanish.

`trial.json` was regenerated with the trial's scripts (branch
`spike/sl-5-semantic-search`, commit 406c752) because the trial kept its
ranked lists outside git. With searchlight 0.3.0, Python ONNX Runtime 1.31.1
and the pinned model, the scripts reproduce every number in the trial report,
including P@5 and MRR.
