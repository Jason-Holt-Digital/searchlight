# Public corpus attribution

This folder holds page text extracted from two openly licensed rules
documents. It contains no PDFs and no artwork. `searchbench` reads each
`<book>.txt` file as pages separated by form feeds.

## srd-5.1.txt

This work includes material taken from the System Reference Document 5.1
(“SRD 5.1”) by Wizards of the Coast LLC and available at
https://dnd.wizards.com/resources/systems-reference-document. The SRD 5.1 is
licensed under the Creative Commons Attribution 4.0 International License
available at https://creativecommons.org/licenses/by/4.0/legalcode.

License statement on page 1 of the source PDF:

> The System Reference Document 5.1 is provided to you free of charge under
> the terms of the Creative Commons Attribution 4.0 International License
> (“CC-BY-4.0”). You are free to use this content in any manner permitted by
> that license as long as you include the following attribution statement in
> your own work:
>
> This work includes material taken from the System Reference Document 5.1
> (“SRD 5.1”) by Wizards of the Coast LLC and available at
> https://dnd.wizards.com/resources/systems-reference-document. The SRD 5.1
> is licensed under the Creative Commons Attribution 4.0 International
> License available at https://creativecommons.org/licenses/by/4.0/legalcode.
>
> Please do not include any other attribution regarding Wizards other than
> that provided above.

- Source: https://media.wizards.com/2023/downloads/dnd/SRD_CC_v5.1.pdf
  (sha256 `2504d2a0abb0a4d491a939be4f17910a2dde0312570ab8d208080225ccf0a1f0`),
  downloaded 2026-12-08.
- Change: text extracted with `tool/searchbench/corpus.sh` (`pdftotext`
  26.12.0, one form feed per PDF page, 403 pages). No other edits.

## fate-core-srd.txt

This work is based on Fate Core System and Fate Accelerated Edition (found at
http://www.faterpg.com/), products of Evil Hat Productions, LLC, developed,
authored, and edited by Leonard Balsera, Brian Engard, Jeremy Keller, Ryan
Macklin, Mike Olson, Clark Valentine, Amanda Valentine, Fred Hicks, and Rob
Donoghue, and licensed for our use under the Creative Commons Attribution 3.0
Unported license (http://creativecommons.org/licenses/by/3.0/).

License statement at the top of the source file:

> This is the System Reference Document for use with the Creative Commons
> Attribution Unported license. The following attribution must be provided
> in your text, wherever you put your own copyright, in the same size as your
> copyright text:
>
> This work is based on Fate Core System and Fate Accelerated Edition (found
> at http://www.faterpg.com/), products of Evil Hat Productions, LLC,
> developed, authored, and edited by Leonard Balsera, Brian Engard, Jeremy
> Keller, Ryan Macklin, Mike Olson, Clark Valentine, Amanda Valentine, Fred
> Hicks, and Rob Donoghue, and licensed for our use under the Creative
> Commons Attribution 3.0 Unported license
> (http://creativecommons.org/licenses/by/3.0/).

- Source: `Fate-Core-SRD-CC.html` from the official CC-BY SRD download,
  https://fate-srd.com/downloads/CC-BY-SRDs.zip (sha256 of the HTML file
  `e61ae592995361f741f6ec5ec0c1e471fc25dbb99d6eb455e2f96378be8dffa0`),
  downloaded 2026-12-08.
- Not used: the Fate Core System PDF. Its copyright page says "All rights
  reserved" and that the text "will be available" under open licenses, which
  does not license that file's text.
- Change: the HTML has no pages, so it was converted to plain text and split
  into pages of about 2,500 characters at line ends, with a form feed after
  each (188 pages). No other edits. On macOS:

  ```bash
  textutil -inputencoding UTF-8 -convert txt -stdout Fate-Core-SRD-CC.html |
    awk '{if (n>2500) {printf "\f"; n=0} print; n+=length($0)+1}
      END{printf "\f"}' > fate-core-srd.txt
  ```
