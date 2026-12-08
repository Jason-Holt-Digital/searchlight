#!/bin/sh
# Extracts page text from every PDF in DIR_OF_PDFS into OUT_DIR/<name>.txt,
# one form feed after each page (pdftotext's default).
#
# On macOS, files the file provider has evicted (the `dataless` flag, for
# example iCloud Drive files not on this Mac) are skipped: reading one would
# download it.
set -eu

if [ $# -ne 2 ]; then
  echo "usage: corpus.sh DIR_OF_PDFS OUT_DIR" >&2
  exit 64
fi
src=$1
out=$2
command -v pdftotext >/dev/null || { echo "pdftotext not found (install poppler)" >&2; exit 69; }
mkdir -p "$out"

extracted=0
skipped=0
failed=0
names='|'
for pdf in "$src"/*.pdf "$src"/*.PDF; do
  [ -f "$pdf" ] || continue
  if [ "$(uname)" = Darwin ] && stat -f %Sf "$pdf" | grep -q dataless; then
    echo "skip (evicted): $pdf" >&2
    skipped=$((skipped + 1))
    continue
  fi
  name=$(basename "$pdf" | sed 's/\.[Pp][Dd][Ff]$//' | tr -c 'A-Za-z0-9\n' '-')
  case $names in
    *"|$name|"*)
      echo "fail: $pdf: another PDF in this run also writes $name.txt" >&2
      failed=$((failed + 1))
      continue
      ;;
  esac
  names="$names$name|"
  if pdftotext -enc UTF-8 "$pdf" "$out/$name.txt"; then
    extracted=$((extracted + 1))
  else
    echo "fail: $pdf" >&2
    failed=$((failed + 1))
  fi
done
echo "extracted $extracted, skipped $skipped evicted, failed $failed" >&2
[ "$failed" -eq 0 ]
