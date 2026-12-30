# MuPDF

`MuPDF` 1.28.6: `C:\APPS\MUPDF.APP`, its viewer for PDF, XPS, EPUB, CBZ, FB2 and pictures, on SDL 2 ([ports/graphics/SDL](../../graphics/SDL/README.md)), and `C:\APPS\MUTOOL.APP`, its tools (`draw`, `convert`, `info`, `clean`, `merge`, `pages`, `show`, `extract`, `run` ...).

```sh
ports/text/mupdf/build.sh             # all CPUs (builds SDL first if missing)
ports/text/mupdf/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
```

Sources: `$ZDOS_PORTS_SRC/mupdf` (`../mupdf` when that variable is unset; `MUPDF_SRC=...`) with its `thirdparty/`, left unchanged: `build.sh` copies them into `build/mupdf/tree` (`MUPDF_BUILD=...`) and runs MuPDF's own `Makefile` there with `zdos-cc` (objects and libraries in `build/mupdf/<arch>/`, its log `make.log`). The version for ZDOS is taken from `fitz/version.h` (`version.c`). No source is patched:

- `sdl_main.c`: the viewer's front end, as MuPDF's X11 one, around its `platform/x11/pdfapp.c`.
- Left out: OCR (Tesseract, Leptonica), barcodes (ZXing, Zint), curl, GLUT. Fonts built in: the Base 14 (URW) and Droid Sans Fallback for CJK (`-DTOFU -DTOFU_CJK_EXT`); other scripts' Noto fonts are not, so a document without its fonts shows boxes for them.

The build adds `MuPDF.LNT` to Programs\Office of the menu, its picture `C:\DATA\MUPDF\mupdf.png`; EXPLORER opens PDF, XPS, EPUB, CBZ, and FB2 files with it.

## Viewer

```
MUPDF FILE [PAGE]          a document (none: asked for)
MUPDF -p PASSWORD FILE     an encrypted one (else asked for)
MUPDF -r 120 FILE          120 dpi (96 by default)
MUPDF -I FILE              colors inverted
```

With ZWIN a window, else full screen in the program's tab: it runs without the GUI too. A GUI program by its header: EXPLORER opens no console for it; errors show in its bar. The keys are MuPDF's (F1 shows them): arrows, Page Up/Down, Home and End move, `+` `-` zoom, `W` `H` `Z` fit width, height and page, `[` `]` rotate, `/` `?` search forward and back, `n` `N` the next and previous hit, `123g` page 123, `f` full screen, `I` inverted colors, `q` quits. The left button selects text from character to character (a double click words, a triple lines; Shift grows the selection), which goes to the clipboard (Ctrl+C copies it again), ZWIN's: paste it into any program; on a link it follows it (a web link opens in `%BROWSER%`, else NetSurf). The right or middle button drags the page; the wheel scrolls (Shift: sideways, Ctrl: zoom). Without ZWIN there is no clipboard shared with other programs. Questions (a password, a form field, Save as) are typed into the bar at the top.

## Tools

```
MUTOOL draw -F txt -o OUT.TXT FILE.PDF    the text, page by page
MUTOOL draw -o PAGE%d.PNG -r 150 FILE.PDF 2-3
MUTOOL convert -F docx -o OUT.DOCX FILE.PDF
MUTOOL info FILE.PDF
```
