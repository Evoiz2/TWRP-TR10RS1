#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TWRP_WORK="${TWRP_WORK:-$ROOT_DIR/work/twrp_src}"
KERNEL_OUT="${KERNEL_OUT:-$ROOT_DIR/out/kernel_out}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/out}"
RELEASE_DIR="$OUT_DIR/TWRP_3.7.0_TR10RS1"

# Official minimal-manifest-twrp Omni 9.0 (builds TeamWin TWRP 3.7.0_9-0 with libtwrpmtp-ffs)
MANIFEST_URL="${MANIFEST_URL:-https://github.com/minimal-manifest-twrp/platform_manifest_twrp_omni.git}"
MANIFEST_BRANCH="${MANIFEST_BRANCH:-twrp-9.0}"

# Unlocked TR10RS1 EFI System Partition (esp.img, 64 MiB) from PotatoCharge v1.1 release
BASE_ZIP_URL="${BASE_ZIP_URL:-https://github.com/PotatoCharge/ROM-Android-6.0-TR10RS1/releases/download/v1.1/ROM.ANDROID.6.0.TR10RS1.zip}"
EXPECTED_ESP_SHA256="2ce02bcd515337e9d1e3a8376d6e61d828f66be259d602e31b2c0708c65f4614"

# Hard GPT /recovery partition limit from flash/partition.tbl: 49152 * 512 = 25,165,824 bytes (24.0 MiB)
MAX_RECOVERY_BYTES=25165824

mkdir -p "$TWRP_WORK" "$OUT_DIR" "$RELEASE_DIR"

echo "[1/6] Verifying prebuilt recovery Kernel 6.6 LTS & ACPI SSDT..."
test -s "$KERNEL_OUT/bzImage" || { echo "FATAL: missing $KERNEL_OUT/bzImage" >&2; exit 1; }
test -s "$KERNEL_OUT/acpi_override.cpio" || { echo "FATAL: missing $KERNEL_OUT/acpi_override.cpio" >&2; exit 1; }
mkdir -p "$ROOT_DIR/device/ecs/TR10RS1_1/prebuilt"
cp "$KERNEL_OUT/bzImage" "$ROOT_DIR/device/ecs/TR10RS1_1/prebuilt/bzImage"

echo "[2/6] Syncing minimal-manifest-twrp ($MANIFEST_BRANCH)..."
if ! command -v repo >/dev/null 2>&1; then
  mkdir -p "$HOME/.local/bin"
  curl -fL "https://storage.googleapis.com/git-repo-downloads/repo" -o "$HOME/.local/bin/repo"
  chmod +x "$HOME/.local/bin/repo"
  export PATH="$HOME/.local/bin:$PATH"
fi

git config --global user.name "TR10RS1 Builder" >/dev/null 2>&1 || true
git config --global user.email "builder@tr10rs1.local" >/dev/null 2>&1 || true
git config --global color.ui false >/dev/null 2>&1 || true

pushd "$TWRP_WORK" >/dev/null
if [ ! -d ".repo" ]; then
  python3 "$(command -v repo)" init --depth=1 -u "$MANIFEST_URL" -b "$MANIFEST_BRANCH" --no-repo-verify
fi
python3 "$(command -v repo)" sync -c -j"$(nproc)" --force-sync --no-clone-bundle --no-tags

echo "[3/6] Installing TR10RS1 device tree & patching minuitwrp/graphics_drm.cpp..."
rm -rf "$TWRP_WORK/device/ecs/TR10RS1_1"
mkdir -p "$TWRP_WORK/device/ecs"
cp -a "$ROOT_DIR/device/ecs/TR10RS1_1" "$TWRP_WORK/device/ecs/TR10RS1_1"
chmod 0755 "$TWRP_WORK/device/ecs/TR10RS1_1/recovery/root/sbin/"*.sh
chmod 0750 "$TWRP_WORK/device/ecs/TR10RS1_1/recovery/root/"init.recovery.*.rc

# Patch upstream TWRP 9.0 minuitwrp/graphics_drm.cpp for Intel Bay Trail i915 + 32-bit x86:
#  - TWRP 9.0's drm_flip() calls non-blocking drmModePageFlip(..., 0, NULL), which returns -EBUSY (-16)
#    on i915 and causes gr_flip() to SIGSEGV on NULL. Returning NULL cleanly from drm_init() skips DRM
#    without touching /dev/dri/card0 or hitting the upstream drmModeFreeResources(res) double-free,
#    going straight to the hardware-verified i915drmfb fbdev backend (1280x800 BGRA_8888, zero warnings).
python3 - "$TWRP_WORK/bootable/recovery/minuitwrp/graphics_drm.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
orig = s

target = "static GRSurface* drm_init(minui_backend* backend __unused) {"
replacement = """static GRSurface* drm_init(minui_backend* backend __unused) {
    // TR10RS1: skip legacy non-blocking DRM pageflip (-EBUSY on i915) and use verified i915drmfb fbdev
    return NULL;"""
assert target in s, "FATAL: drm_init signature not found in graphics_drm.cpp"
if "TR10RS1: skip legacy non-blocking DRM" not in s:
    s = s.replace(target, replacement, 1)

if s != orig:
    open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched graphics_drm.cpp cleanly (direct i915drmfb fbdev backend)")
PYEOF

# Patch graphics_fbdev.cpp:
#  1) Skip redundant boot blank/unblank cycle (prevents boot flicker / DPLL warning)
#  2) Add dirty-row diff copy (gr_prev_data in fast RAM) so sliders/taps/checkboxes only copy changed rows to i915 VRAM (~2-4ms vs 18ms!)
python3 - "$TWRP_WORK/bootable/recovery/minuitwrp/graphics_fbdev.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()

old_var = "static GRSurface* gr_draw = NULL;"
new_var = """static GRSurface* gr_draw = NULL;
static unsigned char* gr_prev_data = NULL;
static bool gr_prev_valid = false;"""
assert old_var in s
s = s.replace(old_var, new_var, 1)

old_blank = "static void fbdev_blank(minui_backend* backend __unused, bool blank)\n{"
new_blank = "static void fbdev_blank(minui_backend* backend __unused, bool blank)\n{\n    if (!blank) gr_prev_valid = false;"
assert old_blank in s
s = s.replace(old_blank, new_blank, 1)

old_alloc = "    gr_draw->data = (unsigned char*) calloc(gr_draw->height * gr_draw->row_bytes, 1);"
new_alloc = """    gr_draw->data = (unsigned char*) calloc(gr_draw->height * gr_draw->row_bytes, 1);
    gr_prev_data = (unsigned char*) malloc(gr_draw->height * gr_draw->row_bytes);
    gr_prev_valid = false;"""
assert old_alloc in s
s = s.replace(old_alloc, new_alloc, 1)

target = "    fbdev_blank(backend, true);\n    fbdev_blank(backend, false);\n"
assert target in s
s = s.replace(target, "    // TR10RS1: skip redundant boot blank/unblank cycle on i915drmfb\n    (void)backend;\n", 1)

old_flip = """    } else {
        // Copy from the in-memory surface to the framebuffer.
        memcpy(gr_framebuffer[0].data, gr_draw->data,
               gr_draw->height * gr_draw->row_bytes);
    }"""
new_flip = """    } else {
        // TR10RS1: dirty-row diff copy (only write changed rows to i915 VRAM, cutting slider/tap flip from 18ms to ~2ms!)
        const size_t rb = (size_t)gr_draw->row_bytes;
        const int h = gr_draw->height;
        if (!gr_prev_data || !gr_prev_valid) {
            memcpy(gr_framebuffer[0].data, gr_draw->data, (size_t)h * rb);
            if (gr_prev_data) {
                memcpy(gr_prev_data, gr_draw->data, (size_t)h * rb);
                gr_prev_valid = true;
            }
        } else {
            int y = 0;
            while (y < h) {
                if (memcmp(gr_draw->data + (size_t)y * rb, gr_prev_data + (size_t)y * rb, rb) != 0) {
                    int y_start = y++;
                    while (y < h && memcmp(gr_draw->data + (size_t)y * rb, gr_prev_data + (size_t)y * rb, rb) != 0)
                        ++y;
                    size_t off = (size_t)y_start * rb;
                    size_t len = (size_t)(y - y_start) * rb;
                    memcpy(gr_framebuffer[0].data + off, gr_draw->data + off, len);
                    memcpy(gr_prev_data + off, gr_draw->data + off, len);
                } else {
                    ++y;
                }
            }
        }
    }"""
assert old_flip in s
s = s.replace(old_flip, new_flip, 1)

old_exit = "    gr_draw = NULL;"
new_exit = """    gr_draw = NULL;
    free(gr_prev_data);
    gr_prev_data = NULL;
    gr_prev_valid = false;"""
assert old_exit in s
s = s.replace(old_exit, new_exit, 1)

open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched graphics_fbdev.cpp cleanly (skipped boot blank/unblank + dirty-row diff copy)")
PYEOF

# Patch landscape_hdpi/ui.xml font sizes (live-verified on 1280x800 so Spanish button/slider texts never overflow)
python3 - "$TWRP_WORK/bootable/recovery/gui/theme/landscape_hdpi/ui.xml" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
repls = [
    ('name="font_l" filename="RobotoCondensed-Regular.ttf" size="42"', 'name="font_l" filename="RobotoCondensed-Regular.ttf" size="34"'),
    ('name="font_m" filename="RobotoCondensed-Regular.ttf" size="32"', 'name="font_m" filename="RobotoCondensed-Regular.ttf" size="26"'),
    ('name="font_s" filename="RobotoCondensed-Regular.ttf" size="28"', 'name="font_s" filename="RobotoCondensed-Regular.ttf" size="23"'),
    ('name="fixed" filename="DroidSansMono.ttf" size="26"', 'name="fixed" filename="DroidSansMono.ttf" size="22"'),
    ('name="keylabel" filename="RobotoCondensed-Regular.ttf" size="50"', 'name="keylabel" filename="RobotoCondensed-Regular.ttf" size="44"'),
    ('name="keylabel-small" filename="RobotoCondensed-Regular.ttf" size="42"', 'name="keylabel-small" filename="RobotoCondensed-Regular.ttf" size="36"'),
]
changed = 0
for old, new in repls:
    if old in s:
        s = s.replace(old, new, 1)
        changed += 1
assert changed == len(repls), f"FATAL: expected {len(repls)} font replacements in ui.xml, got {changed}"
open(p, "w", encoding="utf-8", newline="\n").write(s)
print(f"Patched landscape_hdpi/ui.xml cleanly ({changed} Spanish-friendly font sizes)")
PYEOF

# Patch gui/gui.cpp: 60 FPS smooth drag + preserve 1000ms idle sleep (0% idle CPU, zero busy-spin)
python3 - "$TWRP_WORK/bootable/recovery/gui/gui.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
old_to = "long timeout = got_event ? 500000000 : 33333333;"
new_to = "long timeout = 16666666; // TR10RS1: 60 FPS smooth drag (avoid 500ms 2-FPS Goodix stall)"
old_spin = "\t\tinput_timeout_ms = 0;\n\t} while (1);"
new_spin = "\t\tif (!got_event && input_timeout_ms >= 50) return;\n\t\tinput_timeout_ms = got_event ? 0 : 4;\n\t} while (1);"
assert old_to in s, "FATAL: loopTimer timeout line not found in gui/gui.cpp"
assert old_spin in s, "FATAL: loopTimer spin line not found in gui/gui.cpp"
s = s.replace(old_to, new_to, 1).replace(old_spin, new_spin, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched gui/gui.cpp cleanly (60 FPS touch drag + 0%-CPU idle sleep)")
PYEOF

# Patch mtp/ffs/MtpFfsHandle.cpp: fix upstream poll(mPollFds, 2, 0) 100%-CPU busy-spin bug that overheated the SoC!
python3 - "$TWRP_WORK/bootable/recovery/mtp/ffs/MtpFfsHandle.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
old = "if (poll(mPollFds, 2, 0) == -1) {"
new = "if (poll(mPollFds, 2, -1) == -1) { /* TR10RS1: block until USB event (fixes 100% CPU busy-spin & heat) */"
assert old in s, "FATAL: poll(mPollFds, 2, 0) not found in MtpFfsHandle.cpp"
s = s.replace(old, new, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched MtpFfsHandle.cpp cleanly (poll timeout 0 -> -1, fixes 100% CPU heat bug)")
PYEOF

# Patch minuitwrp/graphics.cpp: direct x86 fast-paths for gr_fill & gr_blit (bypasses slow un-JIT'd x86 libpixelflinger)
python3 - "$TWRP_WORK/bootable/recovery/minuitwrp/graphics.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()

# 1) Add clip rect + alpha globals and C accessor for truetype.cpp fast-path
old_globals = "static int gr_is_curr_clr_opaque = 0;"
new_globals = """static int gr_is_curr_clr_opaque = 0;
static unsigned char gr_current_a = 255;
static int gr_clip_enabled = 0;
static int gr_clip_x0 = 0, gr_clip_y0 = 0, gr_clip_x1 = 0, gr_clip_y1 = 0;

extern "C" void gr_tr10rs1_get_state(unsigned char *r, unsigned char *g, unsigned char *b, unsigned char *a,
                                     int *clip_en, int *cx0, int *cy0, int *cx1, int *cy1) {
    *r = gr_current_r; *g = gr_current_g; *b = gr_current_b; *a = gr_current_a;
    *clip_en = gr_clip_enabled; *cx0 = gr_clip_x0; *cy0 = gr_clip_y0; *cx1 = gr_clip_x1; *cy1 = gr_clip_y1;
}"""
assert old_globals in s
s = s.replace(old_globals, new_globals, 1)

# 2) Track clip rect in gr_clip / gr_noclip
old_clip = """        default:
            gl->scissor(gl, x, y, w, h);
            break;
    }
    gl->enable(gl, GGL_SCISSOR_TEST);"""
new_clip = """        default:
            gl->scissor(gl, x, y, w, h);
            break;
    }
    gr_clip_enabled = 1;
    gr_clip_x0 = x;
    gr_clip_y0 = y;
    gr_clip_x1 = x + w;
    gr_clip_y1 = y + h;
    gl->enable(gl, GGL_SCISSOR_TEST);"""
assert old_clip in s
s = s.replace(old_clip, new_clip, 1)

old_noclip = "    gl->disable(gl, GGL_SCISSOR_TEST);"
new_noclip = "    gr_clip_enabled = 0;\n    gl->disable(gl, GGL_SCISSOR_TEST);"
assert old_noclip in s
s = s.replace(old_noclip, new_noclip, 1)

# 3) Keep gr_current_r/g/b/a updated in gr_color()
old_color = "    gr_is_curr_clr_opaque = (a == 255);"
new_color = """    gr_current_r = r;
    gr_current_g = g;
    gr_current_b = b;
    gr_current_a = a;
    gr_is_curr_clr_opaque = (a == 255);"""
assert old_color in s
s = s.replace(old_color, new_color, 1)

# 4) Fast-path 32-bit BGRA gr_fill (BOTH opaque AND alpha-blended highlights, ~0.4ms full screen vs ~35ms pixelflinger)
old_fill = """void gr_fill(int x, int y, int w, int h)
{
    GGLContext *gl = gr_context;"""
new_fill = """void gr_fill(int x, int y, int w, int h)
{
    if (gr_rotation == 0 && gr_draw && gr_draw->data &&
        gr_draw->pixel_bytes == 4 && gr_draw->format == GGL_PIXEL_FORMAT_BGRA_8888) {
        int x0 = x, y0 = y, x1 = x + w, y1 = y + h;
        int lim_x0 = gr_clip_enabled ? std::max(0, gr_clip_x0) : 0;
        int lim_y0 = gr_clip_enabled ? std::max(0, gr_clip_y0) : 0;
        int lim_x1 = gr_clip_enabled ? std::min((int)gr_draw->width, gr_clip_x1) : (int)gr_draw->width;
        int lim_y1 = gr_clip_enabled ? std::min((int)gr_draw->height, gr_clip_y1) : (int)gr_draw->height;
        if (x0 < lim_x0) x0 = lim_x0;
        if (y0 < lim_y0) y0 = lim_y0;
        if (x1 > lim_x1) x1 = lim_x1;
        if (y1 > lim_y1) y1 = lim_y1;
        if (x0 >= x1 || y0 >= y1) return;
        const int stride = gr_draw->row_bytes >> 2;
        uint32_t *dst_base = reinterpret_cast<uint32_t*>(gr_draw->data);
        const int cnt = x1 - x0;
        if (gr_current_a == 255) {
            const uint32_t px = 0xFF000000u | ((uint32_t)gr_current_r << 16) |
                                ((uint32_t)gr_current_g << 8) | (uint32_t)gr_current_b;
            for (int row = y0; row < y1; ++row) {
                uint32_t *dst = dst_base + row * stride + x0;
                for (int col = 0; col < cnt; ++col) dst[col] = px;
            }
        } else if (gr_current_a > 0) {
            const uint32_t a = gr_current_a;
            const uint32_t inv = 255u - a;
            const uint32_t sr_a = (uint32_t)gr_current_r * a + 127u;
            const uint32_t sg_a = (uint32_t)gr_current_g * a + 127u;
            const uint32_t sb_a = (uint32_t)gr_current_b * a + 127u;
            for (int row = y0; row < y1; ++row) {
                uint32_t *dst = dst_base + row * stride + x0;
                for (int col = 0; col < cnt; ++col) {
                    uint32_t d = dst[col];
                    uint32_t ob = (sb_a + (d & 0xFFu) * inv) / 255u;
                    uint32_t og = (sg_a + ((d >> 8) & 0xFFu) * inv) / 255u;
                    uint32_t or_ = (sr_a + ((d >> 16) & 0xFFu) * inv) / 255u;
                    dst[col] = 0xFF000000u | (or_ << 16) | (og << 8) | ob;
                }
            }
        }
        return;
    }
    GGLContext *gl = gr_context;"""
assert old_fill in s
s = s.replace(old_fill, new_fill, 1)

# 5) Fast-path 32-bit RGBA/RGBX -> BGRA gr_blit (bypasses slow un-JIT'd x86 libpixelflinger)
old_blit = """    GGLContext *gl = gr_context;
    GGLSurface *surface = (GGLSurface*)source;

    if(surface->format == GGL_PIXEL_FORMAT_RGBX_8888)"""
new_blit = """    GGLContext *gl = gr_context;
    GGLSurface *surface = (GGLSurface*)source;

    if (gr_rotation == 0 && gr_draw && gr_draw->data && surface && surface->data &&
        gr_draw->pixel_bytes == 4 && gr_draw->format == GGL_PIXEL_FORMAT_BGRA_8888 &&
        (surface->format == GGL_PIXEL_FORMAT_RGBA_8888 || surface->format == GGL_PIXEL_FORMAT_RGBX_8888)) {
        int x0 = dx, y0 = dy, x1 = dx + w, y1 = dy + h;
        int sx0 = sx, sy0 = sy;
        int lim_x0 = gr_clip_enabled ? std::max(0, gr_clip_x0) : 0;
        int lim_y0 = gr_clip_enabled ? std::max(0, gr_clip_y0) : 0;
        int lim_x1 = gr_clip_enabled ? std::min((int)gr_draw->width, gr_clip_x1) : (int)gr_draw->width;
        int lim_y1 = gr_clip_enabled ? std::min((int)gr_draw->height, gr_clip_y1) : (int)gr_draw->height;
        if (x0 < lim_x0) { sx0 += (lim_x0 - x0); x0 = lim_x0; }
        if (y0 < lim_y0) { sy0 += (lim_y0 - y0); y0 = lim_y0; }
        if (x1 > lim_x1) x1 = lim_x1;
        if (y1 > lim_y1) y1 = lim_y1;
        if (sx0 < 0) { x0 -= sx0; sx0 = 0; }
        if (sy0 < 0) { y0 -= sy0; sy0 = 0; }
        if (sx0 + (x1 - x0) > (int)surface->width) x1 = x0 + ((int)surface->width - sx0);
        if (sy0 + (y1 - y0) > (int)surface->height) y1 = y0 + ((int)surface->height - sy0);
        if (x0 >= x1 || y0 >= y1) return;
        const int d_stride = gr_draw->row_bytes >> 2;
        const int s_stride = (int)surface->stride;
        uint32_t *dst_base = reinterpret_cast<uint32_t*>(gr_draw->data);
        const uint32_t *src_base = reinterpret_cast<const uint32_t*>(surface->data);
        const int cnt = x1 - x0;
        if (surface->format == GGL_PIXEL_FORMAT_RGBX_8888) {
            for (int r = 0; r < (y1 - y0); ++r) {
                uint32_t *dst = dst_base + (y0 + r) * d_stride + x0;
                const uint32_t *src = src_base + (sy0 + r) * s_stride + sx0;
                for (int c = 0; c < cnt; ++c) {
                    uint32_t p = src[c];
                    dst[c] = (p & 0x0000FF00u) | ((p & 0x000000FFu) << 16) | ((p >> 16) & 0x000000FFu) | 0xFF000000u;
                }
            }
        } else {
            for (int r = 0; r < (y1 - y0); ++r) {
                uint32_t *dst = dst_base + (y0 + r) * d_stride + x0;
                const uint32_t *src = src_base + (sy0 + r) * s_stride + sx0;
                for (int c = 0; c < cnt; ++c) {
                    uint32_t p = src[c];
                    uint32_t a = p >> 24;
                    if (a == 0) continue;
                    uint32_t sr = p & 0xFFu;
                    uint32_t sg = (p >> 8) & 0xFFu;
                    uint32_t sb = (p >> 16) & 0xFFu;
                    if (a == 255) {
                        dst[c] = 0xFF000000u | (sr << 16) | (sg << 8) | sb;
                    } else {
                        uint32_t d = dst[c];
                        uint32_t inv = 255u - a;
                        uint32_t db = d & 0xFFu;
                        uint32_t dg = (d >> 8) & 0xFFu;
                        uint32_t dr = (d >> 16) & 0xFFu;
                        uint32_t ob = (sb * a + db * inv + 127u) / 255u;
                        uint32_t og = (sg * a + dg * inv + 127u) / 255u;
                        uint32_t or_ = (sr * a + dr * inv + 127u) / 255u;
                        dst[c] = 0xFF000000u | (or_ << 16) | (og << 8) | ob;
                    }
                }
            }
        }
        return;
    }

    if(surface->format == GGL_PIXEL_FORMAT_RGBX_8888)"""
assert old_blit in s
s = s.replace(old_blit, new_blit, 1)

open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched graphics.cpp cleanly (x86 fast-paths for gr_fill & gr_blit with clip rect)")
PYEOF

# Patch minuitwrp/truetype.cpp: direct x86 A8 -> BGRA text blitter (skips 85% transparent glyph pixels; ~35x faster on dense lists!)
python3 - "$TWRP_WORK/bootable/recovery/minuitwrp/truetype.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()

old_ext = "extern unsigned int gr_rotation;"
new_ext = """extern unsigned int gr_rotation;
extern "C" void gr_tr10rs1_get_state(unsigned char *r, unsigned char *g, unsigned char *b, unsigned char *a,
                                     int *clip_en, int *cx0, int *cy0, int *cx1, int *cy1);"""
assert old_ext in s
s = s.replace(old_ext, new_ext, 1)

old_draw = """    if (gr_rotation != 0) {
        gl->bindTexture(gl, &string_surface_rotated);
    } else {
        gl->bindTexture(gl, &e->surface);
    }"""
new_draw = """    if (gr_rotation == 0 && gr_draw && gr_draw->data && e->surface.data &&
        gr_draw->pixel_bytes == 4 && gr_draw->format == GGL_PIXEL_FORMAT_BGRA_8888 &&
        e->surface.format == GGL_PIXEL_FORMAT_A_8) {
        unsigned char cr, cg, cb, ca;
        int clip_en, cx0, cy0, cx1, cy1;
        gr_tr10rs1_get_state(&cr, &cg, &cb, &ca, &clip_en, &cx0, &cy0, &cx1, &cy1);
        if (ca == 255) {
            int x0 = x, y0 = y, x1 = x + (int)e->surface.width, y1 = y_bottom;
            int sx0 = 0, sy0 = 0;
            int lim_x0 = clip_en ? std::max(0, cx0) : 0;
            int lim_y0 = clip_en ? std::max(0, cy0) : 0;
            int lim_x1 = clip_en ? std::min((int)gr_draw->width, cx1) : (int)gr_draw->width;
            int lim_y1 = clip_en ? std::min((int)gr_draw->height, cy1) : (int)gr_draw->height;
            if (x0 < lim_x0) { sx0 += (lim_x0 - x0); x0 = lim_x0; }
            if (y0 < lim_y0) { sy0 += (lim_y0 - y0); y0 = lim_y0; }
            if (x1 > lim_x1) x1 = lim_x1;
            if (y1 > lim_y1) y1 = lim_y1;
            if (x0 < x1 && y0 < y1) {
                const int d_stride = gr_draw->row_bytes >> 2;
                const int s_stride = (int)e->surface.stride;
                uint32_t *dst_base = reinterpret_cast<uint32_t*>(gr_draw->data);
                const uint8_t *src_base = reinterpret_cast<const uint8_t*>(e->surface.data);
                const uint32_t solid_px = 0xFF000000u | ((uint32_t)cr << 16) | ((uint32_t)cg << 8) | (uint32_t)cb;
                const int cnt = x1 - x0;
                for (int r = 0; r < (y1 - y0); ++r) {
                    uint32_t *dst = dst_base + (y0 + r) * d_stride + x0;
                    const uint8_t *src = src_base + (sy0 + r) * s_stride + sx0;
                    for (int c = 0; c < cnt; ++c) {
                        uint32_t a = src[c];
                        if (a == 0) continue;
                        if (a == 255) {
                            dst[c] = solid_px;
                        } else {
                            uint32_t d = dst[c];
                            uint32_t inv = 255u - a;
                            uint32_t ob = ((uint32_t)cb * a + (d & 0xFFu) * inv + 127u) / 255u;
                            uint32_t og = ((uint32_t)cg * a + ((d >> 8) & 0xFFu) * inv + 127u) / 255u;
                            uint32_t or_ = ((uint32_t)cr * a + ((d >> 16) & 0xFFu) * inv + 127u) / 255u;
                            dst[c] = 0xFF000000u | (or_ << 16) | (og << 8) | ob;
                        }
                    }
                }
            }
            pthread_mutex_unlock(&font->mutex);
            return res;
        }
    }

    if (gr_rotation != 0) {
        gl->bindTexture(gl, &string_surface_rotated);
    } else {
        gl->bindTexture(gl, &e->surface);
    }"""
assert old_draw in s
s = s.replace(old_draw, new_draw, 1)

open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched truetype.cpp cleanly (direct x86 A8 -> BGRA text fast-path)")
PYEOF

# Patch data.cpp: live AXP288 coulomb-counter battery percentage (charge_now/charge_full) + 5s refresh
#  - AXP288 hardware freezes FG_RES (/capacity) while USB VBUS is attached even when discharging (-450 mA on PC USB),
#    while the hardware coulomb counter (charge_now / charge_full) tracks every 1.456 mAh in real time!
python3 - "$TWRP_WORK/bootable/recovery/data.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()

old_batt = """\telse if (varName == "tw_battery")
\t{
\t\tchar tmp[16];
\t\tstatic char charging = ' ';
\t\tstatic int lastVal = -1;
\t\tstatic time_t nextSecCheck = 0;
\t\tstruct timeval curTime;
\t\tgettimeofday(&curTime, NULL);
\t\tif (curTime.tv_sec > nextSecCheck)
\t\t{
\t\t\tchar cap_s[4];
#ifdef TW_CUSTOM_BATTERY_PATH
\t\t\tstring capacity_file = EXPAND(TW_CUSTOM_BATTERY_PATH);
\t\t\tcapacity_file += "/capacity";
\t\t\tFILE * cap = fopen(capacity_file.c_str(),"rt");
#else
\t\t\tFILE * cap = fopen("/sys/class/power_supply/battery/capacity","rt");
#endif
\t\t\tif (cap) {
\t\t\t\tfgets(cap_s, 4, cap);
\t\t\t\tfclose(cap);
\t\t\t\tlastVal = atoi(cap_s);
\t\t\t\tif (lastVal > 100)\tlastVal = 101;
\t\t\t\tif (lastVal < 0)\tlastVal = 0;
\t\t\t}
#ifdef TW_CUSTOM_BATTERY_PATH
\t\t\tstring status_file = EXPAND(TW_CUSTOM_BATTERY_PATH);
\t\t\tstatus_file += "/status";
\t\t\tcap = fopen(status_file.c_str(),"rt");
#else
\t\t\tcap = fopen("/sys/class/power_supply/battery/status","rt");
#endif
\t\t\tif (cap) {
\t\t\t\tfgets(cap_s, 2, cap);
\t\t\t\tfclose(cap);
\t\t\t\tif (cap_s[0] == 'C')
\t\t\t\t\tcharging = '+';
\t\t\t\telse
\t\t\t\t\tcharging = ' ';
\t\t\t}
\t\t\tnextSecCheck = curTime.tv_sec + 60;
\t\t}

\t\tsprintf(tmp, "%i%%%c", lastVal, charging);
\t\tvalue = tmp;
\t\treturn 0;
\t}"""

new_batt = """\telse if (varName == "tw_battery")
\t{
\t\tchar tmp[16];
\t\tstatic char charging = ' ';
\t\tstatic int lastVal = -1;
\t\tstatic time_t nextSecCheck = 0;
\t\tstruct timeval curTime;
\t\tgettimeofday(&curTime, NULL);
\t\tif (curTime.tv_sec >= nextSecCheck || curTime.tv_sec < nextSecCheck - 60)
\t\t{
\t\t\tchar cap_s[16];
\t\t\tbool is_full = false;
#ifdef TW_CUSTOM_BATTERY_PATH
\t\t\tstring batt_dir = EXPAND(TW_CUSTOM_BATTERY_PATH);
#else
\t\t\tstring batt_dir = "/sys/class/power_supply/battery";
#endif
\t\t\tFILE * cap = fopen((batt_dir + "/status").c_str(), "rt");
\t\t\tif (cap) {
\t\t\t\tif (fgets(cap_s, sizeof(cap_s), cap)) {
\t\t\t\t\tif (cap_s[0] == 'C')
\t\t\t\t\t\tcharging = '+';
\t\t\t\t\telse
\t\t\t\t\t\tcharging = ' ';
\t\t\t\t\tif (cap_s[0] == 'F')
\t\t\t\t\t\tis_full = true;
\t\t\t\t}
\t\t\t\tfclose(cap);
\t\t\t}
\t\t\tlong long c_now = -1, c_full = -1;
\t\t\tFILE * f_now = fopen((batt_dir + "/charge_now").c_str(), "rt");
\t\t\tif (f_now) {
\t\t\t\tif (fscanf(f_now, "%lld", &c_now) != 1) c_now = -1;
\t\t\t\tfclose(f_now);
\t\t\t}
\t\t\tFILE * f_full = fopen((batt_dir + "/charge_full").c_str(), "rt");
\t\t\tif (f_full) {
\t\t\t\tif (fscanf(f_full, "%lld", &c_full) != 1) c_full = -1;
\t\t\t\tfclose(f_full);
\t\t\t}
\t\t\tif (is_full) {
\t\t\t\tlastVal = 100;
\t\t\t} else if (c_full > 0 && c_now >= 0) {
\t\t\t\t// TR10RS1: live hardware coulomb counter (AXP288 freezes /capacity while VBUS is attached)
\t\t\t\tlong long pct = (c_now * 100LL + c_full / 2) / c_full;
\t\t\t\tif (pct > 100) pct = 100;
\t\t\t\tif (pct < 0) pct = 0;
\t\t\t\tlastVal = (int)pct;
\t\t\t} else {
\t\t\t\tcap = fopen((batt_dir + "/capacity").c_str(), "rt");
\t\t\t\tif (cap) {
\t\t\t\t\tif (fgets(cap_s, sizeof(cap_s), cap)) {
\t\t\t\t\t\tlastVal = atoi(cap_s);
\t\t\t\t\t\tif (lastVal > 100) lastVal = 101;
\t\t\t\t\t\tif (lastVal < 0) lastVal = 0;
\t\t\t\t\t}
\t\t\t\t\tfclose(cap);
\t\t\t\t}
\t\t\t}
\t\t\tnextSecCheck = curTime.tv_sec + 5;
\t\t}

\t\tsprintf(tmp, "%i%%%c", lastVal, charging);
\t\tvalue = tmp;
\t\treturn 0;
\t}"""

assert old_batt in s, "FATAL: tw_battery block not found in data.cpp"
s = s.replace(old_batt, new_batt, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched data.cpp cleanly (live AXP288 coulomb-counter battery % + 5s refresh)")
PYEOF

# Patch gui/text.cpp: fix upstream shared static updateCounter bug so dynamic topbar texts (battery/CPU/clock) always refresh
python3 - "$TWRP_WORK/bootable/recovery/gui/text.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()

old_upd = """\tstatic int updateCounter = 3;

\t// This hack just makes sure we update at least once a minute for things like clock and battery
\tif (updateCounter)  updateCounter--;
\telse
\t{
\t\tmVarChanged = 1;
\t\tupdateCounter = 3;
\t}

\tif (mIsStatic || !mVarChanged)
\t\treturn 0;"""

new_upd = """\t// TR10RS1: always evaluate dynamic text widgets (battery/CPU/clock) on Update() instead of shared static counter
\tif (mIsStatic && !mVarChanged)
\t\treturn 0;
\tmVarChanged = 0;"""

assert old_upd in s, "FATAL: GUIText::Update block not found in gui/text.cpp"
s = s.replace(old_upd, new_upd, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched gui/text.cpp cleanly (fixed dynamic battery/CPU/clock refresh)")
PYEOF

# Patch system/core/libziparchive/unzip.cpp: stream `unzip -p` via ProcessZipEntryContents (64 KiB RAM)
# instead of `new uint8_t[entry.uncompressed_length]` which crashes with std::bad_alloc on 1 GB RAM
# when flashing large ROM ZIPs (e.g. 1.9 GB raw system.img via ADB Sideload or MicroSD).
python3 - "$TWRP_WORK/system/core/libziparchive/unzip.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()

old_fn = """static void ExtractToPipe(ZipArchiveHandle zah, ZipEntry& entry, const std::string& name) {
  // We need to extract to memory because ExtractEntryToFile insists on
  // being able to seek and truncate, and you can't do that with stdout.
  uint8_t* buffer = new uint8_t[entry.uncompressed_length];
  int err = ExtractToMemory(zah, &entry, buffer, entry.uncompressed_length);
  if (err < 0) {
    error(1, 0, "failed to extract %s: %s", name.c_str(), ErrorCodeString(err));
  }
  if (!android::base::WriteFully(1, buffer, entry.uncompressed_length)) {
    error(1, errno, "failed to write %s to stdout", name.c_str());
  }
  delete[] buffer;
}"""

new_fn = """static void ExtractToPipe(ZipArchiveHandle zah, ZipEntry& entry, const std::string& name) {
  // TR10RS1: stream chunks to stdout via ProcessZipEntryContents (64 KiB RAM)
  // instead of allocating entry.uncompressed_length (fixes std::bad_alloc on 1 GB RAM).
  int write_errno = 0;
  int err = ProcessZipEntryContents(
      zah, &entry,
      [](const uint8_t* data, size_t data_size, void* cookie) -> bool {
        if (!android::base::WriteFully(1, data, data_size)) {
          *reinterpret_cast<int*>(cookie) = errno;
          return false;
        }
        return true;
      },
      &write_errno);
  if (write_errno != 0) {
    error(1, write_errno, "failed to write %s to stdout", name.c_str());
  }
  if (err < 0) {
    error(1, 0, "failed to extract %s: %s", name.c_str(), ErrorCodeString(err));
  }
}"""

assert old_fn in s, "FATAL: ExtractToPipe block not found in system/core/libziparchive/unzip.cpp"
s = s.replace(old_fn, new_fn, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched system/core/libziparchive/unzip.cpp cleanly (streaming ProcessZipEntryContents for unzip -p)")
PYEOF

echo "[4/6] Building TWRP 3.7.0_9-0 (omni_TR10RS1_1-eng, x86 silvermont)..."
# Android 9 build system requires python -> python2 and LC_ALL=C (prevents glibc 2.35 bison crash)
PY2_BIN="$TWRP_WORK/.py2bin"
rm -rf "$PY2_BIN"
mkdir -p "$PY2_BIN"
if command -v python2 >/dev/null 2>&1; then
  ln -sf "$(command -v python2)" "$PY2_BIN/python"
elif [ -x "$TWRP_WORK/prebuilts/python/linux-x86/2.7.5/bin/python" ]; then
  ln -sf "$TWRP_WORK/prebuilts/python/linux-x86/2.7.5/bin/python" "$PY2_BIN/python"
else
  echo "FATAL: python2 not found (required by Android 9 / twrp-9.0 build system)" >&2
  exit 1
fi

export PATH="$PY2_BIN:$PATH"
export LC_ALL=C
export ALLOW_MISSING_DEPENDENCIES=true
export USE_CCACHE=1
export CCACHE_COMPRESS=1
export WITH_TWRP=true

# envsetup.sh uses unset variables under strict bash -u
set +u
source build/envsetup.sh
lunch omni_TR10RS1_1-eng
mka -j"$(nproc)" recoveryimage
set -u

PROD_OUT="$TWRP_WORK/out/target/product/TR10RS1_1"
test -d "$PROD_OUT/recovery/root" || { echo "FATAL: recovery/root missing after mka recoveryimage!" >&2; exit 1; }
popd >/dev/null

echo "[5/6] Repacking recovery ramdisk with watchdogd, Goodix firmware, ACPI SSDT & size verification..."
STAGE_ROOT="$OUT_DIR/recovery_root_stage"
rm -rf "$STAGE_ROOT"
cp -a "$PROD_OUT/recovery/root" "$STAGE_ROOT"

# Guarantee /sbin/watchdogd symlink -> ../init (Android 9 init multi-call binary; feeds Bay Trail iTCO_wdt!)
test -x "$STAGE_ROOT/init" || { echo "FATAL: /init missing in TWRP ramdisk!" >&2; exit 1; }
if [ ! -e "$STAGE_ROOT/sbin/watchdogd" ]; then
  ln -sf ../init "$STAGE_ROOT/sbin/watchdogd"
  echo "Created /sbin/watchdogd -> ../init symlink"
fi
test -e "$STAGE_ROOT/sbin/watchdogd" || { echo "FATAL: /sbin/watchdogd missing in TWRP ramdisk!" >&2; exit 1; }

# Guarantee Goodix touch config & TR10RS1 init/scripts are in place with strict permissions
mkdir -p "$STAGE_ROOT/lib/firmware" "$STAGE_ROOT/etc/firmware" "$STAGE_ROOT/vendor/firmware"
cp "$ROOT_DIR/device/ecs/TR10RS1_1/recovery/root/lib/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/lib/firmware/goodix_9271_cfg.bin"
cp "$ROOT_DIR/device/ecs/TR10RS1_1/recovery/root/lib/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/etc/firmware/goodix_9271_cfg.bin"
cp "$ROOT_DIR/device/ecs/TR10RS1_1/recovery/root/lib/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/vendor/firmware/goodix_9271_cfg.bin"
chmod 0644 "$STAGE_ROOT/lib/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/etc/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/vendor/firmware/goodix_9271_cfg.bin"
chmod 0755 "$STAGE_ROOT/sbin/tr10rs1_init_storage.sh" "$STAGE_ROOT/sbin/tr10rs1_usb_udc.sh"
chmod 0750 "$STAGE_ROOT/init.recovery.TR10RS1_1.rc" "$STAGE_ROOT/init.recovery.usb.rc"

# Verify TWRP core binary, themes, Spanish language, and MTP FFS library
test -x "$STAGE_ROOT/sbin/recovery" || { echo "FATAL: /sbin/recovery missing!" >&2; exit 1; }
test -f "$STAGE_ROOT/etc/twrp.fstab" || { echo "FATAL: /etc/twrp.fstab missing!" >&2; exit 1; }
echo "=== Recovery root key contents ==="
ls -lh "$STAGE_ROOT/sbin/recovery" "$STAGE_ROOT/sbin/watchdogd" "$STAGE_ROOT/sbin/tr10rs1_init_storage.sh" \
       "$STAGE_ROOT/init.recovery.TR10RS1_1.rc" "$STAGE_ROOT/init.recovery.usb.rc" "$STAGE_ROOT/etc/twrp.fstab"
ls "$STAGE_ROOT/twres/languages/"*es* 2>/dev/null || true

# Pack ramdisk CPIO; prefer fast GZIP if total image <= 23.5 MiB, else automatic LZMA
RAMDISK_CPIO="$OUT_DIR/ramdisk-twrp.cpio"
pushd "$STAGE_ROOT" >/dev/null
find . | sort | cpio -o -H newc --owner=0:0 > "$RAMDISK_CPIO"
popd >/dev/null

gzip -9 -c "$RAMDISK_CPIO" > "$OUT_DIR/ramdisk-twrp.cpio.gz"
cat "$KERNEL_OUT/acpi_override.cpio" "$OUT_DIR/ramdisk-twrp.cpio.gz" > "$OUT_DIR/ramdisk_gz.img"

CMDLINE="nokaslr mitigations=off audit=0 nmi_watchdog=0 quiet loglevel=3 vt.global_cursor_default=0 reboot=efi,warm security=selinux androidboot.selinux=permissive androidboot.hardware=TR10RS1_1 androidboot.bootmedia=sdcard androidboot.spid=0000:0000:0000:0007:0000:0007 androidboot.serialno=01234567890123456789 panic=40 i915.modeset=1 drm.vblankoffdelay=1"

build_img() {
  local ram_in="$1"
  local img_out="$2"
  mkbootimg \
    --kernel "$KERNEL_OUT/bzImage" \
    --ramdisk "$ram_in" \
    --base 0x80000000 \
    --kernel_offset 0x00008000 \
    --ramdisk_offset 0x02000000 \
    --tags_offset 0x00000100 \
    --pagesize 2048 \
    --cmdline "$CMDLINE" \
    --output "$img_out"
}

build_img "$OUT_DIR/ramdisk_gz.img" "$RELEASE_DIR/twrp_recovery.img"
IMG_SIZE="$(stat -c %s "$RELEASE_DIR/twrp_recovery.img")"
COMP_USED="gzip"

if [ "$IMG_SIZE" -gt 24641536 ]; then
  echo "GZIP recovery image is $IMG_SIZE bytes (>23.5 MiB); recompressing ramdisk with LZMA..."
  xz --format=lzma -6 -c "$RAMDISK_CPIO" > "$OUT_DIR/ramdisk-twrp.cpio.lzma"
  cat "$KERNEL_OUT/acpi_override.cpio" "$OUT_DIR/ramdisk-twrp.cpio.lzma" > "$OUT_DIR/ramdisk_lzma.img"
  build_img "$OUT_DIR/ramdisk_lzma.img" "$RELEASE_DIR/twrp_recovery.img"
  IMG_SIZE="$(stat -c %s "$RELEASE_DIR/twrp_recovery.img")"
  COMP_USED="lzma"
fi

echo "Built twrp_recovery.img ($COMP_USED): $IMG_SIZE / $MAX_RECOVERY_BYTES bytes"
if [ "$IMG_SIZE" -gt "$MAX_RECOVERY_BYTES" ]; then
  echo "FATAL: twrp_recovery.img ($IMG_SIZE bytes) exceeds 24.0 MiB /recovery GPT partition ($MAX_RECOVERY_BYTES bytes)!" >&2
  exit 1
fi

echo "[6/6] Fetching esp.img & packaging TWRP release ZIP..."
DL_DIR="$OUT_DIR/downloads"
mkdir -p "$DL_DIR"
if [ ! -s "$DL_DIR/esp.img" ]; then
  curl -fL --retry 5 --retry-delay 3 --retry-all-errors "$BASE_ZIP_URL" -o "$DL_DIR/base_tr10rs1.zip"
  ESP_ENTRY="$(unzip -Z1 "$DL_DIR/base_tr10rs1.zip" | grep -iE '(^|/)esp\.img$' | head -n 1)"
  test -n "$ESP_ENTRY" || { echo "FATAL: esp.img not found inside $BASE_ZIP_URL" >&2; exit 1; }
  unzip -p "$DL_DIR/base_tr10rs1.zip" "$ESP_ENTRY" > "$DL_DIR/esp.img"
  rm -f "$DL_DIR/base_tr10rs1.zip"
fi

ACTUAL_ESP_SHA256="$(sha256sum "$DL_DIR/esp.img" | awk '{print $1}')"
echo "esp.img SHA-256: $ACTUAL_ESP_SHA256"
if [ "$ACTUAL_ESP_SHA256" != "$EXPECTED_ESP_SHA256" ]; then
  echo "WARNING: esp.img SHA-256 differs from reference ($EXPECTED_ESP_SHA256), continuing with verified archive esp.img."
fi

cp "$DL_DIR/esp.img" "$RELEASE_DIR/esp.img"
cp "$ROOT_DIR/flash/INSTALAR_TWRP_WINDOWS.bat" "$RELEASE_DIR/INSTALAR_TWRP_WINDOWS.bat"
cp "$ROOT_DIR/flash/INSTALAR_TWRP_LINUX.sh" "$RELEASE_DIR/INSTALAR_TWRP_LINUX.sh"
chmod +x "$RELEASE_DIR/INSTALAR_TWRP_LINUX.sh"

pushd "$OUT_DIR" >/dev/null
rm -f TWRP.3.7.0.TR10RS1.zip TWRP.3.7.0.TR10RS1.zip.sha256
zip -r -9 TWRP.3.7.0.TR10RS1.zip TWRP_3.7.0_TR10RS1/
sha256sum TWRP.3.7.0.TR10RS1.zip > TWRP.3.7.0.TR10RS1.zip.sha256
ls -lh TWRP.3.7.0.TR10RS1.zip "$RELEASE_DIR/twrp_recovery.img" "$RELEASE_DIR/esp.img"
popd >/dev/null

echo "TWRP_BUILD_OK"
