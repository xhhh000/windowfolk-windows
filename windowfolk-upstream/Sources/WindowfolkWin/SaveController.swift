import Foundation
import WindowfolkCore

/// 应用层的存档控制（对应 macOS 的 `SaveController`）。
///
/// - 启动时读 `world.json`：不存在则首次开局，解析失败或版本不符时由 `FileSaveStore` 备份后重新开局。
/// - 运行中每满 Autosave_Interval 写一次；存档是 KB 级，同步写入即可，不必另开队列。
/// - 退出时同步写入（Requirement 1.9、22.1）。
@MainActor
final class SaveController {
    private let store: FileSaveStore
    private let interval: Double
    private var lastAttemptAt: Date
    private(set) var lastSaveAt: Date?

    init(store: FileSaveStore, interval: Double, now: Date = Date()) {
        self.store = store
        self.interval = interval
        self.lastAttemptAt = now
    }

    /// 默认写到 `%APPDATA%\Windowfolk\world.json`（见 `SaveLocation`）。
    static func makeDefault(interval: Double) -> SaveController {
        SaveController(store: FileSaveStore(directory: URL(fileURLWithPath: SaveLocation.directory,
                                                          isDirectory: true)),
                       interval: interval)
    }

    /// 启动时读取存档；返回 nil 表示按首次开局处理。
    func loadAtLaunch(now: Date = Date()) -> SaveFile? {
        switch store.loadSave(now: now) {
        case let .loaded(save): return save
        case .missing, .corrupt: return nil
        }
    }

    /// 每帧调用：满 Autosave_Interval 时写一次。
    func autosaveIfDue(now: Date, makeSave: () -> SaveFile) {
        guard now.timeIntervalSince(lastAttemptAt) >= interval else { return }
        lastAttemptAt = now
        if store.save(makeSave()) { lastSaveAt = now }
    }

    /// 退出时同步保存；失败时原文件不变。
    @discardableResult
    func saveNow(_ save: SaveFile, now: Date = Date()) -> Bool {
        lastAttemptAt = now
        let ok = store.save(save)
        if ok { lastSaveAt = now }
        return ok
    }
}
