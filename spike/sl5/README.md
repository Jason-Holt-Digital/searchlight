# SL-5 semantic search spike (throwaway)

Not product code. Issue #15. Write-up: https://scratch.binaryloom.io/searchlight-sl5-semantic-spike/

- Model: `snowflake-arctic-embed-xs`, `onnx/model_quantized.onnx` from
  Hugging Face (int8, 22,972,992 bytes), run through `fonnx` 1.4.0's ONNX
  Runtime session with CLS pooling.
- `lib/vectors.dart`: one int8 vector per page with a float32 scale, a cosine
  scan, and reciprocal rank fusion (k = 60).
- Corpus: the storage bakeoff's `pdftotext` output of Jason's PDFs (not in
  git), normalized with `searchlight_pdf`.

Run from this folder:

    dart run bin/dump.dart MODEL.onnx TEXTS.json      # vectors, to check against a reference
    dart run bin/build.dart CORPUS MODEL.onnx OUT     # text index + vectors + timing JSON
    dart run bin/load.dart MODEL.onnx                 # session load time in a fresh process
    dart run bin/ask.dart MODEL.onnx OUT questions.json RESULTS.json HEADS.json

`results/` holds the Mac mini numbers, the 20 questions' ranked pages, and the
grades. HEADS.json holds book text and stays out of git.
