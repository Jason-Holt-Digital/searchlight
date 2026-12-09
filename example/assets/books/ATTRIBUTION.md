# Book attribution

The example app searches two openly licensed rules documents.
`tool/build_books.sh` rebuilds both files from their sources.

## srd-5.1.pdf

This work includes material taken from the System Reference Document 5.1
("SRD 5.1") by Wizards of the Coast LLC and available at
https://dnd.wizards.com/resources/systems-reference-document. The SRD 5.1 is
licensed under the Creative Commons Attribution 4.0 International License
available at https://creativecommons.org/licenses/by/4.0/legalcode.

The file is the unchanged source PDF,
https://media.wizards.com/2023/downloads/dnd/SRD_CC_v5.1.pdf (sha256
`2504d2a0abb0a4d491a939be4f17910a2dde0312570ab8d208080225ccf0a1f0`).

## fate-core-srd.pdf

This work is based on Fate Core System and Fate Accelerated Edition (found at
http://www.faterpg.com/), products of Evil Hat Productions, LLC, developed,
authored, and edited by Leonard Balsera, Brian Engard, Jeremy Keller, Ryan
Macklin, Mike Olson, Clark Valentine, Amanda Valentine, Fred Hicks, and Rob
Donoghue, and licensed for our use under the Creative Commons Attribution 3.0
Unported license (http://creativecommons.org/licenses/by/3.0/).

The source is `Fate-Core-SRD-CC.html` from https://fate-srd.com/downloads/CC-BY-SRDs.zip
(sha256 of the HTML file
`e61ae592995361f741f6ec5ec0c1e471fc25dbb99d6eb455e2f96378be8dffa0`). The
Fate Core System PDF is not used: its copyright page says "All rights
reserved". Changes: Searchlight converted the HTML to Typst with pandoc and
typeset it as justified US Letter pages with Typst, reduced links to anchors
the HTML does not define to their text, and added a first page with the
attribution above and this note of changes. The words are unchanged. The
built file's sha256 is
`5972b38c3fd820be7c0d84d630df9e1a75d5e7cd2543683c9bc8b14e15885340`.
