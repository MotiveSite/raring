# Derived bitmap fonts

These `.fnt` and `.png` files are bitmap conversions, not the source font files.
Regenerate with `nix develop .#watch -c python3 scripts/watch-fonts.py`.
The source TTFs are in `font-sources/`. The sizes below are for 260 px; the
round AMOLED resource sets scale them to the corresponding display width.
All derived fonts remain under
SIL Open Font License 1.1. Licence text and copyright notices accompany the
bitmaps here, outside `resources/` to keep licence files separate from
compiled assets.

| Bitmap | Source | Family | Copyright | CSS em | Charset |
|---|---|---|---|---:|---|
| col_num | LeagueGothic-Regular.ttf | source: League Gothic; derivative named col_num (RFN not used as its name) | Copyright 2010 Caroline Hadilaksono and Micah Rich; Reserved Font Name "League Gothic" | 108 | 0–9 |
| col_exn | BarlowCondensed-Black.ttf | Barlow Condensed | Copyright 2017 The Barlow Project Authors | 30 | 0–9, - |
| col_rec | BarlowCondensed-Black.ttf | Barlow Condensed | Copyright 2017 The Barlow Project Authors | 40 | 0–9, - |
| col_val | BarlowCondensed-Bold.ttf | Barlow Condensed | Copyright 2017 The Barlow Project Authors | 24 | printable ASCII, ° · – |
| col_tag | BarlowCondensed-Bold.ttf | Barlow Condensed | Copyright 2017 The Barlow Project Authors | 22 | 0–9, - |
| col_word | BarlowCondensed-Bold.ttf | Barlow Condensed | Copyright 2017 The Barlow Project Authors | 16 | A–Z, 0–9, space, - · |

`col_exn`'s double dash joins in the original unspaced font: draw each dash
separately with a 3 px additional pen advance (equivalent to the design's
`letter-spacing="3"`), rather than changing the font's single-dash metrics.

-----------------------------------------------------------
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-----------------------------------------------------------

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded,
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply
to any document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may
include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining a
copy of the Font Software, to use, study, copy, merge, embed, modify,
redistribute, and sell modified and unmodified copies of the Font
Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be
included either as stand-alone text files, human-readable headers or
in the appropriate machine-readable metadata fields within text or
binary files as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any
Modified Version, except to acknowledge the contribution(s) of the
Copyright Holder(s) and the Author(s) or with their explicit written
permission.

5) The Font Software, modified or unmodified, in part or in whole,
must be distributed entirely under this license, and must not be
distributed under any other license. The requirement for fonts to remain
under this license does not apply to any document created using the
Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are
not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT, OR CONSEQUENTIAL DAMAGES,
WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
OTHER DEALINGS IN THE FONT SOFTWARE.
