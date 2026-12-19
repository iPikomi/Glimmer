import Foundation
import CommonCrypto
import FrameCore

/// AES-256-ECB with PKCS#7 padding, as used by JM responses. The key is a 32-character
/// MD5 hex string used as raw bytes.
enum JMCipher {
    static func decrypt(base64 text: String, key: String) throws -> Data {
        let cleaned = text.filter { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "/" || $0 == "=" }
        guard let data = Data(base64Encoded: cleaned) else { throw SourceError.parsing("响应不是有效的 Base64") }
        return try crypt(CCOperation(kCCDecrypt), data, key: key)
    }

    static func decryptString(base64 text: String, key: String) throws -> String {
        guard let string = String(data: try decrypt(base64: text, key: key), encoding: .utf8) else {
            throw SourceError.parsing("解密结果不是 UTF-8")
        }
        return string
    }

    static func encrypt(_ data: Data, key: String) throws -> String {
        try crypt(CCOperation(kCCEncrypt), data, key: key).base64EncodedString()
    }

    private static func crypt(_ operation: CCOperation, _ input: Data, key: String) throws -> Data {
        let keyData = Data(key.utf8)
        guard keyData.count == kCCKeySizeAES256 else { throw SourceError.parsing("AES 密钥长度错误") }
        var output = Data(count: input.count + kCCBlockSizeAES128)
        let capacity = output.count
        var moved = 0
        let status = output.withUnsafeMutableBytes { out in
            input.withUnsafeBytes { inp in
                keyData.withUnsafeBytes { k in
                    CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                            k.baseAddress, keyData.count, nil,
                            inp.baseAddress, input.count, out.baseAddress, capacity, &moved)
                }
            }
        }
        guard status == kCCSuccess else { throw SourceError.parsing("解密失败（\(status)）") }
        return output.prefix(moved)
    }
}
