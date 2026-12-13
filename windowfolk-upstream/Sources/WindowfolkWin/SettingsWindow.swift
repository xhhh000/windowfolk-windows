import Foundation
import WindowfolkCore
import WinSDK

/// Settings_Window（对应 macOS 的 `SettingsWindowController` + `SettingsView`，
/// Requirement 11.2、11.5–11.9）。
///
/// 三个输入框各自保存一份草稿的原因与 macOS 版相同：先在草稿上截断再交给模型，
/// 保证屏幕上的文字不超过上限。开关、提示文案与「打开前确认」的流程全部来自 Core 的
/// `LLMSettingsModel` / `LLMSettingsText`，这里只负责画出来。
///
/// 窗口只创建一次：已打开时 `show()` 把它移到最前；关闭时隐藏并 `flush()` 尚未保存的修改。
@MainActor
final class SettingsWindow {
    private let model: LLMSettingsModel
    private(set) var hwnd: HWND?

    private var font: HFONT?
    private var smallFont: HFONT?
    private var boldFont: HFONT?
    private var endpointEdit: HWND?
    private var endpointHint: HWND?
    private var modelEdit: HWND?
    private var apiKeyEdit: HWND?
    private var apiKeyHint: HWND?
    private var diaryToggle: HWND?
    private var thoughtsToggle: HWND?
    private var pendingHint: HWND?
    /// 正在按模型刷新控件；此时收到的 `EN_CHANGE` 不再回写模型。
    private var isRefreshing = false

    private enum Control: Int {
        case endpointEdit = 101
        case endpointHint = 102
        case modelEdit = 103
        case apiKeyEdit = 104
        case apiKeyHint = 105
        case diaryToggle = 106
        case thoughtsToggle = 107
        case pendingHint = 108
    }

    private static let className = "WindowfolkSettings"
    private static var classRegistered = false
    private static var instances: [UInt64: SettingsWindow] = [:]

    init(model: LLMSettingsModel) {
        self.model = model
    }

    // MARK: - 显示

    /// 打开设置窗口；已打开时移到最前。窗口不复用不复建。
    func show() {
        if hwnd == nil {
            guard create() else { return }
        }
        refresh()
        guard let hwnd else { return }
        ShowWindow(hwnd, SW_SHOW)
        SetForegroundWindow(hwnd)
    }

    private var isVisible: Bool {
        guard let hwnd else { return false }
        return IsWindowVisible(hwnd)
    }

    // MARK: - 创建

    private func create() -> Bool {
        Self.registerClassIfNeeded()
        let dpi = Ui.dpi(nil)
        let clientWidth = Ui.scaled(460, dpi: dpi)
        let clientHeight = Ui.scaled(358, dpi: dpi)
        var frame = RECT(left: 0, top: 0, right: clientWidth, bottom: clientHeight)
        _ = AdjustWindowRectEx(&frame, DWORD(WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX), false, 0)
        let width = frame.right - frame.left
        let height = frame.bottom - frame.top

        guard let handle = Ui.withWide(Self.className, { name in
            Ui.withWide("设置") { title in
                CreateWindowExW(0, name, title, DWORD(WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX),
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
        smallFont = Ui.makeFont(points: 9, dpi: dpiNow)
        boldFont = Ui.makeFont(points: 11, dpi: dpiNow, bold: true)

        buildControls(handle, dpi: dpiNow)
        bringToCenter(handle)
        return true
    }

    private func buildControls(_ parent: HWND, dpi: UINT) {
        func place(_ id: Int, _ style: Int32, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32,
                   _ className: String) -> HWND? {
            let control = Ui.control(className, style: style, parent: parent, id: id,
                                     x: Ui.scaled(x, dpi: dpi), y: Ui.scaled(y, dpi: dpi),
                                     width: Ui.scaled(w, dpi: dpi), height: Ui.scaled(h, dpi: dpi))
            Ui.setFont(font, of: control)
            return control
        }

        let label = Int32(WS_CHILD | WS_VISIBLE)
        let multi = Int32(WS_CHILD | WS_VISIBLE | SS_LEFT)

        func addLabel(_ text: String, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32,
                      bold: Bool = false) {
            guard let control = place(0, label, x, y, w, h, "STATIC") else { return }
            if bold { Ui.setFont(self.boldFont, of: control) }
            Ui.setText(text, of: control)
        }

        addLabel("LLM 服务", 16, 12, 200, 20, bold: true)

        addLabel("服务地址", 16, 40, 200, 18)
        endpointEdit = place(Control.endpointEdit.rawValue,
                             Int32(WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL | WS_BORDER),
                             16, 58, 428, 24, "EDIT")
        endpointHint = place(Control.endpointHint.rawValue, multi, 16, 86, 428, 32, "STATIC")
        Ui.setFont(smallFont, of: endpointHint)

        addLabel("模型名", 16, 122, 200, 18)
        modelEdit = place(Control.modelEdit.rawValue,
                          Int32(WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL | WS_BORDER),
                          16, 140, 428, 24, "EDIT")

        addLabel("API Key", 16, 172, 200, 18)
        apiKeyEdit = place(Control.apiKeyEdit.rawValue,
                           Int32(WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL
                                 | ES_PASSWORD | WS_BORDER),
                           16, 190, 428, 24, "EDIT")
        apiKeyHint = place(Control.apiKeyHint.rawValue, multi, 16, 218, 428, 32, "STATIC")
        Ui.setFont(smallFont, of: apiKeyHint)

        _ = place(0, Int32(WS_CHILD | WS_VISIBLE | SS_ETCHEDHORZ), 16, 254, 428, 2, "STATIC")

        diaryToggle = place(Control.diaryToggle.rawValue,
                            Int32(WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_AUTOCHECKBOX),
                            16, 264, 428, 22, "BUTTON")
        Ui.setText(LLMSettingsText.toggleTitle(.diary), of: diaryToggle)
        thoughtsToggle = place(Control.thoughtsToggle.rawValue,
                               Int32(WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_AUTOCHECKBOX),
                               16, 288, 428, 22, "BUTTON")
        Ui.setText(LLMSettingsText.toggleTitle(.thoughts), of: thoughtsToggle)

        pendingHint = place(Control.pendingHint.rawValue, multi, 16, 314, 428, 32, "STATIC")
        Ui.setFont(smallFont, of: pendingHint)
    }

    private func bringToCenter(_ hwnd: HWND) {
        var frame = RECT()
        guard GetWindowRect(hwnd, &frame) else { return }
        let width = frame.right - frame.left
        let height = frame.bottom - frame.top
        let screenWidth = GetSystemMetrics(SM_CXSCREEN)
        let screenHeight = GetSystemMetrics(SM_CYSCREEN)
        let x = max((screenWidth - width) / 2, 0)
        let y = max((screenHeight - height) / 2, 0)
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
            guard let window = SettingsWindow.instances[key] else {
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
            handleCommand(id: id, code: code)
            return 0
        case UINT(WM_CTLCOLORSTATIC), UINT(WM_CTLCOLORBTN):
            // 窗口底色是白色，标签/勾选框默认会用对话框灰，这里统一成白底；
            // 三处提示文字用次要色（对应 SwiftUI 的 `.secondary`）。
            let control = HWND(bitPattern: UInt(bitPattern: Int(lparam)))
            let hint = control == endpointHint || control == apiKeyHint || control == pendingHint
            if let dc = HDC(bitPattern: UInt(wparam)) {
                _ = SetTextColor(dc, GetSysColor(hint ? COLOR_GRAYTEXT : COLOR_WINDOWTEXT))
                _ = SetBkMode(dc, TRANSPARENT)
            }
            if let brush = GetSysColorBrush(COLOR_WINDOW) {
                return LRESULT(UInt64(UInt(bitPattern: brush)))
            }
            return DefWindowProcW(hwnd, message, wparam, lparam)
        case UINT(WM_CLOSE):
            // 关闭时立即写入尚未保存的修改，窗口保留供下次复用。
            model.flush()
            if let hwnd { ShowWindow(hwnd, SW_HIDE) }
            return 0
        case UINT(WM_ERASEBKGND):
            // 背景用窗口色填满：截图（WM_PRINT）与正常重绘走同一条路径。
            if let dc = HDC(bitPattern: UInt(wparam)) {
                var client = RECT()
                if GetClientRect(hwnd, &client) {
                    _ = FillRect(dc, &client, GetSysColorBrush(COLOR_WINDOW))
                }
            }
            return 1
        default:
            return DefWindowProcW(hwnd, message, wparam, lparam)
        }
    }

    private func handleCommand(id: Int, code: UINT) {
        guard let control = Control(rawValue: id) else { return }
        switch control {
        case .endpointEdit, .modelEdit, .apiKeyEdit:
            guard code == UINT(EN_CHANGE), !isRefreshing else { return }
            applyEdit(control)
        case .diaryToggle:
            guard code == UINT(BN_CLICKED) else { return }
            toggle(.diary)
        case .thoughtsToggle:
            guard code == UINT(BN_CLICKED) else { return }
            toggle(.thoughts)
        case .endpointHint, .apiKeyHint, .pendingHint:
            break
        }
    }

    private func applyEdit(_ control: Control) {
        switch control {
        case .endpointEdit:
            let raw = Ui.text(of: endpointEdit)
            let value = LLMSettingsLimits.truncate(raw, to: LLMSettingsLimits.endpoint)
            if value != raw {
                Ui.setText(value, of: endpointEdit)
                moveCaretToEnd(endpointEdit)
            }
            model.setEndpoint(value)
        case .modelEdit:
            let raw = Ui.text(of: modelEdit)
            let value = LLMSettingsLimits.truncate(raw, to: LLMSettingsLimits.model)
            if value != raw {
                Ui.setText(value, of: modelEdit)
                moveCaretToEnd(modelEdit)
            }
            model.setModel(value)
        case .apiKeyEdit:
            let raw = Ui.text(of: apiKeyEdit)
            let value = LLMSettingsLimits.truncate(raw, to: LLMSettingsLimits.apiKey)
            if value != raw {
                Ui.setText(value, of: apiKeyEdit)
                moveCaretToEnd(apiKeyEdit)
            }
            model.setAPIKey(value)
        default:
            break
        }
        refresh()
    }

    /// 把光标移到文本末尾（截断后光标会停在末尾）。
    private func moveCaretToEnd(_ hwnd: HWND?) {
        let end = WPARAM(UInt.max)
        _ = SendMessageW(hwnd, UINT(EM_SETSEL), end, LPARAM(Int(bitPattern: UInt(UInt.max))))
    }

    private func toggle(_ toggle: LLMToggle) {
        let on = Ui.isChecked(toggle == .diary ? diaryToggle : thoughtsToggle)
        model.requestToggle(toggle, on: on)
        if let pending = model.pendingDisclosure {
            promptDisclosure(pending)
        }
        refresh()
    }

    /// 「打开前请确认」：确认后打开开关，取消（含对话框被关闭）时保持关闭（Requirement 11.7、11.8）。
    private func promptDisclosure(_ toggle: LLMToggle) {
        let title = LLMSettingsText.disclosureTitle(toggle)
        let message = LLMSettingsText.disclosureMessage
        let result = Ui.withWide(message) { body in
            Ui.withWide(title) { caption in
                MessageBoxW(hwnd, body, caption, UINT(MB_OKCANCEL | MB_ICONWARNING))
            }
        }
        if result == IDOK {
            model.confirmDisclosure()
        } else {
            model.cancelDisclosure()
        }
    }

    // MARK: - 刷新

    /// 按模型状态更新三个输入框、两个开关与提示（对应 `SettingsView` 的 body）。
    private func refresh() {
        isRefreshing = true
        defer { isRefreshing = false }

        let issues = model.issues
        setTextIfNeeded(model.settings.endpoint, of: endpointEdit)
        setTextIfNeeded(model.settings.model, of: modelEdit)
        setTextIfNeeded(model.apiKey, of: apiKeyEdit)

        Ui.setText(issues.contains(.invalidEndpoint) ? LLMSettingsText.invalidEndpoint : "",
                   of: endpointHint)
        Ui.setText(issues.contains(.keychainFailure) ? LLMSettingsText.keychainFailure : "",
                   of: apiKeyHint)
        Ui.setText(LLMSettingsText.pendingHint(issues) ?? "", of: pendingHint)

        Ui.setChecked(model.isOn(.diary), of: diaryToggle)
        Ui.setChecked(model.isOn(.thoughts), of: thoughtsToggle)
        let canEnable = model.canEnable
        EnableWindow(diaryToggle, canEnable)
        EnableWindow(thoughtsToggle, canEnable)

        if let hwnd { _ = InvalidateRect(hwnd, nil, true) }
    }

    /// 自检用：把窗口（含子控件）导出成 BMP（不需要窗口可见）。
    func snapshot(to path: String) -> Bool {
        if hwnd == nil { guard create() else { return false } }
        guard let hwnd else { return false }
        refresh()
        var client = RECT()
        guard GetClientRect(hwnd, &client) else { return false }
        return Ui.snapshot(of: hwnd, width: Int(client.right - client.left),
                           height: Int(client.bottom - client.top), to: path)
    }

    private func setTextIfNeeded(_ value: String, of hwnd: HWND?) {
        guard let hwnd else { return }
        if Ui.text(of: hwnd) != value { Ui.setText(value, of: hwnd) }
    }
}
