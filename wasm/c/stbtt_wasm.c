// Freestanding stb_truetype build for wasm64, used by the freetype-2.12.1 shim module.
// Compiled by build_wasm.py with: clang --target=wasm64 -nostdlib -mbulk-memory -c
//
// Memory comes from walloc (malloc/free, linked in as walloc.o). The rarely-used
// transcendental math functions are imported from JavaScript.

#include <stddef.h>

void *malloc(size_t size);
void  free(void *p);

__attribute__((import_module("env"), import_name("wasm_math_pow")))  double wasm_math_pow(double x, double y);
__attribute__((import_module("env"), import_name("wasm_math_fmod"))) double wasm_math_fmod(double x, double y);
__attribute__((import_module("env"), import_name("wasm_math_cos")))  double wasm_math_cos(double x);
__attribute__((import_module("env"), import_name("wasm_math_acos"))) double wasm_math_acos(double x);

static size_t stbw_strlen(const char *s) { size_t n = 0; while (s[n]) n++; return n; }

#define STBTT_ifloor(x)    ((int) __builtin_floor(x))
#define STBTT_iceil(x)     ((int) __builtin_ceil(x))
#define STBTT_sqrt(x)      __builtin_sqrt(x)
#define STBTT_pow(x,y)     wasm_math_pow(x,y)
#define STBTT_fmod(x,y)    wasm_math_fmod(x,y)
#define STBTT_cos(x)       wasm_math_cos(x)
#define STBTT_acos(x)      wasm_math_acos(x)
#define STBTT_fabs(x)      __builtin_fabs(x)
#define STBTT_malloc(x,u)  ((void)(u), malloc(x))
#define STBTT_free(x,u)    ((void)(u), free(x))
#define STBTT_assert(x)    ((void)0)
#define STBTT_strlen(x)    stbw_strlen(x)
#define STBTT_memcpy       __builtin_memcpy
#define STBTT_memset       __builtin_memset

#define memcpy __builtin_memcpy  // stb_truetype calls memcpy directly in one place.

#define STB_TRUETYPE_IMPLEMENTATION
#define STBTT_STATIC
#include "stb_truetype.h"

// ---- Small flat API consumed from Jai -------------------------------------------------------

typedef struct {
    stbtt_fontinfo info;
    unsigned char *bitmap;   // Last rendered glyph (owned here, freed on next render).
} Stbw_Font;

void *stbw_font_create(const unsigned char *data, long long size) {
    (void) size;
    int offset = stbtt_GetFontOffsetForIndex(data, 0);
    if (offset < 0) return 0;
    Stbw_Font *font = (Stbw_Font *) malloc(sizeof(Stbw_Font));
    if (!font) return 0;
    __builtin_memset(font, 0, sizeof(*font));
    if (!stbtt_InitFont(&font->info, data, offset)) { free(font); return 0; }
    return font;
}

int stbw_find_glyph(void *font, int codepoint) {
    return stbtt_FindGlyphIndex(&((Stbw_Font *) font)->info, codepoint);
}

int stbw_units_per_em(void *font) {
    Stbw_Font *f = (Stbw_Font *) font;
    return ttUSHORT(f->info.data + f->info.head + 18);
}

// out: ascent, descent, line_gap, x0, y0, x1, y1  (font units)
void stbw_font_metrics(void *font, int *out) {
    Stbw_Font *f = (Stbw_Font *) font;
    stbtt_GetFontVMetrics(&f->info, &out[0], &out[1], &out[2]);
    stbtt_GetFontBoundingBox(&f->info, &out[3], &out[4], &out[5], &out[6]);
}

// out: advance, left_side_bearing, x0, y0, x1, y1  (font units; box is y-up)
void stbw_glyph_metrics(void *font, int glyph, int *out) {
    Stbw_Font *f = (Stbw_Font *) font;
    stbtt_GetGlyphHMetrics(&f->info, glyph, &out[0], &out[1]);
    if (!stbtt_GetGlyphBox(&f->info, glyph, &out[2], &out[3], &out[4], &out[5])) {
        out[2] = out[3] = out[4] = out[5] = 0;
    }
}

// Renders an 8-bit coverage bitmap. out: width, height, left, top (top is y-up, like FreeType's bitmap_top).
unsigned char *stbw_render_glyph(void *font, int glyph, float scale, int *out) {
    Stbw_Font *f = (Stbw_Font *) font;
    if (f->bitmap) { free(f->bitmap); f->bitmap = 0; }

    int x0, y0, x1, y1;
    stbtt_GetGlyphBitmapBox(&f->info, glyph, scale, scale, &x0, &y0, &x1, &y1);
    int w = x1 - x0, h = y1 - y0;
    if (w <= 0 || h <= 0) { out[0] = out[1] = 0; out[2] = x0; out[3] = -y0; return 0; }

    f->bitmap = (unsigned char *) malloc((size_t) w * (size_t) h);
    if (!f->bitmap) { out[0] = out[1] = 0; return 0; }
    stbtt_MakeGlyphBitmap(&f->info, f->bitmap, w, h, w, scale, scale, glyph);

    out[0] = w; out[1] = h; out[2] = x0; out[3] = -y0;
    return f->bitmap;
}

int stbw_kern_advance(void *font, int glyph1, int glyph2) {
    return stbtt_GetGlyphKernAdvance(&((Stbw_Font *) font)->info, glyph1, glyph2);
}
