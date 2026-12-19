import Foundation
import FrameCore
import FrameNetwork

/// Decodes the `{"code": 200, "data": ..., "errorMsg": ...}` envelope of JM responses.
/// `data` is either plain JSON or an AES-encrypted Base64 string.
enum JMEnvelope {
    /// Returns the JSON bytes of `data`.
    /// - Parameter keys: AES keys to try, in order, when `data` is encrypted.
    static func decode(_ body: Data, keys: [String]) throws -> Data {
        let envelope = try JSON(data: body)
        guard envelope.isObject else { throw SourceError.parsing("响应格式不对") }
        let code = envelope["code"].int
        guard code == 200 else {
            let message = envelope["errorMsg"].optionalString ?? "接口错误 \(code)"
            if code == 401 { throw SourceError.needsLogin }
            throw SourceError.site(message)
        }
        let data = envelope["data"]
        guard !data.isNull else { throw SourceError.parsing("响应缺少 data") }
        if let encrypted = data.raw as? String {
            var lastError: any Error = SourceError.parsing("无法解密响应")
            for key in keys {
                do {
                    let plain = try JMCipher.decrypt(base64: encrypted, key: key)
                    _ = try JSON(data: plain)
                    return plain
                } catch {
                    lastError = error
                }
            }
            throw lastError
        }
        return try JSONSerialization.data(withJSONObject: data.raw!, options: [.fragmentsAllowed])
    }

    /// Error to throw for a non-2xx HTTP response: transient statuses stay `HTTPStatusError`
    /// (so mirrors fail over); others carry the site's message when there is one.
    static func httpError(status: Int, body: Data) -> any Error {
        let error = HTTPStatusError(status: status, body: body)
        if error.isTransient { return error }
        if status == 401 { return SourceError.needsLogin }
        if let message = (try? JSON(data: body))?["errorMsg"].optionalString { return SourceError.site(message) }
        return error.sourceError
    }
}
