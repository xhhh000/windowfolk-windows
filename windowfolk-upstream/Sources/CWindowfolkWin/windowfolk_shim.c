// GDI+ C 封装实现。
//
// Windows SDK 的 gdiplus.h / gdiplusinit.h 只支持 C++（里面有命名空间和构造函数），
// 而 SwiftPM 的 C target 编译的是 C，因此这里不用那些头文件，
// 直接给出需要的 GDI+ 平铺 API 声明（导出名与 gdiplus.dll 一致），再链接 gdiplus.lib。
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>

#include "windowfolk_shim.h"

// MARK: - GDI+ 类型与常量（与 gdiplusenums.h / gdiplustypes.h 一致）

typedef int GpStatus;
typedef void GpGraphics;
typedef void GpImage;
typedef void GpBitmap;
typedef void GpBrush;
typedef void GpSolidFill;
typedef void GpPen;
typedef void GpFont;
typedef void GpFontFamily;
typedef void GpFontCollection;
typedef void GpStringFormat;
typedef void GpImageAttributes;
typedef uint32_t ARGB;
typedef float REAL;
typedef int GpUnit;
typedef int GpFillMode;
typedef int GpMatrixOrder;
typedef int StringAlignment;
typedef int InterpolationMode;
typedef int PixelOffsetMode;
typedef int SmoothingMode;
typedef int CompositingQuality;
typedef int TextRenderingHint;
typedef void GpPath;
typedef ULONG_PTR GpGraphicsState;

#define WF_OK 0

typedef struct {
    REAL X;
    REAL Y;
    REAL Width;
    REAL Height;
} WFRectF;

typedef struct {
    REAL X;
    REAL Y;
} WFPointF;

typedef struct {
    INT X;
    INT Y;
    INT Width;
    INT Height;
} WFRect;

typedef struct {
    UINT Width;
    UINT Height;
    INT Stride;
    INT PixelFormat;
    void *Scan0;
    UINT_PTR Reserved;
} WFBitmapData;

typedef struct {
    UINT32 GdiplusVersion;
    void *DebugEventCallback;
    BOOL SuppressBackgroundThread;
    BOOL SuppressExternalCodecs;
} WFStartupInput;

// 像素格式与枚举取值（gdipluspixelformats.h / gdiplusenums.h）
#define WF_PIXELFORMAT_32BPPPARGB 0x000E200Bu
#define WF_INTERP_NEAREST 5
#define WF_INTERP_HQBICUBIC 7
#define WF_PIXELOFFSET_HALF 2
#define WF_PIXELOFFSET_HIGH 4
#define WF_SMOOTH_NONE 3
#define WF_SMOOTH_ANTIALIAS 4
#define WF_COMPOSITE_HIGH 4
#define WF_ORDER_APPEND 1
#define WF_ALIGN_CENTER 1
#define WF_ALIGN_FAR 2
#define WF_FORMATFLAG_NOWRAP 0x00001000

// MARK: - 导入声明

__declspec(dllimport) GpStatus __stdcall GdiplusStartup(ULONG_PTR *token,
                                                        const WFStartupInput *input,
                                                        void *output);
__declspec(dllimport) void __stdcall GdiplusShutdown(ULONG_PTR token);

__declspec(dllimport) GpStatus __stdcall GdipCreateBitmapFromFile(const WCHAR *filename,
                                                                 GpBitmap **bitmap);
__declspec(dllimport) GpStatus __stdcall GdipCreateBitmapFromScan0(INT width, INT height,
                                                                  INT stride, INT format,
                                                                  BYTE *scan0, GpBitmap **bitmap);
__declspec(dllimport) GpStatus __stdcall GdipGetImageGraphicsContext(GpImage *image,
                                                                    GpGraphics **graphics);
__declspec(dllimport) GpStatus __stdcall GdipGetImageWidth(GpImage *image, UINT *width);
__declspec(dllimport) GpStatus __stdcall GdipGetImageHeight(GpImage *image, UINT *height);
__declspec(dllimport) GpStatus __stdcall GdipDisposeImage(GpImage *image);
__declspec(dllimport) GpStatus __stdcall GdipDeleteGraphics(GpGraphics *graphics);
__declspec(dllimport) GpStatus __stdcall GdipGraphicsClear(GpGraphics *graphics, ARGB color);
__declspec(dllimport) GpStatus __stdcall GdipSetInterpolationMode(GpGraphics *graphics, InterpolationMode mode);
__declspec(dllimport) GpStatus __stdcall GdipSetPixelOffsetMode(GpGraphics *graphics, PixelOffsetMode mode);
__declspec(dllimport) GpStatus __stdcall GdipSetSmoothingMode(GpGraphics *graphics, SmoothingMode mode);
__declspec(dllimport) GpStatus __stdcall GdipSetCompositingQuality(GpGraphics *graphics, CompositingQuality quality);
__declspec(dllimport) GpStatus __stdcall GdipSetTextRenderingHint(GpGraphics *graphics, TextRenderingHint hint);
__declspec(dllimport) GpStatus __stdcall GdipTranslateWorldTransform(GpGraphics *graphics, REAL dx, REAL dy,
                                                                     GpMatrixOrder order);
__declspec(dllimport) GpStatus __stdcall GdipScaleWorldTransform(GpGraphics *graphics, REAL sx, REAL sy,
                                                                 GpMatrixOrder order);
__declspec(dllimport) GpStatus __stdcall GdipResetWorldTransform(GpGraphics *graphics);
__declspec(dllimport) GpStatus __stdcall GdipFlush(GpGraphics *graphics, int intention);
__declspec(dllimport) GpStatus __stdcall GdipDrawImageRectRectI(GpGraphics *graphics, GpImage *image,
                                                                INT dstX, INT dstY, INT dstW, INT dstH,
                                                                INT srcX, INT srcY, INT srcW, INT srcH,
                                                                GpUnit srcUnit,
                                                                const GpImageAttributes *attrs,
                                                                void *callback, void *callbackData);
__declspec(dllimport) GpStatus __stdcall GdipBitmapLockBits(GpBitmap *bitmap, const WFRect *rect,
                                                            UINT flags, INT format, WFBitmapData *locked);
__declspec(dllimport) GpStatus __stdcall GdipBitmapUnlockBits(GpBitmap *bitmap, WFBitmapData *locked);
__declspec(dllimport) GpStatus __stdcall GdipDrawImagePointsRect(GpGraphics *graphics, GpImage *image,
                                                                 const WFPointF *points, INT count,
                                                                 INT srcx, INT srcy, INT srcwidth, INT srcheight,
                                                                 GpUnit srcUnit,
                                                                 const GpImageAttributes *attrs,
                                                                 void *callback, void *callbackData);
__declspec(dllimport) GpStatus __stdcall GdipCreateSolidFill(ARGB color, GpSolidFill **brush);
__declspec(dllimport) GpStatus __stdcall GdipDeleteBrush(GpBrush *brush);
__declspec(dllimport) GpStatus __stdcall GdipFillRectangleI(GpGraphics *graphics, GpBrush *brush,
                                                            INT x, INT y, INT width, INT height);
__declspec(dllimport) GpStatus __stdcall GdipCreatePen1(ARGB color, REAL width, GpUnit unit, GpPen **pen);
__declspec(dllimport) GpStatus __stdcall GdipDeletePen(GpPen *pen);
__declspec(dllimport) GpStatus __stdcall GdipDrawLineI(GpGraphics *graphics, GpPen *pen,
                                                      INT x1, INT y1, INT x2, INT y2);
__declspec(dllimport) GpStatus __stdcall GdipCreateFontFamilyFromName(const WCHAR *name,
                                                                      GpFontCollection *collection,
                                                                      GpFontFamily **family);
__declspec(dllimport) GpStatus __stdcall GdipDeleteFontFamily(GpFontFamily *family);
__declspec(dllimport) GpStatus __stdcall GdipCreateFont(const GpFontFamily *family, REAL emSize,
                                                        INT style, GpUnit unit, GpFont **font);
__declspec(dllimport) GpStatus __stdcall GdipDeleteFont(GpFont *font);
__declspec(dllimport) GpStatus __stdcall GdipCreateStringFormat(INT attributes, LANGID language,
                                                                GpStringFormat **format);
__declspec(dllimport) GpStatus __stdcall GdipDeleteStringFormat(GpStringFormat *format);
__declspec(dllimport) GpStatus __stdcall GdipSetStringFormatAlign(GpStringFormat *format, StringAlignment align);
__declspec(dllimport) GpStatus __stdcall GdipSetStringFormatLineAlign(GpStringFormat *format, StringAlignment align);
__declspec(dllimport) GpStatus __stdcall GdipSetStringFormatFlags(GpStringFormat *format, INT flags);
__declspec(dllimport) GpStatus __stdcall GdipDrawString(GpGraphics *graphics, const WCHAR *string, INT length,
                                                        const GpFont *font, const WFRectF *layoutRect,
                                                        const GpStringFormat *format, const GpBrush *brush);
__declspec(dllimport) GpStatus __stdcall GdipMeasureString(GpGraphics *graphics, const WCHAR *string, INT length,
                                                           const GpFont *font, const WFRectF *layoutRect,
                                                           const GpStringFormat *format, WFRectF *boundingBox,
                                                           INT *codepointsFitted, INT *linesFilled);
__declspec(dllimport) GpStatus __stdcall GdipSaveGraphics(GpGraphics *graphics, GpGraphicsState *state);
__declspec(dllimport) GpStatus __stdcall GdipRestoreGraphics(GpGraphics *graphics, GpGraphicsState state);
__declspec(dllimport) GpStatus __stdcall GdipRotateWorldTransform(GpGraphics *graphics, REAL angle,
                                                                  GpMatrixOrder order);
__declspec(dllimport) GpStatus __stdcall GdipCreatePath(GpFillMode fillMode, GpPath **path);
__declspec(dllimport) GpStatus __stdcall GdipDeletePath(GpPath *path);
__declspec(dllimport) GpStatus __stdcall GdipAddPathArc(GpPath *path, REAL x, REAL y, REAL width, REAL height,
                                                        REAL startAngle, REAL sweepAngle);
__declspec(dllimport) GpStatus __stdcall GdipStartPathFigure(GpPath *path);
__declspec(dllimport) GpStatus __stdcall GdipClosePathFigure(GpPath *path);
__declspec(dllimport) GpStatus __stdcall GdipAddPathEllipse(GpPath *path, REAL x, REAL y, REAL width, REAL height);
__declspec(dllimport) GpStatus __stdcall GdipFillPath(GpGraphics *graphics, GpBrush *brush, GpPath *path);
__declspec(dllimport) GpStatus __stdcall GdipDrawPath(GpGraphics *graphics, GpPen *pen, GpPath *path);
__declspec(dllimport) GpStatus __stdcall GdipCreateFromHDC(HDC hdc, GpGraphics **graphics);

// MARK: - 实现

static ULONG_PTR g_token = 0;
static int g_started = 0;

int wf_gdiplus_start(void) {
    if (g_started) return 0;
    WFStartupInput input;
    ZeroMemory(&input, sizeof(input));
    input.GdiplusVersion = 1;
    if (GdiplusStartup(&g_token, &input, NULL) != WF_OK) return -1;
    g_started = 1;
    return 0;
}

void wf_gdiplus_stop(void) {
    if (!g_started) return;
    GdiplusShutdown(g_token);
    g_started = 0;
}

WFGpImage wf_image_load(const wchar_t *path) {
    GpBitmap *bitmap = NULL;
    if (GdipCreateBitmapFromFile((const WCHAR *)path, &bitmap) != WF_OK) return NULL;
    return (WFGpImage)bitmap;
}

WFGpImage wf_image_mirrored(WFGpImage image) {
    if (!image) return NULL;
    int w = 0, h = 0;
    wf_image_size(image, &w, &h);
    if (w <= 0 || h <= 0) return NULL;
    GpBitmap *copy = NULL;
    if (GdipCreateBitmapFromScan0(w, h, 0, WF_PIXELFORMAT_32BPPPARGB, NULL, &copy) != WF_OK) return NULL;
    WFRect rect;
    rect.X = 0;
    rect.Y = 0;
    rect.Width = w;
    rect.Height = h;
    WFBitmapData source, target;
    ZeroMemory(&source, sizeof(source));
    ZeroMemory(&target, sizeof(target));
    const UINT read = 1 /* ImageLockModeRead */;
    const UINT write = 2 /* ImageLockModeWrite */;
    if (GdipBitmapLockBits((GpBitmap *)image, &rect, read, WF_PIXELFORMAT_32BPPPARGB, &source) != WF_OK) {
        GdipDisposeImage((GpImage *)copy);
        return NULL;
    }
    if (GdipBitmapLockBits(copy, &rect, write, WF_PIXELFORMAT_32BPPPARGB, &target) != WF_OK) {
        GdipBitmapUnlockBits((GpBitmap *)image, &source);
        GdipDisposeImage((GpImage *)copy);
        return NULL;
    }
    for (int y = 0; y < h; y++) {
        const BYTE *srcRow = (const BYTE *)source.Scan0 + (size_t)y * source.Stride;
        BYTE *dstRow = (BYTE *)target.Scan0 + (size_t)y * target.Stride;
        for (int x = 0; x < w; x++) {
            const BYTE *src = srcRow + (size_t)(w - 1 - x) * 4;
            BYTE *dst = dstRow + (size_t)x * 4;
            dst[0] = src[0];
            dst[1] = src[1];
            dst[2] = src[2];
            dst[3] = src[3];
        }
    }
    GdipBitmapUnlockBits(copy, &target);
    GdipBitmapUnlockBits((GpBitmap *)image, &source);
    return (WFGpImage)copy;
}

void wf_image_free(WFGpImage image) {
    if (image) GdipDisposeImage((GpImage *)image);
}

void wf_image_size(WFGpImage image, int *width, int *height) {
    UINT w = 0, h = 0;
    if (!image || !width || !height) return;
    GdipGetImageWidth((GpImage *)image, &w);
    GdipGetImageHeight((GpImage *)image, &h);
    *width = (int)w;
    *height = (int)h;
}

int wf_canvas_create(void *bits, int width, int height, int stride, WFCanvas *out) {
    GpBitmap *bitmap = NULL;
    // 32bppPARGB（预乘 alpha）正是 UpdateLayeredWindow 需要的格式，
    // 因此 GDI+ 直接在我们的 DIB 内存里合成，不必再拷贝或转换。
    if (GdipCreateBitmapFromScan0(width, height, stride, WF_PIXELFORMAT_32BPPPARGB,
                                  (BYTE *)bits, &bitmap) != WF_OK) {
        return -1;
    }
    GpGraphics *graphics = NULL;
    if (GdipGetImageGraphicsContext((GpImage *)bitmap, &graphics) != WF_OK) {
        GdipDisposeImage((GpImage *)bitmap);
        return -1;
    }
    out->graphics = graphics;
    out->bitmap = bitmap;
    out->depth = 0;
    return 0;
}

int wf_canvas_create_own(int width, int height, WFCanvas *out) {
    GpBitmap *bitmap = NULL;
    // scan0 为 NULL 且 stride 为 0：由 GDI+ 自己分配像素内存。
    if (GdipCreateBitmapFromScan0(width, height, 0, WF_PIXELFORMAT_32BPPPARGB, NULL, &bitmap) != WF_OK) {
        return -1;
    }
    GpGraphics *graphics = NULL;
    if (GdipGetImageGraphicsContext((GpImage *)bitmap, &graphics) != WF_OK) {
        GdipDisposeImage((GpImage *)bitmap);
        return -1;
    }
    out->graphics = graphics;
    out->bitmap = bitmap;
    out->depth = 0;
    return 0;
}

void wf_canvas_destroy(WFCanvas *canvas) {
    if (!canvas) return;
    if (canvas->graphics) GdipDeleteGraphics((GpGraphics *)canvas->graphics);
    if (canvas->bitmap) GdipDisposeImage((GpImage *)canvas->bitmap);
    canvas->graphics = NULL;
    canvas->bitmap = NULL;
}

void wf_canvas_clear(WFCanvas *canvas) {
    if (!canvas || !canvas->graphics) return;
    GdipGraphicsClear((GpGraphics *)canvas->graphics, 0x00000000);
}

void wf_canvas_set_smooth(WFCanvas *canvas, int smooth) {
    if (!canvas || !canvas->graphics) return;
    GpGraphics *g = (GpGraphics *)canvas->graphics;
    GdipSetInterpolationMode(g, smooth ? WF_INTERP_HQBICUBIC : WF_INTERP_NEAREST);
    GdipSetPixelOffsetMode(g, smooth ? WF_PIXELOFFSET_HIGH : WF_PIXELOFFSET_HALF);
    GdipSetSmoothingMode(g, smooth ? WF_SMOOTH_ANTIALIAS : WF_SMOOTH_NONE);
    GdipSetCompositingQuality(g, WF_COMPOSITE_HIGH);
    GdipSetTextRenderingHint(g, 5 /* TextRenderingHintAntiAliasGridFit */);
}

void wf_canvas_flush(WFCanvas *canvas) {
    if (!canvas || !canvas->graphics) return;
    // FlushIntentionSync = 1：立即完成，不留在内部队列里。
    GdipFlush((GpGraphics *)canvas->graphics, 1);
}

void wf_canvas_draw_image(WFCanvas *canvas, WFGpImage image,
                          int sx, int sy, int sw, int sh,
                          int dx, int dy, int dw, int dh,
                          int mirror) {
    if (!canvas || !canvas->graphics || !image) return;
    GpGraphics *g = (GpGraphics *)canvas->graphics;
    if (!mirror) {
        GdipDrawImageRectRectI(g, (GpImage *)image, dx, dy, dw, dh, sx, sy, sw, sh,
                               2 /* UnitPixel */, NULL, NULL, NULL);
        return;
    }
    // 水平镜像：用三个目标点给出一个翻转的平行四边形（左上 → 右上 → 左下），
    // 这是 GDI+ 官方的镜像画法，不依赖世界变换的保存/恢复。
    WFPointF points[3];
    points[0].X = (REAL)(dx + dw);
    points[0].Y = (REAL)dy;
    points[1].X = (REAL)dx;
    points[1].Y = (REAL)dy;
    points[2].X = (REAL)(dx + dw);
    points[2].Y = (REAL)(dy + dh);
    GdipDrawImagePointsRect(g, (GpImage *)image, points, 3, sx, sy, sw, sh,
                            2 /* UnitPixel */, NULL, NULL, NULL);
}

void wf_canvas_fill_rect(WFCanvas *canvas, int x, int y, int w, int h, uint32_t argb) {
    if (!canvas || !canvas->graphics) return;
    GpSolidFill *brush = NULL;
    if (GdipCreateSolidFill((ARGB)argb, &brush) != WF_OK) return;
    GdipFillRectangleI((GpGraphics *)canvas->graphics, (GpBrush *)brush, x, y, w, h);
    GdipDeleteBrush((GpBrush *)brush);
}

void wf_canvas_draw_line(WFCanvas *canvas, int x1, int y1, int x2, int y2,
                         uint32_t argb, int width) {
    if (!canvas || !canvas->graphics) return;
    GpPen *pen = NULL;
    if (GdipCreatePen1((ARGB)argb, (REAL)(width > 0 ? width : 1), 2 /* UnitPixel */, &pen) != WF_OK) return;
    GdipDrawLineI((GpGraphics *)canvas->graphics, pen, x1, y1, x2, y2);
    GdipDeletePen(pen);
}

/// 统一的界面字体（与 macOS 版 ThoughtBubbleNode 用系统字体一致：优先中文字形完整的雅黑）。
static GpFont *wf_make_font(int size) {
    GpFontFamily *family = NULL;
    if (GdipCreateFontFamilyFromName(L"Microsoft YaHei UI", NULL, &family) != WF_OK &&
        GdipCreateFontFamilyFromName(L"Segoe UI", NULL, &family) != WF_OK) {
        return NULL;
    }
    GpFont *font = NULL;
    if (GdipCreateFont(family, (REAL)(size > 0 ? size : 12), 0 /* FontStyleRegular */,
                       2 /* UnitPixel */, &font) != WF_OK) {
        font = NULL;
    }
    GdipDeleteFontFamily(family);
    return font;
}

void wf_canvas_draw_text(WFCanvas *canvas, const wchar_t *text, int x, int y, int w, int h,
                         uint32_t argb, int size) {
    if (!canvas || !canvas->graphics || !text) return;
    GpGraphics *g = (GpGraphics *)canvas->graphics;
    GpFont *font = wf_make_font(size);
    if (!font) return;
    GpStringFormat *format = NULL;
    GdipCreateStringFormat(0, 0, &format);
    if (format) {
        GdipSetStringFormatAlign(format, WF_ALIGN_CENTER);
        GdipSetStringFormatLineAlign(format, WF_ALIGN_CENTER);
        GdipSetStringFormatFlags(format, WF_FORMATFLAG_NOWRAP);
    }
    GpSolidFill *brush = NULL;
    GdipCreateSolidFill((ARGB)argb, &brush);
    if (brush) {
        WFRectF rect;
        rect.X = (REAL)x;
        rect.Y = (REAL)y;
        rect.Width = (REAL)w;
        rect.Height = (REAL)h;
        GdipDrawString(g, (const WCHAR *)text, -1, font, &rect, format, (GpBrush *)brush);
        GdipDeleteBrush((GpBrush *)brush);
    }
    if (format) GdipDeleteStringFormat(format);
    GdipDeleteFont(font);
}

float wf_text_width(const wchar_t *text, int size) {
    if (!text) return 0.0f;
    GpFont *font = wf_make_font(size);
    if (!font) return 0.0f;
    // 测量需要一个 Graphics：用屏幕 DC 临时建一个。
    GpGraphics *g = NULL;
    HDC hdc = GetDC(NULL);
    if (!hdc || GdipCreateFromHDC(hdc, &g) != WF_OK) {
        if (hdc) ReleaseDC(NULL, hdc);
        GdipDeleteFont(font);
        return 0.0f;
    }
    GpStringFormat *format = NULL;
    GdipCreateStringFormat(0, 0, &format);
    if (format) GdipSetStringFormatFlags(format, WF_FORMATFLAG_NOWRAP);
    WFRectF layout;
    layout.X = 0;
    layout.Y = 0;
    layout.Width = 100000.0f;
    layout.Height = 100000.0f;
    WFRectF box;
    ZeroMemory(&box, sizeof(box));
    float width = 0.0f;
    if (GdipMeasureString(g, (const WCHAR *)text, -1, font, &layout, format, &box, NULL, NULL) == WF_OK) {
        width = box.Width;
    }
    if (format) GdipDeleteStringFormat(format);
    GdipDeleteGraphics(g);
    ReleaseDC(NULL, hdc);
    GdipDeleteFont(font);
    return width;
}

// MARK: - 变换栈

void wf_canvas_push_transform(WFCanvas *canvas, float dx, float dy, float radians) {
    if (!canvas || !canvas->graphics) return;
    GpGraphics *g = (GpGraphics *)canvas->graphics;
    GpGraphicsState state = 0;
    if (GdipSaveGraphics(g, &state) != WF_OK) return;
    GdipTranslateWorldTransform(g, dx, dy, WF_ORDER_APPEND);
    if (radians != 0.0f) {
        // GDI+ 的正角是顺时针，而屏幕坐标 y 向下，两者正好同向，直接用弧度转角度。
        GdipRotateWorldTransform(g, radians * (REAL)(180.0 / 3.14159265358979323846), WF_ORDER_APPEND);
    }
    canvas->depth++;
    canvas->states[canvas->depth < WF_MAX_TRANSFORM_DEPTH ? canvas->depth : WF_MAX_TRANSFORM_DEPTH - 1] = state;
}

void wf_canvas_pop_transform(WFCanvas *canvas) {
    if (!canvas || !canvas->graphics || canvas->depth <= 0) return;
    GpGraphics *g = (GpGraphics *)canvas->graphics;
    int index = canvas->depth < WF_MAX_TRANSFORM_DEPTH ? canvas->depth : WF_MAX_TRANSFORM_DEPTH - 1;
    GdipRestoreGraphics(g, canvas->states[index]);
    canvas->depth--;
}

// MARK: - 形状

/// 圆角矩形的路径（四角各一段 90° 圆弧）。
static GpPath *wf_round_rect_path(float x, float y, float w, float h, float radius) {
    if (w <= 0.0f || h <= 0.0f) return NULL;
    float r = radius;
    float limit = (w < h ? w : h) / 2.0f;
    if (r > limit) r = limit;
    if (r < 0.0f) r = 0.0f;
    GpPath *path = NULL;
    if (GdipCreatePath(0 /* FillModeAlternate */, &path) != WF_OK) return NULL;
    float d = r * 2.0f;
    GdipStartPathFigure(path);
    GdipAddPathArc(path, x, y, d, d, 180.0f, 90.0f);
    GdipAddPathArc(path, x + w - d, y, d, d, 270.0f, 90.0f);
    GdipAddPathArc(path, x + w - d, y + h - d, d, d, 0.0f, 90.0f);
    GdipAddPathArc(path, x, y + h - d, d, d, 90.0f, 90.0f);
    GdipClosePathFigure(path);
    return path;
}

void wf_canvas_fill_round_rect(WFCanvas *canvas, float x, float y, float w, float h,
                               float radius, uint32_t argb) {
    if (!canvas || !canvas->graphics) return;
    GpPath *path = wf_round_rect_path(x, y, w, h, radius);
    if (!path) return;
    GpSolidFill *brush = NULL;
    if (GdipCreateSolidFill((ARGB)argb, &brush) == WF_OK) {
        GdipFillPath((GpGraphics *)canvas->graphics, (GpBrush *)brush, path);
        GdipDeleteBrush((GpBrush *)brush);
    }
    GdipDeletePath(path);
}

void wf_canvas_stroke_round_rect(WFCanvas *canvas, float x, float y, float w, float h,
                                 float radius, uint32_t argb, float width) {
    if (!canvas || !canvas->graphics) return;
    GpPath *path = wf_round_rect_path(x, y, w, h, radius);
    if (!path) return;
    GpPen *pen = NULL;
    if (GdipCreatePen1((ARGB)argb, width > 0.0f ? width : 1.0f, 2 /* UnitPixel */, &pen) == WF_OK) {
        GdipDrawPath((GpGraphics *)canvas->graphics, pen, path);
        GdipDeletePen(pen);
    }
    GdipDeletePath(path);
}

void wf_canvas_fill_ellipse(WFCanvas *canvas, float x, float y, float w, float h, uint32_t argb) {
    if (!canvas || !canvas->graphics || w <= 0.0f || h <= 0.0f) return;
    GpPath *path = NULL;
    if (GdipCreatePath(0 /* FillModeAlternate */, &path) != WF_OK) return;
    GdipAddPathEllipse(path, x, y, w, h);
    GpSolidFill *brush = NULL;
    if (GdipCreateSolidFill((ARGB)argb, &brush) == WF_OK) {
        GdipFillPath((GpGraphics *)canvas->graphics, (GpBrush *)brush, path);
        GdipDeleteBrush((GpBrush *)brush);
    }
    GdipDeletePath(path);
}

void wf_canvas_stroke_ellipse(WFCanvas *canvas, float x, float y, float w, float h,
                              uint32_t argb, float width) {
    if (!canvas || !canvas->graphics || w <= 0.0f || h <= 0.0f) return;
    GpPath *path = NULL;
    if (GdipCreatePath(0 /* FillModeAlternate */, &path) != WF_OK) return;
    GdipAddPathEllipse(path, x, y, w, h);
    GpPen *pen = NULL;
    if (GdipCreatePen1((ARGB)argb, width > 0.0f ? width : 1.0f, 2 /* UnitPixel */, &pen) == WF_OK) {
        GdipDrawPath((GpGraphics *)canvas->graphics, pen, path);
        GdipDeletePen(pen);
    }
    GdipDeletePath(path);
}
