#ifndef WINDOWFOLK_SHIM_H
#define WINDOWFOLK_SHIM_H

// GDI+ 的 C 接口封装。
// Swift 无法直接 import <gdiplus.h>（该模块要求 cplusplus），
// 所以这里用 C 重新包一层，只暴露渲染需要的最小集合。

#include <windows.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void *WFGpToken;
typedef void *WFGpGraphics;
typedef void *WFGpImage;
typedef void *WFGpBrush;

/// 启动 / 关闭 GDI+。
int wf_gdiplus_start(void);
void wf_gdiplus_stop(void);

/// 从文件加载图片（PNG）；失败返回 NULL。
WFGpImage wf_image_load(const wchar_t *path);
void wf_image_free(WFGpImage image);
/// 图片像素尺寸。
void wf_image_size(WFGpImage image, int *width, int *height);
/// 水平镜像的副本（逐行翻转扫描线）。GDI+ 的镜像绘制在预乘位图上不可靠，改为预先翻转一份。
WFGpImage wf_image_mirrored(WFGpImage image);

/// 变换栈深度上限（与渲染层的嵌套层数一致，实际只用 1 层）。
#define WF_MAX_TRANSFORM_DEPTH 8

/// 承载 32 位 PARGB 像素的绘图目标。`bits` 由调用方提供（DIB 内存），
/// GDI+ 直接在其中合成，因此 UpdateLayeredWindow 可以直接使用同一块内存。
typedef struct {
    void *graphics;   /* WFGpGraphics */
    void *bitmap;     /* GpBitmap*  */
    int depth;        /* 变换栈深度 */
    uintptr_t states[WF_MAX_TRANSFORM_DEPTH];  /* 保存的 GraphicsState */
} WFCanvas;

/// 在 bits 上建立绘图目标（像素格式 32bpp PARGB，stride 为字节数）。
int wf_canvas_create(void *bits, int width, int height, int stride, WFCanvas *out);
/// 建立由 GDI+ 自持内存的画布（离屏渲染、导出图片用）。
int wf_canvas_create_own(int width, int height, WFCanvas *out);
void wf_canvas_destroy(WFCanvas *canvas);
void wf_canvas_clear(WFCanvas *canvas);
/// 高质量插值（HighQualityBicubic），用于缩放 PNG。
void wf_canvas_set_smooth(WFCanvas *canvas, int smooth);
/// 把 GDI+ 的绘制结果立刻写回位图内存（`UpdateLayeredWindow` 之前必须调用）。
void wf_canvas_flush(WFCanvas *canvas);

/// 把图片的 `src` 区域（像素坐标，-1 表示整幅）绘制到 `dst`（画布像素坐标）。
void wf_canvas_draw_image(WFCanvas *canvas, WFGpImage image,
                          int sx, int sy, int sw, int sh,
                          int dx, int dy, int dw, int dh,
                          int mirror);

/// 纯色填充与描边（ARGB，非预乘）。
void wf_canvas_fill_rect(WFCanvas *canvas, int x, int y, int w, int h, uint32_t argb);
void wf_canvas_draw_line(WFCanvas *canvas, int x1, int y1, int x2, int y2,
                         uint32_t argb, int width);

/// 画一行文字（水平、垂直居中于 rect），`size` 为像素字号。
void wf_canvas_draw_text(WFCanvas *canvas, const wchar_t *text, int x, int y, int w, int h,
                         uint32_t argb, int size);

/// 单行文字的像素宽度（`size` 为像素字号）。
float wf_text_width(const wchar_t *text, int size);

// MARK: - 变换栈
//
// 木板、梯子是倾斜的，需要把绘制坐标系按两端连线旋转。
// push 保存当前世界变换并叠加「平移到 (dx, dy) → 旋转 radians」，pop 恢复。

void wf_canvas_push_transform(WFCanvas *canvas, float dx, float dy, float radians);
void wf_canvas_pop_transform(WFCanvas *canvas);

// MARK: - 形状

/// 圆角矩形（`radius` 为像素）。
void wf_canvas_fill_round_rect(WFCanvas *canvas, float x, float y, float w, float h,
                               float radius, uint32_t argb);
void wf_canvas_stroke_round_rect(WFCanvas *canvas, float x, float y, float w, float h,
                                 float radius, uint32_t argb, float width);
/// 椭圆（`x, y` 为外接矩形左上角）。
void wf_canvas_fill_ellipse(WFCanvas *canvas, float x, float y, float w, float h, uint32_t argb);
void wf_canvas_stroke_ellipse(WFCanvas *canvas, float x, float y, float w, float h,
                              uint32_t argb, float width);

#ifdef __cplusplus
}
#endif

#endif /* WINDOWFOLK_SHIM_H */
