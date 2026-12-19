import Foundation
import CryptoKit

/// Request signatures for the JM app API. The secret and version come from user configuration.
struct JMSigner: Sendable {
    let secret: String
    let version: String

    struct Signature: Sendable, Equatable {
        var ts: String
        var token: String
        var tokenParam: String
    }

    /// Signature for ordinary API requests (millisecond timestamp).
    func request(at date: Date = Date()) -> Signature {
        let ts = String(Int64(date.timeIntervalSince1970 * 1000))
        return Signature(ts: ts, token: md5Hex(ts + version), tokenParam: "\(ts),\(version)")
    }

    /// Signature for the `/setting` request (second timestamp).
    func setting(at date: Date = Date()) -> Signature {
        let ts = String(Int64(date.timeIntervalSince1970))
        return Signature(ts: ts, token: md5Hex(ts + secret), tokenParam: "\(ts),\(version)")
    }

    /// AES key for a response signed with `ts`.
    func responseKey(ts: String, seed: String? = nil) -> String {
        md5Hex(ts + (seed ?? secret))
    }
}

func md5Hex(_ string: String) -> String {
    Insecure.MD5.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
}
