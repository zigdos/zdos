#!/usr/bin/env bash
# compare.zig: FREETYPE.ZDL (libs/freetype, built for the host) and
# FreeType built from its sources (FREETYPE_SRC) on the fonts named.
#   compare.sh FONT...   (FONT=REFERENCE: each library opens its own)
# Environment: SHOW, DUMP, COLOR, LINE, SVG (compare.zig).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
ZIGDOS=$(cd "$HERE/../.." && pwd)
SRC_ROOT=${ZDOS_PORTS_SRC:-$(dirname "$ZIGDOS")}
FT=${FREETYPE_SRC:-$SRC_ROOT/freetype}
OUT=$ZIGDOS/build/freetype-tests
REF=$OUT/ftref
mkdir -p "$REF"
# FreeType as the reference, with the modules of the former port:
if [ ! -f "$REF/libftref.a" ]; then
    printf '%s\n' "FT_USE_MODULE( FT_Module_Class, autofit_module_class )" \
        "FT_USE_MODULE( FT_Driver_ClassRec, tt_driver_class )" \
        "FT_USE_MODULE( FT_Module_Class, sfnt_module_class )" \
        "FT_USE_MODULE( FT_Module_Class, psnames_module_class )" \
        "FT_USE_MODULE( FT_Renderer_Class, ft_smooth_renderer_class )" \
        "FT_USE_MODULE( FT_Renderer_Class, ft_raster1_renderer_class )" \
        "FT_USE_MODULE( FT_Driver_ClassRec, cff_driver_class )" \
        "FT_USE_MODULE( FT_Module_Class, psaux_module_class )" \
        "FT_USE_MODULE( FT_Module_Class, pshinter_module_class )" \
        "FT_USE_MODULE( FT_Renderer_Class, ft_sdf_renderer_class )" \
        "FT_USE_MODULE( FT_Renderer_Class, ft_bitmap_sdf_renderer_class )" \
        "FT_USE_MODULE( FT_Renderer_Class, ft_svg_renderer_class )" >"$REF/ftmodule.h"
    for f in autofit/autofit base/ftbase base/ftbbox base/ftbitmap base/ftglyph base/ftinit base/ftmm \
        base/ftsystem base/ftdebug cff/cff psaux/psaux pshinter/pshinter sdf/sdf psnames/psnames raster/raster \
        sfnt/sfnt smooth/smooth truetype/truetype gzip/ftgzip svg/svg; do
        zig cc -O2 -w -DFT2_BUILD_LIBRARY -DFT_CONFIG_OPTION_USE_ZLIB "-DFT_CONFIG_MODULES_H=<ftmodule.h>" -I"$REF" \
            -I"$FT/include" -c "$FT/src/$f.c" -o "$REF/$(basename $f).o"
    done
    zig ar rcs "$REF/libftref.a" "$REF"/*.o
fi
# compare.zig next to the library sources (ft/), as it imports them:
SRC=$OUT/src
mkdir -p "$SRC"
cp "$HERE/compare.zig" "$SRC/"
ln -sfn "$ZIGDOS/libs/freetype" "$SRC/ft"
zig build-exe -O ReleaseSafe -lc -I"$FT/include" "$SRC/compare.zig" "$REF/libftref.a" \
    --cache-dir "$OUT/zig-cache" -femit-bin="$OUT/compare"
mkdir -p "$OUT/build"
cd "$OUT"
"$OUT/compare" "$@"
