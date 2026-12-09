#!/bin/sh
# Builds the two openly licensed books the example app searches into
# assets/books/. Run from example/. Needs curl, unzip, pandoc and uv.
#
# SRD 5.1 is Wizards of the Coast's own PDF. The Fate Core SRD is licensed
# only as HTML (the Fate Core PDF is "All rights reserved"), so the PDF is
# typeset from that HTML with Typst, justified, so some words are hyphenated
# across lines the way they are in printed rulebooks.
set -eu

out=assets/books
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"

check() {
  echo "$2  $1" | shasum -a 256 -c - >/dev/null || {
    echo "unexpected sha256 for $1" >&2
    exit 1
  }
}

curl -fsSLo "$work/srd.pdf" https://media.wizards.com/2023/downloads/dnd/SRD_CC_v5.1.pdf
check "$work/srd.pdf" 2504d2a0abb0a4d491a939be4f17910a2dde0312570ab8d208080225ccf0a1f0
cp "$work/srd.pdf" "$out/srd-5.1.pdf"

curl -fsSLo "$work/srds.zip" https://fate-srd.com/downloads/CC-BY-SRDs.zip
unzip -q -j "$work/srds.zip" 'CC-BY SRDs/Fate-Core-SRD-CC.html' -d "$work"
check "$work/Fate-Core-SRD-CC.html" e61ae592995361f741f6ec5ec0c1e471fc25dbb99d6eb455e2f96378be8dffa0
pandoc "$work/Fate-Core-SRD-CC.html" -f html -t typst -o "$work/body.typ"
# The HTML links to anchors it does not define; keep the link text only.
{
  printf '#set page(paper: "us-letter", margin: 0.9in)\n'
  printf '#set text(lang: "en", size: 10.5pt)\n'
  printf '#set par(justify: true)\n'
  sed -E 's/#link\(<[^>]*>\)/#box/g' "$work/body.typ"
} > "$work/fate.typ"
uvx --python 3.12 --from typst==0.15.2 python -c \
  "import sys, typst; typst.compile(sys.argv[1], output=sys.argv[2])" \
  "$work/fate.typ" "$out/fate-core-srd.pdf"
echo "built $out/srd-5.1.pdf and $out/fate-core-srd.pdf"
