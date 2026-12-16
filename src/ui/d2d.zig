const std = @import("std");
const w = @import("motusvane_win32").abi;

// =============================================================================
// Direct2D 1.0 + DirectWrite Pure-Zig COM Bindings (Zero External Dependencies)
// VTable slots verified directly against Windows ABI (d2d1.h / dwrite.h)
// =============================================================================

pub const D2D1_COLOR_F = extern struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32 = 1.0,

    pub fn rgb(hex: u32) D2D1_COLOR_F {
        return .{
            .r = @as(f32, @floatFromInt((hex >> 16) & 0xFF)) / 255.0,
            .g = @as(f32, @floatFromInt((hex >> 8) & 0xFF)) / 255.0,
            .b = @as(f32, @floatFromInt(hex & 0xFF)) / 255.0,
            .a = 1.0,
        };
    }

    pub fn rgba(hex: u32, alpha: f32) D2D1_COLOR_F {
        var c = rgb(hex);
        c.a = alpha;
        return c;
    }
};

/// ParkerFoundry Mechanicus Palette (matched to LumenRite & VoxShunt).
pub const Theme = struct {
    pub const obsidian = D2D1_COLOR_F.rgb(0x0B0D10);
    pub const panel = D2D1_COLOR_F.rgb(0x13171D);
    pub const panel_top = D2D1_COLOR_F.rgb(0x171C24);
    pub const well = D2D1_COLOR_F.rgb(0x1A2029);
    pub const well_deep = D2D1_COLOR_F.rgb(0x0E1116);
    pub const well_hover = D2D1_COLOR_F.rgb(0x232B36);
    pub const border_steel = D2D1_COLOR_F.rgb(0x27303C);
    pub const border_brass = D2D1_COLOR_F.rgb(0x6B5228);
    pub const brass = D2D1_COLOR_F.rgb(0xD4A03C);
    pub const amber = D2D1_COLOR_F.rgb(0xF2B84B);
    pub const brass_bg = D2D1_COLOR_F.rgb(0x251E12);
    pub const brass_bg_hover = D2D1_COLOR_F.rgb(0x362A16);
    pub const crimson = D2D1_COLOR_F.rgb(0xC81E2B);
    pub const crimson_hover = D2D1_COLOR_F.rgb(0xE02836);
    pub const crimson_soft = D2D1_COLOR_F.rgb(0x2B1418);
    pub const phosphor = D2D1_COLOR_F.rgb(0x5BA87A);
    pub const phosphor_bg = D2D1_COLOR_F.rgb(0x14261D);
    pub const text_primary = D2D1_COLOR_F.rgb(0xECEFF4);
    pub const text_warm = D2D1_COLOR_F.rgb(0xE6E2D8);
    pub const text_secondary = D2D1_COLOR_F.rgb(0x9AA5B4);
    pub const text_muted = D2D1_COLOR_F.rgb(0x667385);
};

pub const D2D1_POINT_2F = extern struct { x: f32, y: f32 };
pub const D2D1_RECT_F = extern struct { left: f32, top: f32, right: f32, bottom: f32 };
pub const D2D1_ROUNDED_RECT = extern struct { rect: D2D1_RECT_F, radiusX: f32, radiusY: f32 };
pub const D2D1_ELLIPSE = extern struct { point: D2D1_POINT_2F, radiusX: f32, radiusY: f32 };
pub const D2D1_SIZE_U = extern struct { width: u32, height: u32 };
pub const D2D1_SIZE_F = extern struct { width: f32, height: f32 };

pub const D2D1_PIXEL_FORMAT = extern struct {
    format: u32 = 0, // DXGI_FORMAT_UNKNOWN
    alphaMode: u32 = 0, // D2D1_ALPHA_MODE_UNKNOWN
};

pub const D2D1_RENDER_TARGET_PROPERTIES = extern struct {
    type: u32 = 0, // D2D1_RENDER_TARGET_TYPE_DEFAULT
    pixelFormat: D2D1_PIXEL_FORMAT = .{},
    dpiX: f32 = 0.0,
    dpiY: f32 = 0.0,
    usage: u32 = 0,
    minLevel: u32 = 0,
};

pub const D2D1_HWND_RENDER_TARGET_PROPERTIES = extern struct {
    hwnd: w.HWND,
    pixelSize: D2D1_SIZE_U,
    presentOptions: u32 = 0,
};

pub const D2DERR_RECREATE_TARGET: w.HRESULT = @bitCast(@as(u32, 0x8899000C));

pub const IID_ID2D1Factory = w.GUID{
    .Data1 = 0x06152247,
    .Data2 = 0x6f50,
    .Data3 = 0x465a,
    .Data4 = .{ 0x92, 0x45, 0x11, 0x8b, 0xfd, 0x3b, 0x60, 0x07 },
};

pub const IID_IDWriteFactory = w.GUID{
    .Data1 = 0xb859ee5a,
    .Data2 = 0xd838,
    .Data3 = 0x4b5b,
    .Data4 = .{ 0xa2, 0xe8, 0x1a, 0xdc, 0x7d, 0x93, 0xdb, 0x48 },
};

const IUnknownVtbl = extern struct {
    QueryInterface: *const fn (*anyopaque, *const w.GUID, *?*anyopaque) callconv(.winapi) w.HRESULT,
    AddRef: *const fn (*anyopaque) callconv(.winapi) u32,
    Release: *const fn (*anyopaque) callconv(.winapi) u32,
};

const ID2D1ResourceVtbl = extern struct {
    base: IUnknownVtbl,
    GetFactory: *const fn (*anyopaque, *?*anyopaque) callconv(.winapi) void,
};

const ID2D1BrushVtbl = extern struct {
    base: ID2D1ResourceVtbl,
    SetOpacity: *const fn (*anyopaque, f32) callconv(.winapi) void,
    SetTransform: *const fn (*anyopaque, *const anyopaque) callconv(.winapi) void,
    GetOpacity: *const fn (*anyopaque) callconv(.winapi) f32,
    GetTransform: *const fn (*anyopaque, *anyopaque) callconv(.winapi) void,
};

pub const ID2D1SolidColorBrush = extern struct {
    lpVtbl: *const VTable,

    pub const VTable = extern struct {
        base: ID2D1BrushVtbl,
        SetColor: *const fn (*ID2D1SolidColorBrush, *const D2D1_COLOR_F) callconv(.winapi) void,
        GetColor: *const anyopaque,
    };

    pub fn release(self: *ID2D1SolidColorBrush) void {
        _ = self.lpVtbl.base.base.base.Release(self);
    }

    pub fn setColor(self: *ID2D1SolidColorBrush, color: D2D1_COLOR_F) void {
        self.lpVtbl.SetColor(self, &color);
    }
};

pub const ID2D1Factory = extern struct {
    lpVtbl: *const VTable,

    pub const VTable = extern struct {
        base: IUnknownVtbl,
        ReloadSystemMetrics: *const anyopaque,
        GetDesktopDpi: *const fn (*ID2D1Factory, *f32, *f32) callconv(.winapi) void,
        CreateRectangleGeometry: *const anyopaque,
        CreateRoundedRectangleGeometry: *const anyopaque,
        CreateEllipseGeometry: *const anyopaque,
        CreateGeometryGroup: *const anyopaque,
        CreateTransformedGeometry: *const anyopaque,
        CreatePathGeometry: *const anyopaque,
        CreateStrokeStyle: *const anyopaque,
        CreateDrawingStateBlock: *const anyopaque,
        CreateWicBitmapRenderTarget: *const anyopaque,
        CreateHwndRenderTarget: *const fn (
            *ID2D1Factory,
            *const D2D1_RENDER_TARGET_PROPERTIES,
            *const D2D1_HWND_RENDER_TARGET_PROPERTIES,
            *?*ID2D1HwndRenderTarget,
        ) callconv(.winapi) w.HRESULT,
        CreateDxgiSurfaceRenderTarget: *const anyopaque,
        CreateDCRenderTarget: *const anyopaque,
    };

    pub fn release(self: *ID2D1Factory) void {
        _ = self.lpVtbl.base.Release(self);
    }
};

const ID2D1RenderTargetVtbl = extern struct {
    base: ID2D1ResourceVtbl, // slots 0..3
    CreateBitmap: *const anyopaque, // 4
    CreateBitmapFromWicBitmap: *const anyopaque, // 5
    CreateSharedBitmap: *const anyopaque, // 6
    CreateBitmapBrush: *const anyopaque, // 7
    CreateSolidColorBrush: *const fn (*anyopaque, *const D2D1_COLOR_F, ?*const anyopaque, *?*ID2D1SolidColorBrush) callconv(.winapi) w.HRESULT, // 8
    CreateGradientStopCollection: *const anyopaque, // 9
    CreateLinearGradientBrush: *const anyopaque, // 10
    CreateRadialGradientBrush: *const anyopaque, // 11
    CreateCompatibleRenderTarget: *const anyopaque, // 12
    CreateLayer: *const anyopaque, // 13
    CreateMesh: *const anyopaque, // 14
    DrawLine: *const fn (*anyopaque, D2D1_POINT_2F, D2D1_POINT_2F, *ID2D1SolidColorBrush, f32, ?*anyopaque) callconv(.winapi) void, // 15
    DrawRectangle: *const fn (*anyopaque, *const D2D1_RECT_F, *ID2D1SolidColorBrush, f32, ?*anyopaque) callconv(.winapi) void, // 16
    FillRectangle: *const fn (*anyopaque, *const D2D1_RECT_F, *ID2D1SolidColorBrush) callconv(.winapi) void, // 17
    DrawRoundedRectangle: *const fn (*anyopaque, *const D2D1_ROUNDED_RECT, *ID2D1SolidColorBrush, f32, ?*anyopaque) callconv(.winapi) void, // 18
    FillRoundedRectangle: *const fn (*anyopaque, *const D2D1_ROUNDED_RECT, *ID2D1SolidColorBrush) callconv(.winapi) void, // 19
    DrawEllipse: *const fn (*anyopaque, *const D2D1_ELLIPSE, *ID2D1SolidColorBrush, f32, ?*anyopaque) callconv(.winapi) void, // 20
    FillEllipse: *const fn (*anyopaque, *const D2D1_ELLIPSE, *ID2D1SolidColorBrush) callconv(.winapi) void, // 21
    DrawGeometry: *const anyopaque, // 22
    FillGeometry: *const anyopaque, // 23
    FillMesh: *const anyopaque, // 24
    FillOpacityMask: *const anyopaque, // 25
    DrawBitmap: *const anyopaque, // 26
    DrawText: *const fn (*anyopaque, [*]const u16, u32, *IDWriteTextFormat, *const D2D1_RECT_F, *ID2D1SolidColorBrush, u32, u32) callconv(.winapi) void, // 27
    DrawTextLayout: *const anyopaque, // 28
    DrawGlyphRun: *const anyopaque, // 29
    SetTransform: *const anyopaque, // 30
    GetTransform: *const anyopaque, // 31
    SetAntialiasMode: *const fn (*anyopaque, u32) callconv(.winapi) void, // 32
    GetAntialiasMode: *const anyopaque, // 33
    SetTextAntialiasMode: *const fn (*anyopaque, u32) callconv(.winapi) void, // 34
    GetTextAntialiasMode: *const anyopaque, // 35
    SetTextRenderingParams: *const anyopaque, // 36
    GetTextRenderingParams: *const anyopaque, // 37
    SetTags: *const anyopaque, // 38
    GetTags: *const anyopaque, // 39
    PushLayer: *const anyopaque, // 40
    PopLayer: *const anyopaque, // 41
    Flush: *const anyopaque, // 42
    SaveDrawingState: *const anyopaque, // 43
    RestoreDrawingState: *const anyopaque, // 44
    PushAxisAlignedClip: *const fn (*anyopaque, *const D2D1_RECT_F, u32) callconv(.winapi) void, // 45
    PopAxisAlignedClip: *const fn (*anyopaque) callconv(.winapi) void, // 46
    Clear: *const fn (*anyopaque, *const D2D1_COLOR_F) callconv(.winapi) void, // 47
    BeginDraw: *const fn (*anyopaque) callconv(.winapi) void, // 48
    EndDraw: *const fn (*anyopaque, ?*u64, ?*u64) callconv(.winapi) w.HRESULT, // 49
    GetPixelFormat: *const anyopaque, // 50
    SetDpi: *const fn (*anyopaque, f32, f32) callconv(.winapi) void, // 51
    GetDpi: *const anyopaque, // 52
    GetSize: *const anyopaque, // 53
    GetPixelSize: *const anyopaque, // 54
    GetMaximumBitmapSize: *const anyopaque, // 55
    IsSupported: *const anyopaque, // 56
};

pub const ID2D1HwndRenderTarget = extern struct {
    lpVtbl: *const VTable,

    pub const VTable = extern struct {
        base: ID2D1RenderTargetVtbl,
        CheckWindowState: *const fn (*ID2D1HwndRenderTarget) callconv(.winapi) u32,
        Resize: *const fn (*ID2D1HwndRenderTarget, *const D2D1_SIZE_U) callconv(.winapi) w.HRESULT,
        GetHwnd: *const fn (*ID2D1HwndRenderTarget) callconv(.winapi) w.HWND,
    };

    pub fn release(self: *ID2D1HwndRenderTarget) void {
        _ = self.lpVtbl.base.base.base.Release(self);
    }
};

pub const TextAlign = enum(u32) {
    leading = 0,
    trailing = 1,
    center = 2,
};

pub const ParagraphAlign = enum(u32) {
    near = 0,
    far = 1,
    center = 2,
};

pub const IDWriteTextFormat = extern struct {
    lpVtbl: *const VTable,

    pub const VTable = extern struct {
        base: IUnknownVtbl,
        SetTextAlignment: *const fn (*IDWriteTextFormat, u32) callconv(.winapi) w.HRESULT,
        SetParagraphAlignment: *const fn (*IDWriteTextFormat, u32) callconv(.winapi) w.HRESULT,
        SetWordWrapping: *const fn (*IDWriteTextFormat, u32) callconv(.winapi) w.HRESULT,
    };

    pub fn release(self: *IDWriteTextFormat) void {
        _ = self.lpVtbl.base.Release(self);
    }

    pub fn setAlignment(self: *IDWriteTextFormat, text_align: TextAlign, para_align: ParagraphAlign) void {
        _ = self.lpVtbl.SetTextAlignment(self, @backingInt(text_align));
        _ = self.lpVtbl.SetParagraphAlignment(self, @backingInt(para_align));
        _ = self.lpVtbl.SetWordWrapping(self, 1); // DWRITE_WORD_WRAPPING_NO_WRAP
    }
};

pub const IDWriteFactory = extern struct {
    lpVtbl: *const VTable,

    pub const VTable = extern struct {
        base: IUnknownVtbl, // 0..2
        GetSystemFontCollection: *const anyopaque, // 3
        CreateCustomFontCollection: *const anyopaque, // 4
        RegisterFontCollectionLoader: *const anyopaque, // 5
        UnregisterFontCollectionLoader: *const anyopaque, // 6
        CreateFontFileReference: *const anyopaque, // 7
        CreateCustomFontFileReference: *const anyopaque, // 8
        CreateFontFace: *const anyopaque, // 9
        CreateRenderingParams: *const anyopaque, // 10
        CreateMonitorRenderingParams: *const anyopaque, // 11
        CreateCustomRenderingParams: *const anyopaque, // 12
        RegisterFontFileLoader: *const anyopaque, // 13
        UnregisterFontFileLoader: *const anyopaque, // 14
        CreateTextFormat: *const fn (
            *IDWriteFactory,
            w.LPCWSTR,
            ?*anyopaque,
            u32, // font weight (400 regular, 600 semibold, 700 bold)
            u32, // style (0 normal)
            u32, // stretch (5 normal)
            f32, // font size in DIPs
            w.LPCWSTR,
            *?*IDWriteTextFormat,
        ) callconv(.winapi) w.HRESULT, // 15
    };

    pub fn release(self: *IDWriteFactory) void {
        _ = self.lpVtbl.base.Release(self);
    }
};

extern "d2d1" fn D2D1CreateFactory(
    factoryType: u32,
    riid: *const w.GUID,
    pFactoryOptions: ?*const anyopaque,
    ppIFactory: *?*ID2D1Factory,
) callconv(.winapi) w.HRESULT;

extern "dwrite" fn DWriteCreateFactory(
    factoryType: u32,
    iid: *const w.GUID,
    factory: *?*IDWriteFactory,
) callconv(.winapi) w.HRESULT;

// =============================================================================
// High-Level Hardware-Accelerated Canvas Wrapper
// =============================================================================

pub const FontKind = enum {
    title,
    section,
    body,
    body_bold,
    small,
    mono_hero,
    mono_med,
    mono_sm,
};

pub const Canvas = struct {
    d2d_factory: *ID2D1Factory,
    dw_factory: *IDWriteFactory,
    target: ?*ID2D1HwndRenderTarget = null,
    brush: ?*ID2D1SolidColorBrush = null,
    hwnd: w.HWND,
    width: f32 = 1120,
    height: f32 = 740,
    dpi_scale: f32 = 1.0,

    font_title: *IDWriteTextFormat,
    font_section: *IDWriteTextFormat,
    font_body: *IDWriteTextFormat,
    font_body_bold: *IDWriteTextFormat,
    font_small: *IDWriteTextFormat,
    font_mono_hero: *IDWriteTextFormat,
    font_mono_med: *IDWriteTextFormat,
    font_mono_sm: *IDWriteTextFormat,

    pub fn init(hwnd: w.HWND) !Canvas {
        var d2d_factory: ?*ID2D1Factory = null;
        if (D2D1CreateFactory(0, &IID_ID2D1Factory, null, &d2d_factory) < 0) {
            return error.D2DFactoryFailed;
        }
        errdefer if (d2d_factory) |f| f.release();

        var dw_factory: ?*IDWriteFactory = null;
        if (DWriteCreateFactory(0, &IID_IDWriteFactory, &dw_factory) < 0) {
            return error.DWriteFactoryFailed;
        }
        errdefer if (dw_factory) |f| f.release();

        const dw = dw_factory.?;
        const segoe = std.unicode.utf8ToUtf16LeStringLiteral("Segoe UI");
        const consolas = std.unicode.utf8ToUtf16LeStringLiteral("Consolas");
        const locale = std.unicode.utf8ToUtf16LeStringLiteral("en-us");

        var self = Canvas{
            .d2d_factory = d2d_factory.?,
            .dw_factory = dw,
            .hwnd = hwnd,
            .font_title = try createFont(dw, segoe, 700, 19.0, locale),
            .font_section = try createFont(dw, segoe, 700, 11.0, locale),
            .font_body = try createFont(dw, segoe, 400, 13.0, locale),
            .font_body_bold = try createFont(dw, segoe, 600, 13.0, locale),
            .font_small = try createFont(dw, segoe, 400, 11.5, locale),
            .font_mono_hero = try createFont(dw, consolas, 700, 28.0, locale),
            .font_mono_med = try createFont(dw, consolas, 700, 15.0, locale),
            .font_mono_sm = try createFont(dw, consolas, 400, 11.5, locale),
        };
        try self.ensureTarget();
        return self;
    }

    fn createFont(dw: *IDWriteFactory, family: w.LPCWSTR, weight: u32, size: f32, locale: w.LPCWSTR) !*IDWriteTextFormat {
        var fmt: ?*IDWriteTextFormat = null;
        if (dw.lpVtbl.CreateTextFormat(dw, family, null, weight, 0, 5, size, locale, &fmt) < 0) {
            return error.FontCreateFailed;
        }
        const f = fmt.?;
        f.setAlignment(.leading, .center);
        return f;
    }

    pub fn deinit(self: *Canvas) void {
        self.discardTarget();
        self.font_title.release();
        self.font_section.release();
        self.font_body.release();
        self.font_body_bold.release();
        self.font_small.release();
        self.font_mono_hero.release();
        self.font_mono_med.release();
        self.font_mono_sm.release();
        self.dw_factory.release();
        self.d2d_factory.release();
    }

    pub fn discardTarget(self: *Canvas) void {
        if (self.brush) |b| {
            b.release();
            self.brush = null;
        }
        if (self.target) |t| {
            t.release();
            self.target = null;
        }
    }

    pub fn ensureTarget(self: *Canvas) !void {
        if (self.target != null) return;
        var rc: w.RECT = .{ .left = 0, .top = 0, .right = 1120, .bottom = 740 };
        _ = w.GetClientRect(self.hwnd, &rc);
        const px_w: u32 = @intCast(@max(rc.right - rc.left, 1));
        const px_h: u32 = @intCast(@max(rc.bottom - rc.top, 1));

        const dpi_u = w.GetDpiForWindow(self.hwnd);
        const dpi_f: f32 = if (dpi_u >= 96) @floatFromInt(dpi_u) else 96.0;
        self.dpi_scale = dpi_f / 96.0;
        self.width = @as(f32, @floatFromInt(px_w)) / self.dpi_scale;
        self.height = @as(f32, @floatFromInt(px_h)) / self.dpi_scale;

        const rt_props = D2D1_RENDER_TARGET_PROPERTIES{
            .dpiX = dpi_f,
            .dpiY = dpi_f,
        };
        const hwnd_props = D2D1_HWND_RENDER_TARGET_PROPERTIES{
            .hwnd = self.hwnd,
            .pixelSize = .{ .width = px_w, .height = px_h },
        };

        var rt: ?*ID2D1HwndRenderTarget = null;
        if (self.d2d_factory.lpVtbl.CreateHwndRenderTarget(self.d2d_factory, &rt_props, &hwnd_props, &rt) < 0) {
            return error.CreateRenderTargetFailed;
        }
        const target = rt.?;
        target.lpVtbl.base.SetTextAntialiasMode(target, 1); // ClearType

        var br: ?*ID2D1SolidColorBrush = null;
        if (target.lpVtbl.base.CreateSolidColorBrush(target, &Theme.text_primary, null, &br) < 0) {
            target.release();
            return error.CreateBrushFailed;
        }
        self.target = target;
        self.brush = br.?;
    }

    pub fn resize(self: *Canvas, px_w: u32, px_h: u32) void {
        if (px_w == 0 or px_h == 0) return;
        const dpi_u = w.GetDpiForWindow(self.hwnd);
        const dpi_f: f32 = if (dpi_u >= 96) @floatFromInt(dpi_u) else 96.0;
        self.dpi_scale = dpi_f / 96.0;
        self.width = @as(f32, @floatFromInt(px_w)) / self.dpi_scale;
        self.height = @as(f32, @floatFromInt(px_h)) / self.dpi_scale;
        if (self.target) |t| {
            t.lpVtbl.base.SetDpi(t, dpi_f, dpi_f);
            const sz = D2D1_SIZE_U{ .width = px_w, .height = px_h };
            _ = t.lpVtbl.Resize(t, &sz);
        }
    }

    pub fn beginFrame(self: *Canvas) bool {
        self.ensureTarget() catch return false;
        const t = self.target orelse return false;
        t.lpVtbl.base.BeginDraw(t);
        t.lpVtbl.base.Clear(t, &Theme.obsidian);
        return true;
    }

    pub fn endFrame(self: *Canvas) void {
        const t = self.target orelse return;
        const hr = t.lpVtbl.base.EndDraw(t, null, null);
        if (hr == D2DERR_RECREATE_TARGET) {
            self.discardTarget();
        }
    }

    pub fn fillRect(self: *Canvas, r: D2D1_RECT_F, color: D2D1_COLOR_F) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        b.setColor(color);
        t.lpVtbl.base.FillRectangle(t, &r, b);
    }

    pub fn strokeRect(self: *Canvas, r: D2D1_RECT_F, color: D2D1_COLOR_F, width: f32) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        b.setColor(color);
        t.lpVtbl.base.DrawRectangle(t, &r, b, width, null);
    }

    pub fn fillRoundedRect(self: *Canvas, r: D2D1_RECT_F, radius: f32, color: D2D1_COLOR_F) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        b.setColor(color);
        const rr = D2D1_ROUNDED_RECT{ .rect = r, .radiusX = radius, .radiusY = radius };
        t.lpVtbl.base.FillRoundedRectangle(t, &rr, b);
    }

    pub fn strokeRoundedRect(self: *Canvas, r: D2D1_RECT_F, radius: f32, color: D2D1_COLOR_F, width: f32) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        b.setColor(color);
        const rr = D2D1_ROUNDED_RECT{ .rect = r, .radiusX = radius, .radiusY = radius };
        t.lpVtbl.base.DrawRoundedRectangle(t, &rr, b, width, null);
    }

    pub fn drawLine(self: *Canvas, x0: f32, y0: f32, x1: f32, y1: f32, color: D2D1_COLOR_F, width: f32) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        b.setColor(color);
        t.lpVtbl.base.DrawLine(t, .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y1 }, b, width, null);
    }

    pub fn fillCircle(self: *Canvas, cx: f32, cy: f32, radius: f32, color: D2D1_COLOR_F) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        b.setColor(color);
        const e = D2D1_ELLIPSE{ .point = .{ .x = cx, .y = cy }, .radiusX = radius, .radiusY = radius };
        t.lpVtbl.base.FillEllipse(t, &e, b);
    }

    pub fn strokeCircle(self: *Canvas, cx: f32, cy: f32, radius: f32, color: D2D1_COLOR_F, width: f32) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        b.setColor(color);
        const e = D2D1_ELLIPSE{ .point = .{ .x = cx, .y = cy }, .radiusX = radius, .radiusY = radius };
        t.lpVtbl.base.DrawEllipse(t, &e, b, width, null);
    }

    pub fn fillEllipse(self: *Canvas, cx: f32, cy: f32, rx: f32, ry: f32, color: D2D1_COLOR_F) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        b.setColor(color);
        const e = D2D1_ELLIPSE{ .point = .{ .x = cx, .y = cy }, .radiusX = rx, .radiusY = ry };
        t.lpVtbl.base.FillEllipse(t, &e, b);
    }

    pub fn strokeEllipse(self: *Canvas, cx: f32, cy: f32, rx: f32, ry: f32, color: D2D1_COLOR_F, width: f32) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        b.setColor(color);
        const e = D2D1_ELLIPSE{ .point = .{ .x = cx, .y = cy }, .radiusX = rx, .radiusY = ry };
        t.lpVtbl.base.DrawEllipse(t, &e, b, width, null);
    }

    pub fn pushClip(self: *Canvas, r: D2D1_RECT_F) void {
        const t = self.target orelse return;
        t.lpVtbl.base.PushAxisAlignedClip(t, &r, 0);
    }

    pub fn popClip(self: *Canvas) void {
        const t = self.target orelse return;
        t.lpVtbl.base.PopAxisAlignedClip(t);
    }

    fn fontFormat(self: *Canvas, kind: FontKind) *IDWriteTextFormat {
        return switch (kind) {
            .title => self.font_title,
            .section => self.font_section,
            .body => self.font_body,
            .body_bold => self.font_body_bold,
            .small => self.font_small,
            .mono_hero => self.font_mono_hero,
            .mono_med => self.font_mono_med,
            .mono_sm => self.font_mono_sm,
        };
    }

    pub fn drawText(
        self: *Canvas,
        text: []const u8,
        r: D2D1_RECT_F,
        kind: FontKind,
        color: D2D1_COLOR_F,
        align_h: TextAlign,
        align_v: ParagraphAlign,
    ) void {
        const t = self.target orelse return;
        const b = self.brush orelse return;
        const fmt = self.fontFormat(kind);
        fmt.setAlignment(align_h, align_v);
        b.setColor(color);

        var wbuf: [256]u16 = undefined;
        const len = @min(text.len, wbuf.len);
        for (0..len) |i| {
            wbuf[i] = text[i];
        }
        t.lpVtbl.base.DrawText(t, &wbuf, @intCast(len), fmt, &r, b, 0x00000002, 0); // D2D1_DRAW_TEXT_OPTIONS_CLIP
    }
};
