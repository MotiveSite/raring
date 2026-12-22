# Face icons

Vector sources for the face's icons. The column layout's icons are in `column/`.
`scripts/watch-icons.py` renders them into `resources/drawables/icons/`,
`resources/drawables/column-icons/`, `source/IconBitmaps.mc` and
`source/ColumnIcons.mc`; `--check` fails when those differ from these files.

Each `viewBox` is the bitmap's size in pixels, so keep straight edges on
whole pixels and only curves and diagonals pick up grey. Ink is any fill
or stroke colour; `white` erases what was painted before it.

All of them were drawn for Raring in this repository, on the grid of the
pixel masks they replace.
No third-party icon shapes are used; they are under the repository's
MIT license.
