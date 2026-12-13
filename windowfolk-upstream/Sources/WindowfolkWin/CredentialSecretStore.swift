import Foundation
import WindowfolkCore
import WinSDK

/// 把 API Key 存在 Windows 凭据管理器（Credential Manager）里的 `SecretStore`
/// ——对应 macOS 版的 `KeychainSecretStore`（Requirement 11.3、11.9）。
///
/// 通用凭据（`CRED_TYPE_GENERIC`），以 target `Windowfolk/llm-api-key` 唯一定位，
/// 用户名固定为 `Windowfolk`，与 macOS 的 service + account 一一对应。
/// 任何非成功状态都返回 `.failure`，不改存到别处；不写日志、不打印 Key。
final class CredentialSecretStore: SecretStore, @unchecked Sendable {
    static let target = "Windowfolk/llm-api-key"
    static let userName = "Windowfolk"

    /// `ERROR_NOT_FOUND`：没有这一项。
    private static let errorNotFound: DWORD = 1168
    /// `ERROR_INVALID_DATA`：存的内容不是合法 UTF-8。
    private static let errorInvalidData: DWORD = 13

    func readAPIKey() -> Result<String?, SecretStoreError> {
        var credential: PCREDENTIALW?
        let name = Win32.wide(Self.target)
        let found = name.withUnsafeBufferPointer { buffer in
            CredReadW(buffer.baseAddress, DWORD(CRED_TYPE_GENERIC), 0, &credential)
        }
        guard found else {
            let status = GetLastError()
            return status == Self.errorNotFound
                ? .success(nil) : .failure(.operationFailed(status: Int32(bitPattern: status)))
        }
        guard let credential else { return .success(nil) }
        defer { CredFree(UnsafeMutableRawPointer(credential)) }

        let size = Int(credential.pointee.CredentialBlobSize)
        guard size > 0, let blob = credential.pointee.CredentialBlob else { return .success(nil) }
        let data = Data(bytes: blob, count: size)
        guard let key = String(data: data, encoding: .utf8) else {
            return .failure(.operationFailed(status: Int32(bitPattern: Self.errorInvalidData)))
        }
        return .success(key.isEmpty ? nil : key)
    }

    /// nil 或空串删除该项；否则写入（已存在时覆盖）。失败时旧值保持不变。
    func writeAPIKey(_ key: String?) -> Result<Void, SecretStoreError> {
        guard let key, !key.isEmpty else { return deleteStored() }
        var target = Win32.wide(Self.target)
        var user = Win32.wide(Self.userName)
        var blob = Array(key.utf8)
        return target.withUnsafeMutableBufferPointer { targetBuffer -> Result<Void, SecretStoreError> in
            user.withUnsafeMutableBufferPointer { userBuffer -> Result<Void, SecretStoreError> in
                blob.withUnsafeMutableBufferPointer { blobBuffer -> Result<Void, SecretStoreError> in
                    var credential = CREDENTIALW()
                    credential.Type = DWORD(CRED_TYPE_GENERIC)
                    credential.TargetName = targetBuffer.baseAddress
                    credential.UserName = userBuffer.baseAddress
                    credential.CredentialBlobSize = DWORD(blobBuffer.count)
                    credential.CredentialBlob = blobBuffer.baseAddress
                    credential.Persist = DWORD(CRED_PERSIST_LOCAL_MACHINE)
                    guard CredWriteW(&credential, 0) else {
                        let status = GetLastError()
                        return .failure(.operationFailed(status: Int32(bitPattern: status)))
                    }
                    return .success(())
                }
            }
        }
    }

    private func deleteStored() -> Result<Void, SecretStoreError> {
        let name = Win32.wide(Self.target)
        let deleted = name.withUnsafeBufferPointer { buffer in
            CredDeleteW(buffer.baseAddress, DWORD(CRED_TYPE_GENERIC), 0)
        }
        guard !deleted else { return .success(()) }
        let status = GetLastError()
        return status == Self.errorNotFound
            ? .success(()) : .failure(.operationFailed(status: Int32(bitPattern: status)))
    }
}
