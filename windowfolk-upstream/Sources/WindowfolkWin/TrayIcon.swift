import Foundation
import WindowfolkCore
import WinSDK

/// 系统托盘图标与右键菜单（对应 macOS 的 `StatusMenu`，Requirement 1.7、1.8、v2 17.1）。
///
/// 菜单从上到下依次为：「显示路面」开关、「日记」、「设置…」、「调试」子菜单、
/// 「打开存档目录」、「退出」。菜单每次弹出时重建，因此「触发心愿 ▸ 送花」的子项名字
/// 总是当前的下一位 Giver（对应 macOS 的 `menuNeedsUpdate`）。
/// 托盘回调消息走 `WM_APP + 1`，由 Overlay 的窗口过程转进来。
@MainActor
final class TrayIcon {
    /// 托盘回调消息号。
    static let callbackMessage = UINT(WM_APP) + 1
    private static let iconID: UINT = 1

    /// 菜单命令号。固定项与动态项（心愿、昼夜）分开编号。
    enum Command: UINT {
        case toggleSurfaces = 1
        case openSaveFolder = 2
        case quit = 3
        case diary = 10
        case settings = 11
        case debugSeek = 20
        case debugGiveFlower = 21
        case fastForward = 22
        case resetWorld = 23
        case unlockAllDecor = 24
        case dayNightAuto = 30
        case dayNightDay = 31
        case dayNightNight = 32
        case wishFlower = 40
        case wishChairA = 41
        case wishChairB = 42
        case wishLampA = 43
        case wishLampB = 44
        case wishVisitA = 45
        case wishVisitB = 46
        case wishChaseA = 47
        case wishChaseB = 48
    }

    private let hwnd: HWND
    private var added = false

    /// 「显示路面」开关变化时调用（勾选状态从 `showsSurfaces` 读取）。
    var onToggleSurfaces: (@MainActor () -> Void)?
    /// 选择「日记」时调用（v2 Requirement 13.12）。
    var onShowDiary: (@MainActor () -> Void)?
    /// 选择「设置…」时调用（v2 Requirement 11.2）。
    var onShowSettings: (@MainActor () -> Void)?
    /// 调试命令（Requirement 26.1、v2 17.1 至 17.5）。
    var onCommand: (@MainActor (Command) -> Void)?
    /// 选择「退出」时调用。
    var onQuit: (@MainActor () -> Void)?
    /// 下一次 Flower_Wish 的 Giver，用于「送花 ▸」子项标题（v2 Requirement 8.1）。
    var nextFlowerGiver: (@MainActor () -> ResidentID)?
    /// 「显示路面」的当前勾选状态。
    var showsSurfaces = false
    /// 「昼夜」的当前选中项（只在菜单里显示勾选，不参与 Core 状态）。
    var dayNight: DayNightOverride = .auto

    init(hwnd: HWND) {
        self.hwnd = hwnd
    }

    func install() {
        guard !added else { return }
        var data = NOTIFYICONDATAW()
        data.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
        data.hWnd = hwnd
        data.uID = Self.iconID
        data.uFlags = UINT(NIF_MESSAGE | NIF_ICON | NIF_TIP)
        data.uCallbackMessage = Self.callbackMessage
        data.hIcon = LoadIconW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))  // IDI_APPLICATION
        let tip = "Windowfolk"
        withUnsafeMutableBytes(of: &data.szTip) { buffer in
            let capacity = buffer.count / MemoryLayout<WCHAR>.size
            for (index, unit) in tip.utf16.prefix(capacity - 1).enumerated() {
                buffer.storeBytes(of: unit, toByteOffset: index * MemoryLayout<WCHAR>.size,
                                  as: WCHAR.self)
            }
        }
        added = Shell_NotifyIconW(DWORD(NIM_ADD), &data)
        // 结果写一行到 stderr：托盘加不上时（比如资源管理器没起来）会静默失败，
        // 没有这一行就只能靠肉眼在通知区里找图标。
        FileHandle.standardError.write(Data(
            ("tray: Shell_NotifyIconW(NIM_ADD) -> " + (added ? "ok" : "失败")
             + " hwnd=\(UInt(bitPattern: hwnd)) icon=\(UInt(bitPattern: data.hIcon ?? nil))\n").utf8))
    }

    func remove() {
        guard added else { return }
        var data = NOTIFYICONDATAW()
        data.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
        data.hWnd = hwnd
        data.uID = Self.iconID
        _ = Shell_NotifyIconW(DWORD(NIM_DELETE), &data)
        added = false
    }

    /// 处理托盘消息；返回 nil 表示交给 `DefWindowProcW`。
    func handle(_ message: UINT, _ wparam: WPARAM, _ lparam: LPARAM) -> LRESULT? {
        if message == UINT(WM_COMMAND) {
            // 菜单项通过 WM_COMMAND 回来（不用 TPM_RETURNCMD：Swift 里 BOOL 被映射成 Bool，拿不到命令号）。
            handleCommand(Command(rawValue: UINT(wparam & 0xFFFF)))
            return 0
        }
        guard message == Self.callbackMessage else { return nil }
        // 低字为鼠标消息。
        let mouse = UINT(lparam & 0xFFFF)
        if mouse == UINT(WM_RBUTTONUP) || mouse == UINT(WM_CONTEXTMENU) {
            showMenu()
        }
        return 0
    }

    // MARK: - 菜单

    private func appendItem(_ menu: HMENU?, _ command: Command, _ title: String,
                            flags: UINT = UINT(MF_STRING), checked: Bool = false) {
        var itemFlags = flags
        if checked { itemFlags |= UINT(MF_CHECKED) }
        Ui.withWide(title) { titlePointer in
            AppendMenuW(menu, itemFlags, UINT_PTR(command.rawValue), titlePointer)
        }
    }

    private func appendSubmenu(_ menu: HMENU?, title: String) -> HMENU? {
        guard let submenu = CreatePopupMenu() else { return nil }
        Ui.withWide(title) { titlePointer in
            AppendMenuW(menu, UINT(MF_POPUP), UINT_PTR(UInt(bitPattern: submenu)), titlePointer)
        }
        return submenu
    }

    private func appendSeparator(_ menu: HMENU?) {
        _ = AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil)
    }

    private func showMenu() {
        guard let menu = CreatePopupMenu() else { return }
        defer { DestroyMenu(menu) }
        appendItem(menu, .toggleSurfaces, "显示路面", checked: showsSurfaces)
        appendItem(menu, .diary, "日记")
        appendItem(menu, .settings, "设置…")
        appendDebugMenu(menu)
        appendSeparator(menu)
        appendItem(menu, .openSaveFolder, "打开存档目录")
        appendItem(menu, .quit, "退出")

        // 托盘菜单必须在窗口是前台时才能正确消失；先临时置前，用完补一条空消息。
        var point = POINT()
        GetCursorPos(&point)
        _ = SetForegroundWindow(hwnd)
        // 菜单项以 WM_COMMAND 发回本窗口。
        _ = TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON), point.x, point.y, 0, hwnd, nil)
        _ = PostMessageW(hwnd, UINT(WM_NULL), 0, 0)
    }

    /// 调试子菜单：按 macOS 的顺序排列，任意 Wish_State / Story_Stage 下都可选（v2 Requirement 17.1）。
    private func appendDebugMenu(_ menu: HMENU?) {
        guard let debug = appendSubmenu(menu, title: "调试") else { return }
        // 子菜单随父菜单一起销毁：DestroyMenu(menu) 会一并销毁挂上的子菜单。
        appendItem(debug, .debugSeek, "让都都去找嘟嘟")
        appendItem(debug, .debugGiveFlower, "给都都一个花盆")
        appendItem(debug, .fastForward, "快进")
        appendItem(debug, .resetWorld, "重置世界")
        appendWishMenu(debug)
        appendDayNightMenu(debug)
        appendItem(debug, .unlockAllDecor, "解锁全部物件")
    }

    private func appendWishMenu(_ menu: HMENU?) {
        guard let wish = appendSubmenu(menu, title: "触发心愿") else { return }
        if let flower = appendSubmenu(wish, title: "送花") {
            let giver = nextFlowerGiver?() ?? .a
            appendItem(flower, .wishFlower, ResidentName(giver).rawValue)
        }
        let items: [(String, Command, Command)] = [
            ("椅子", .wishChairA, .wishChairB),
            ("台灯", .wishLampA, .wishLampB),
            ("去看看", .wishVisitA, .wishVisitB),
            ("追逐", .wishChaseA, .wishChaseB),
        ]
        for (title, commandA, commandB) in items {
            guard let sub = appendSubmenu(wish, title: title) else { continue }
            appendItem(sub, commandA, ResidentName(.a).rawValue)
            appendItem(sub, commandB, ResidentName(.b).rawValue)
        }
    }

    private func appendDayNightMenu(_ menu: HMENU?) {
        guard let sub = appendSubmenu(menu, title: "昼夜") else { return }
        appendItem(sub, .dayNightAuto, "自动", checked: dayNight == .auto)
        appendItem(sub, .dayNightDay, "白天", checked: dayNight == .day)
        appendItem(sub, .dayNightNight, "夜晚", checked: dayNight == .night)
    }

    // MARK: - 命令

    private func handleCommand(_ command: Command?) {
        guard let command else { return }
        switch command {
        case .toggleSurfaces:
            showsSurfaces.toggle()
            onToggleSurfaces?()
        case .openSaveFolder:
            revealSaveFolder()
        case .diary:
            onShowDiary?()
        case .settings:
            onShowSettings?()
        case .dayNightAuto:
            dayNight = .auto
            onCommand?(command)
        case .dayNightDay:
            dayNight = .day
            onCommand?(command)
        case .dayNightNight:
            dayNight = .night
            onCommand?(command)
        case .quit:
            onQuit?()
        default:
            onCommand?(command)
        }
    }

    /// 在资源管理器里打开存档目录（不存在时先创建）。
    private func revealSaveFolder() {
        let directory = SaveLocation.directory
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "C:/Windows/explorer.exe")
        task.arguments = [directory]
        try? task.run()
    }
}
