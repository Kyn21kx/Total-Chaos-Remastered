// WASM stand-in for the freetype-2.12.1 module.
//
// Implements the subset of the FreeType API that Simp's font.jai uses, on top of
// stb_truetype (wasm/c/stbtt_wasm.c, linked as an object file). Struct members only
// exist where font.jai reads them; names match FreeType so Simp compiles unchanged.

FT_Error  :: s32;
FT_Int    :: s32;
FT_UInt   :: u32;
FT_Long   :: s64;
FT_ULong  :: u64;
FT_Pos    :: s64;
FT_Fixed  :: s64;
FT_Short  :: s16;
FT_UShort :: u16;
FT_Byte   :: u8;

FT_Library :: *FT_LibraryRec;
FT_LibraryRec :: struct { dummy: s32; }

FT_Face :: *FT_FaceRec;

FT_Vector :: struct {
    x: FT_Pos;
    y: FT_Pos;
}

FT_BBox :: struct {
    xMin, yMin: FT_Pos;
    xMax, yMax: FT_Pos;
}

FT_Bitmap :: struct {
    rows:       u32;
    width:      u32;
    pitch:      s32;
    buffer:     *u8;
    num_grays:  u16 = 256;
    pixel_mode: u8  = 2; // FT_PIXEL_MODE_GRAY
}

FT_Glyph_Metrics :: struct {
    width:        FT_Pos;
    height:       FT_Pos;
    horiBearingX: FT_Pos;
    horiBearingY: FT_Pos;
    horiAdvance:  FT_Pos;
}

FT_GlyphSlotRec :: struct {
    metrics:     FT_Glyph_Metrics;
    advance:     FT_Vector;
    bitmap:      FT_Bitmap;
    bitmap_left: FT_Int;
    bitmap_top:  FT_Int;
}

FT_Size_Metrics :: struct {
    x_ppem:  FT_UShort;
    y_ppem:  FT_UShort;
    x_scale: FT_Fixed;
    y_scale: FT_Fixed;
}

FT_SizeRec :: struct {
    metrics: FT_Size_Metrics;
}

FT_FaceRec :: struct {
    face_flags:   FT_Long;
    units_per_EM: FT_UShort;
    ascender:     FT_Short;
    descender:    FT_Short;
    height:       FT_Short;
    bbox:         FT_BBox;
    glyph:        *FT_GlyphSlotRec;
    size:         *FT_SizeRec;

    // Shim-private:
    stb_font:     *void;
    data:         *u8;
    data_size:    s64;
    pixel_scale:  float;
    glyph_storage: FT_GlyphSlotRec;
    size_storage:  FT_SizeRec;
}

FT_Err :: enum s32 {
    Ok                  :: 0x00;
    Cannot_Open_Resource :: 0x01;
    Unknown_File_Format :: 0x02;
    Invalid_Argument    :: 0x06;
    Invalid_Glyph_Index :: 0x10;
    Table_Missing       :: 0x8E;
}

FT_Encoding :: enum u32 {
    NONE    :: 0;
    UNICODE :: 0x756e6963; // 'unic'
}

FT_Kerning_Mode :: enum u32 {
    DEFAULT  :: 0;
    UNFITTED :: 1;
    UNSCALED :: 2;
}

FT_FACE_FLAG_SCALABLE :: 1 << 0;
FT_FACE_FLAG_KERNING  :: 1 << 6;

FT_LOAD_DEFAULT :: 0x0;
FT_LOAD_RENDER  :: 1 << 2;

FT_MAKE_TAG :: (a: u8, b: u8, c: u8, d: u8) -> u32 {
    return (cast(u32) a << 24) | (cast(u32) b << 16) | (cast(u32) c << 8) | cast(u32) d;
}

TTAG_GSUB :: #run FT_MAKE_TAG(#char "G", #char "S", #char "U", #char "B");
TTAG_GPOS :: #run FT_MAKE_TAG(#char "G", #char "P", #char "O", #char "S");

FT_HAS_KERNING :: inline (face: FT_Face) -> bool {
    return (face.face_flags & FT_FACE_FLAG_KERNING) != 0;
}

FT_Init_FreeType :: (library: *FT_Library) -> FT_Error {
    library.* = New(FT_LibraryRec);
    return 0;
}

FT_New_Memory_Face :: (library: FT_Library, file_base: *u8, file_size: s32, face_index: s32, aface: *FT_Face) -> FT_Error {
    aface.* = null;
    font := stbw_font_create(file_base, file_size);
    if !font return xx FT_Err.Unknown_File_Format;

    face := New(FT_FaceRec);
    face.stb_font  = font;
    face.data      = file_base;
    face.data_size = file_size;
    face.glyph     = *face.glyph_storage;
    face.size      = *face.size_storage;

    m: [7] s32;
    stbw_font_metrics(font, m.data);
    face.units_per_EM = xx stbw_units_per_em(font);
    face.ascender     = xx m[0];
    face.descender    = xx m[1];
    face.height       = xx (m[0] - m[1] + m[2]);
    face.bbox         = .{xMin = m[3], yMin = m[4], xMax = m[5], yMax = m[6]};
    face.face_flags   = FT_FACE_FLAG_SCALABLE | FT_FACE_FLAG_KERNING; // stb_truetype handles 'kern' and GPOS pair kerning.

    aface.* = face;
    return 0;
}

FT_Select_Charmap :: (face: FT_Face, encoding: FT_Encoding) -> FT_Error {
    return 0; // stb_truetype always uses the font's Unicode cmap.
}

FT_Set_Pixel_Sizes :: (face: FT_Face, pixel_width: u32, pixel_height: u32) -> FT_Error {
    if !face return xx FT_Err.Invalid_Argument;
    ppem := ifx pixel_height then pixel_height else pixel_width;
    units := cast(float) ifx face.units_per_EM then face.units_per_EM else 1000;
    face.pixel_scale = ppem / units;

    face.size.metrics.x_ppem  = xx ppem;
    face.size.metrics.y_ppem  = xx ppem;
    fixed := cast(FT_Fixed) (face.pixel_scale * 64.0 * 65536.0 + 0.5);
    face.size.metrics.x_scale = fixed;
    face.size.metrics.y_scale = fixed;
    return 0;
}

FT_Get_Char_Index :: (face: FT_Face, charcode: u64) -> u32 {
    if !face return 0;
    return cast(u32) stbw_find_glyph(face.stb_font, cast(s32) charcode);
}

FT_Load_Glyph :: (face: FT_Face, glyph_index: u32, load_flags: s32) -> FT_Error {
    if !face return xx FT_Err.Invalid_Argument;
    slot  := face.glyph;
    scale := face.pixel_scale;

    m: [6] s32; // advance, lsb, x0, y0, x1, y1
    stbw_glyph_metrics(face.stb_font, xx glyph_index, m.data);

    to_26_6 :: (v: float) -> FT_Pos { return cast(FT_Pos) floor(v * 64.0 + 0.5); }

    // Hinted FreeType rounds the advance to whole pixels; do the same so text spacing matches.
    advance_px := floor(m[0] * scale + 0.5);
    slot.advance = .{x = cast(FT_Pos) advance_px * 64, y = 0};
    slot.metrics.horiAdvance  = slot.advance.x;
    slot.metrics.horiBearingX = to_26_6(m[2] * scale);
    slot.metrics.horiBearingY = to_26_6(m[5] * scale);
    slot.metrics.width        = to_26_6((m[4] - m[2]) * scale);
    slot.metrics.height       = to_26_6((m[5] - m[3]) * scale);

    slot.bitmap.rows   = 0;
    slot.bitmap.width  = 0;
    slot.bitmap.pitch  = 0;
    slot.bitmap.buffer = null;
    slot.bitmap_left   = 0;
    slot.bitmap_top    = 0;

    if load_flags & FT_LOAD_RENDER {
        r: [4] s32; // width, height, left, top
        buffer := stbw_render_glyph(face.stb_font, xx glyph_index, scale, r.data);
        slot.bitmap.width  = xx r[0];
        slot.bitmap.rows   = xx r[1];
        slot.bitmap.pitch  = r[0];
        slot.bitmap.buffer = buffer;
        slot.bitmap_left   = r[2];
        slot.bitmap_top    = r[3];
    }

    return 0;
}

FT_Get_Kerning :: (face: FT_Face, left_glyph: u32, right_glyph: u32, kern_mode: u32, akerning: *FT_Vector) -> FT_Error {
    akerning.* = .{};
    if !face return xx FT_Err.Invalid_Argument;
    units := stbw_kern_advance(face.stb_font, xx left_glyph, xx right_glyph);
    if units == 0 return 0;

    if kern_mode == xx FT_Kerning_Mode.UNSCALED {
        akerning.x = units;
    } else if kern_mode == xx FT_Kerning_Mode.UNFITTED {
        akerning.x = cast(FT_Pos) floor(units * face.pixel_scale * 64.0 + 0.5);
    } else {
        akerning.x = cast(FT_Pos) floor(units * face.pixel_scale + 0.5) * 64; // Grid-fitted.
    }
    return 0;
}

// Looks up a table in the font's sfnt directory, like FreeType does.
FT_Load_Sfnt_Table :: (face: FT_Face, tag: u64, offset: s64, buffer: *u8, length: *u64) -> FT_Error {
    if !face || !length return xx FT_Err.Invalid_Argument;
    data := face.data;
    size := face.data_size;

    be16 :: (p: *u8) -> u32 { return (cast(u32) p[0] << 8) | p[1]; }
    be32 :: (p: *u8) -> u32 { return (cast(u32) p[0] << 24) | (cast(u32) p[1] << 16) | (cast(u32) p[2] << 8) | p[3]; }

    if size < 12 return xx FT_Err.Table_Missing;
    base: s64 = 0;
    if be32(data) == FT_MAKE_TAG(#char "t", #char "t", #char "c", #char "f") {
        base = be32(data + 12); // First font of a collection.
    }

    num_tables := be16(data + base + 4);
    for i: 0..num_tables-1 {
        record := data + base + 12 + i * 16;
        if record + 16 > data + size break;
        if be32(record) != cast(u32) tag continue;

        table_offset := cast(s64) be32(record + 8);
        table_length := cast(s64) be32(record + 12);

        if !buffer {
            length.* = cast(u64) table_length;
            return 0;
        }

        wanted := cast(s64) length.*;
        if wanted == 0 wanted = table_length;
        if offset + wanted > table_length || table_offset + offset + wanted > size return xx FT_Err.Invalid_Argument;
        memcpy(buffer, data + table_offset + offset, wanted);
        return 0;
    }

    return xx FT_Err.Table_Missing;
}

#scope_module

stbw_font_create   :: (data: *u8, size: s64) -> *void #foreign;
stbw_find_glyph    :: (font: *void, codepoint: s32) -> s32 #foreign;
stbw_units_per_em  :: (font: *void) -> s32 #foreign;
stbw_font_metrics  :: (font: *void, out: *s32) #foreign;
stbw_glyph_metrics :: (font: *void, glyph: s32, out: *s32) #foreign;
stbw_render_glyph  :: (font: *void, glyph: s32, scale: float, out: *s32) -> *u8 #foreign;
stbw_kern_advance  :: (font: *void, glyph1: s32, glyph2: s32) -> s32 #foreign;

#import "Basic";
#import "Math";
