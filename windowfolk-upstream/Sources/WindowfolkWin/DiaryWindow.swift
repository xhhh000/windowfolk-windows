import Foundation
import WindowfolkCore
import WinSDK

/// Diary_Window（对应 macOS 的 `DiaryWindowController` + `DiaryView`，Requirement 13.12、11.11）。
///
/// - 单例窗口：第一次 `show()` 时创建，关闭后隐藏保留，再次 `show()` 时移到最前，不新开第二个。
/// - 顶部「写今天的日记」，下方按日期分组列出日记；没有日记时显示空状态。
/// - 窗口属于本进程，`Win32WindowSource` 按 pid 过滤，不会成为 Eligible_Window。
/// - 由 `DiaryCoordinator` 创建并持有；写入按钮回调到协调器。
@MainActor
final class DiaryWindow {
    private(set) var hwnd: HWND?
    private var writeButton: HWND?
    private var writingLabel: HWND?

    private var font: HFONT?
    private var boldFont: HFONT?
    private var titleFont: HFONT?

    /// 已按日期从新到旧排好（`DiaryBatch.displayOrder`）。
    private var entries: [DiaryEntry] = []
    /// 至少读取过一次。读取前不显示空状态，避免一闪而过。
    private var loaded = false
    /// 「写今天的日记」进行中。
    private var isWriting = false
    var onWriteToday: (@MainActor () -> Void)?

    /// 排好版的行（日期标题、居民名、正文），`y` 为内容坐标。
    private struct Row {
        enum Kind { case dateHeader, residentName, body }
        var kind: Kind
        var text: String
        var y: Int32
        var height: Int32
    }

    private var rows: [Row] = []
    private var contentHeight: Int32 = 0
    private var layoutWidth: Int32 = 0
    private var scrollY: Int32 = 0
    private var needsLayout = true

    private var headerHeight: Int32 { Ui.scaled(44, dpi: Ui.dpi(hwnd)) }

    private enum Control: Int {
        case writeButton = 201
        case writingLabel = 202
    }

    private static let className = "WindowfolkDiary"
    private static var classRegistered = false
    private static var instances: [UInt64: DiaryWindow] = [:]

    // MARK: - 显示

    func show() {
        if hwnd == nil {
            guard create() else { return }
        }
        guard let hwnd else { return }
        ShowWindow(hwnd, SW_SHOW)
        SetForegroundWindow(hwnd)
        updateWritingUI()
    }

    /// 批次结束后由协调器调用。
    func update(_ list: [DiaryEntry], loaded: Bool = true) {
        entries = list
        self.loaded = loaded
        invalidateLayout()
        if let hwnd { _ = InvalidateRect(hwnd, nil, true) }
    }

    /// 自检用：把客户区导出成 BMP（不需要窗口可见）。
    func snapshot(to path: String) -> Bool {
        if hwnd == nil { guard create() else { return false } }
        guard let hwnd else { return false }
        var client = RECT()
        guard GetClientRect(hwnd, &client) else { return false }
        return Ui.snapshot(of: hwnd, width: Int(client.right - client.left),
                           height: Int(client.bottom - client.top), to: path)
    }

    /// 「写今天的日记」进行中：按钮禁用并显示提示（对应 `DiaryViewModel.isWriting`）。
    func setWriting(_ writing: Bool) {
        isWriting = writing
        updateWritingUI()
    }

    private func updateWritingUI() {
        EnableWindow(writeButton, !isWriting)
        ShowWindow(writingLabel, isWriting ? SW_SHOW : SW_HIDE)
    }

    // MARK: - 创建

    private func create() -> Bool {
        Self.registerClassIfNeeded()
        let dpi = Ui.dpi(nil)
        var frame = RECT(left: 0, top: 0, right: Ui.scaled(420, dpi: dpi),
                         bottom: Ui.scaled(520, dpi: dpi))
        _ = AdjustWindowRectEx(&frame, DWORD(WS_OVERLAPPEDWINDOW), false, 0)
        let width = frame.right - frame.left
        let height = frame.bottom - frame.top

        guard let handle = Ui.withWide(Self.className, { name in
            Ui.withWide("日记") { title in
                CreateWindowExW(0, name, title, DWORD(WS_OVERLAPPEDWINDOW) | DWORD(WS_VSCROLL),
                                Int32(CW_USEDEFAULT), Int32(CW_USEDEFAULT), width, height,
                                nil, nil, GetModuleHandleW(nil), nil)
            }
        }) else { return false }
        hwnd = handle
        Self.instances[Win32.handleKey(handle)] = self
        _ = SetWindowLongPtrW(handle, GWLP_USERDATA,
                              LONG_PTR(UInt64(UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque()))))

        let dpiNow = Ui.dpi(handle)
        font = Ui.makeFont(points: 10, dpi: dpiNow)
        boldFont = Ui.makeFont(points: 10, dpi: dpiNow, bold: true)
        titleFont = Ui.makeFont(points: 12, dpi: dpiNow, bold: true)

        writeButton = Ui.control("BUTTON",
                                 style: Int32(WS_CHILD) | Int32(WS_VISIBLE) | Int32(WS_TABSTOP)
                                     | Int32(BS_PUSHBUTTON),
                                 parent: handle, id: Control.writeButton.rawValue,
                                 x: 0, y: 0, width: 0, height: 0)
        Ui.setFont(font, of: writeButton)
        Ui.setText("写今天的日记", of: writeButton)

        writingLabel = Ui.control("STATIC",
                                  style: Int32(WS_CHILD) | Int32(SS_RIGHT),
                                  parent: handle, id: Control.writingLabel.rawValue,
                                  x: 0, y: 0, width: 0, height: 0)
        Ui.setFont(font, of: writingLabel)
        Ui.setText("正在写…", of: writingLabel)

        layoutControls(width: windowClientWidth(), dpi: dpiNow)
        bringToCenter(handle)
        return true
    }

    private func windowClientWidth() -> Int32 {
        guard let hwnd else { return 0 }
        var rect = RECT()
        guard GetClientRect(hwnd, &rect) else { return 0 }
        return rect.right - rect.left
    }

    private func layoutControls(width: Int32, dpi: UINT) {
        let margin = Ui.scaled(12, dpi: dpi)
        let buttonWidth = Ui.scaled(120, dpi: dpi)
        let buttonHeight = Ui.scaled(26, dpi: dpi)
        let top = Ui.scaled(9, dpi: dpi)
        if let writeButton {
            _ = SetWindowPos(writeButton, nil, width - margin - buttonWidth, top, buttonWidth,
                             buttonHeight, UINT(SWP_NOZORDER))
        }
        if let writingLabel {
            let labelWidth = Ui.scaled(80, dpi: dpi)
            _ = SetWindowPos(writingLabel, nil, width - margin - buttonWidth - labelWidth - 8, top,
                             labelWidth, buttonHeight, UINT(SWP_NOZORDER))
        }
        needsLayout = true
    }

    private func bringToCenter(_ hwnd: HWND) {
        var frame = RECT()
        guard GetWindowRect(hwnd, &frame) else { return }
        let width = frame.right - frame.left
        let height = frame.bottom - frame.top
        let x = max((GetSystemMetrics(SM_CXSCREEN) - width) / 2, 0)
        let y = max((GetSystemMetrics(SM_CYSCREEN) - height) / 2, 0)
        _ = SetWindowPos(hwnd, nil, x, y, 0, 0, UINT(SWP_NOSIZE | SWP_NOZORDER))
    }

    private static func registerClassIfNeeded() {
        guard !classRegistered else { return }
        var wc = WNDCLASSEXW()
        wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        wc.style = UINT(CS_HREDRAW | CS_VREDRAW)
        wc.hbrBackground = GetSysColorBrush(COLOR_WINDOW)
        wc.lpfnWndProc = { hwnd, message, wparam, lparam in
            guard let hwnd else { return DefWindowProcW(hwnd, message, wparam, lparam) }
            let key = Win32.handleKey(hwnd)
            guard let window = DiaryWindow.instances[key] else {
                return DefWindowProcW(hwnd, message, wparam, lparam)
            }
            return MainActor.assumeIsolated {
                window.handle(message: message, wparam: wparam, lparam: lparam)
            }
        }
        wc.hInstance = GetModuleHandleW(nil)
        Self.className.withCString(encodedAs: UTF16.self) { name in
            wc.lpszClassName = name
            classRegistered = RegisterClassExW(&wc) != 0
        }
    }

    // MARK: - 消息

    private func handle(message: UINT, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
        switch message {
        case UINT(WM_COMMAND):
            let id = Int(wparam & 0xFFFF)
            let code = UINT((wparam >> 16) & 0xFFFF)
            if id == Control.writeButton.rawValue, code == UINT(BN_CLICKED), !isWriting {
                onWriteToday?()
            }
            return 0
        case UINT(WM_SIZE):
            layoutControls(width: windowClientWidth(), dpi: Ui.dpi(hwnd))
            invalidateLayout()
            _ = InvalidateRect(hwnd, nil, true)
            return 0
        case UINT(WM_GETMINMAXINFO):
            let dpi = Ui.dpi(hwnd)
            if let info = UnsafeMutablePointer<MINMAXINFO>(bitPattern: Int(lparam)) {
                info.pointee.ptMinTrackSize.x = Ui.scaled(320, dpi: dpi)
                info.pointee.ptMinTrackSize.y = Ui.scaled(360, dpi: dpi)
            }
            return 0
        case UINT(WM_VSCROLL):
            handleScroll(wparam)
            return 0
        case UINT(WM_MOUSEWHEEL):
            let delta = Int32(Int16(truncatingIfNeeded: (wparam >> 16) & 0xFFFF))
            let step = Ui.scaled(48, dpi: Ui.dpi(hwnd))
            scrollTo(scrollY - (delta / 120) * step)
            return 0
        case UINT(WM_CLOSE):
            // 关闭只隐藏，窗口对象保留供下次复用（对应 `isReleasedWhenClosed = false`）。
            if let hwnd { ShowWindow(hwnd, SW_HIDE) }
            return 0
        case UINT(WM_PAINT):
            var ps = PAINTSTRUCT()
            let dc = BeginPaint(hwnd, &ps)
            render(into: dc)
            EndPaint(hwnd, &ps)
            return 0
        case UINT(WM_PRINTCLIENT):
            // 截图时只负责客户区内容；WM_PRINT 交给 DefWindowProc，由它再画子控件（按钮）。
            render(into: HDC(bitPattern: UInt(wparam)))
            return 0
        case UINT(WM_ERASEBKGND):
            return 1
        default:
            return DefWindowProcW(hwnd, message, wparam, lparam)
        }
    }

    private func handleScroll(_ wparam: WPARAM) {
        let code = UINT(wparam & 0xFFFF)
        let dpi = Ui.dpi(hwnd)
        let line = Ui.scaled(32, dpi: dpi)
        let page = max(viewportHeight() - line, line)
        switch code {
        case UINT(SB_LINEUP): scrollTo(scrollY - line)
        case UINT(SB_LINEDOWN): scrollTo(scrollY + line)
        case UINT(SB_PAGEUP): scrollTo(scrollY - page)
        case UINT(SB_PAGEDOWN): scrollTo(scrollY + page)
        case UINT(SB_THUMBTRACK), UINT(SB_THUMBPOSITION):
            let position = Int32(Int16(truncatingIfNeeded: (wparam >> 16) & 0xFFFF))
            scrollTo(position)
        case UINT(SB_TOP): scrollTo(0)
        case UINT(SB_BOTTOM): scrollTo(contentHeight)
        default: break
        }
    }

    private func scrollTo(_ value: Int32) {
        let limit = max(contentHeight - viewportHeight(), 0)
        let clamped = min(max(value, 0), limit)
        guard clamped != scrollY else { return }
        scrollY = clamped
        updateScrollBar()
        if let hwnd { _ = InvalidateRect(hwnd, nil, true) }
    }

    private func viewportHeight() -> Int32 {
        guard let hwnd else { return 0 }
        var rect = RECT()
        guard GetClientRect(hwnd, &rect) else { return 0 }
        return max(rect.bottom - rect.top - headerHeight, 0)
    }

    private func updateScrollBar() {
        guard let hwnd else { return }
        var info = SCROLLINFO()
        info.cbSize = UINT(MemoryLayout<SCROLLINFO>.size)
        info.fMask = UINT(SIF_RANGE | SIF_PAGE | SIF_POS)
        info.nMin = 0
        info.nMax = max(contentHeight - 1, 0)
        info.nPage = UINT(max(viewportHeight(), 1))
        info.nPos = scrollY
        _ = SetScrollInfo(hwnd, SB_VERT, &info, true)
    }

    private func invalidateLayout() {
        needsLayout = true
    }

    // MARK: - 排版

    private func relayout(width: Int32) {
        rows.removeAll()
        let dpi = Ui.dpi(hwnd)
        let margin = Ui.scaled(16, dpi: dpi)
        let textWidth = max(width - margin * 2, Ui.scaled(80, dpi: dpi))
        var y: Int32 = 0
        var previousDate: LocalDate?

        for entry in entries {
            if entry.date != previousDate {
                if previousDate != nil { y += Ui.scaled(10, dpi: dpi) }
                let text = entry.date.description
                let height = Ui.measure(text, width: textWidth, font: boldFont,
                                        flags: UINT(DT_SINGLELINE | DT_NOPREFIX))
                rows.append(Row(kind: .dateHeader, text: text, y: y, height: height))
                y += height + Ui.scaled(4, dpi: dpi)
                previousDate = entry.date
            }
            let name = ResidentName(entry.resident).rawValue
            let nameHeight = Ui.measure(name, width: textWidth, font: boldFont,
                                        flags: UINT(DT_SINGLELINE | DT_NOPREFIX))
            rows.append(Row(kind: .residentName, text: name, y: y, height: nameHeight))
            y += nameHeight + Ui.scaled(2, dpi: dpi)

            let bodyHeight = Ui.measure(entry.text, width: textWidth, font: font,
                                        flags: UINT(DT_WORDBREAK | DT_NOPREFIX))
            rows.append(Row(kind: .body, text: entry.text, y: y, height: bodyHeight))
            y += bodyHeight + Ui.scaled(10, dpi: dpi)
        }
        contentHeight = y + Ui.scaled(12, dpi: dpi)
        layoutWidth = width
        needsLayout = false
        let limit = max(contentHeight - viewportHeight(), 0)
        if scrollY > limit { scrollY = limit }
        updateScrollBar()
    }

    // MARK: - 绘制

    private func render(into dc: HDC?) {
        guard let hwnd, let dc else { return }
        var client = RECT()
        _ = GetClientRect(hwnd, &client)
        let width = client.right - client.left
        let height = client.bottom - client.top
        if needsLayout || layoutWidth != width { relayout(width: width) }

        // 背景与顶部按钮区
        let background = GetSysColorBrush(COLOR_WINDOW)
        _ = FillRect(dc, &client, background)
        let dividerY = headerHeight - 1
        var divider = RECT(left: 0, top: dividerY, right: width, bottom: dividerY + 1)
        _ = FillRect(dc, &divider, GetSysColorBrush(COLOR_BTNSHADOW))

        if entries.isEmpty {
            drawEmptyState(dc, width: width, height: height)
            return
        }

        let margin = Ui.scaled(16, dpi: Ui.dpi(hwnd))
        let saved = SaveDC(dc)
        _ = IntersectClipRect(dc, 0, headerHeight, width, height)
        for row in rows {
            let top = headerHeight + row.y - scrollY
            if top + row.height < headerHeight { continue }
            if top > height { break }
            switch row.kind {
            case .dateHeader:
                var rect = RECT(left: margin, top: top, right: width - margin,
                                bottom: top + row.height)
                Ui.draw(row.text, in: dc, rect: &rect, font: boldFont,
                        flags: UINT(DT_SINGLELINE | DT_NOPREFIX), color: Ui.rgb(90, 90, 90))
            case .residentName:
                var rect = RECT(left: margin, top: top, right: width - margin,
                                bottom: top + row.height)
                Ui.draw(row.text, in: dc, rect: &rect, font: boldFont,
                        flags: UINT(DT_SINGLELINE | DT_NOPREFIX), color: Ui.rgb(20, 20, 20))
            case .body:
                var rect = RECT(left: margin, top: top, right: width - margin,
                                bottom: top + row.height)
                Ui.draw(row.text, in: dc, rect: &rect, font: font,
                        flags: UINT(DT_WORDBREAK | DT_NOPREFIX), color: Ui.rgb(40, 40, 40))
            }
        }
        if saved != 0 { _ = RestoreDC(dc, saved) }
    }

    /// 空状态（对应 `ContentUnavailableView`）：读取完成后才显示，避免一闪而过。
    private func drawEmptyState(_ dc: HDC?, width: Int32, height: Int32) {
        guard loaded else { return }
        let dpi = Ui.dpi(hwnd)
        let margin = Ui.scaled(32, dpi: dpi)
        let title = "还没有日记"
        let description = "都都和嘟嘟过完一天后会写下日记，也可以点「写今天的日记」。"
        let titleHeight = Ui.measure(title, width: width - margin * 2, font: titleFont,
                                     flags: UINT(DT_SINGLELINE | DT_NOPREFIX))
        let descriptionHeight = Ui.measure(description, width: width - margin * 2, font: font,
                                           flags: UINT(DT_WORDBREAK | DT_NOPREFIX | DT_CENTER))
        let total = titleHeight + Ui.scaled(8, dpi: dpi) + descriptionHeight
        var top = headerHeight + (height - headerHeight - total) / 2

        var titleRect = RECT(left: margin, top: top, right: width - margin, bottom: top + titleHeight)
        Ui.draw(title, in: dc, rect: &titleRect, font: titleFont,
                flags: UINT(DT_SINGLELINE | DT_NOPREFIX | DT_CENTER), color: Ui.rgb(60, 60, 60))
        top += titleHeight + Ui.scaled(8, dpi: dpi)
        var descriptionRect = RECT(left: margin, top: top, right: width - margin,
                                   bottom: top + descriptionHeight)
        Ui.draw(description, in: dc, rect: &descriptionRect, font: font,
                flags: UINT(DT_WORDBREAK | DT_NOPREFIX | DT_CENTER), color: Ui.rgb(120, 120, 120))
    }
}
