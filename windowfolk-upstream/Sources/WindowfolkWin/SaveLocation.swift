import Foundation
import WindowfolkCore

/// 存档目录：与 macOS 版同名字段，落在 `%APPDATA%\Windowfolk\world.json`。
///
/// 优先用 `FileSaveStore.defaultDirectory()`（`applicationSupportDirectory`）；
/// 若该目录在 Windows 上解析不出来，退回 `%APPDATA%`。
enum SaveLocation {
    static var directory: String {
        if let url = FileSaveStore.defaultDirectory() { return url.path }
        let base = ProcessInfo.processInfo.environment["APPDATA"] ?? NSHomeDirectory()
        return (base as NSString).appendingPathComponent("Windowfolk")
    }
}
