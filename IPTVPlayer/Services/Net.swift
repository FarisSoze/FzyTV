import Foundation

enum NetError: LocalizedError {
    case badURL, http(Int), parse, auth

    var errorDescription: String? {
        switch self {
        case .badURL: return "الرابط غير صحيح"
        case .http(let c): return "السيرفر رد بخطأ (\(c))"
        case .parse: return "ما قدرت أقرأ رد السيرفر"
        case .auth: return "اسم المستخدم أو كلمة السر غلط، أو الاشتراك منتهي"
        }
    }
}

enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 25
        c.timeoutIntervalForResource = 180
        c.httpMaximumConnectionsPerHost = 6
        c.httpAdditionalHeaders = ["User-Agent": "IPTVPlayer/1.0 (AppleTV)"]
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    static func data(_ url: URL) async throws -> Data {
        let (data, resp) = try await session.data(from: url)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw NetError.http(h.statusCode) }
        return data
    }

    static func json(_ url: URL) async throws -> Any {
        let d = try await data(url)
        guard let obj = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) else { throw NetError.parse }
        return obj
    }
}

/// Xtream fields come back as strings or numbers depending on the panel.
extension Dictionary where Key == String, Value == Any {
    func s(_ k: String) -> String? {
        switch self[k] {
        case let v as String: return v.isEmpty ? nil : v
        case let v as NSNumber: return v.stringValue
        default: return nil
        }
    }
    func i(_ k: String) -> Int? {
        switch self[k] {
        case let v as NSNumber: return v.intValue
        case let v as String: return Int(v)
        default: return nil
        }
    }
}
