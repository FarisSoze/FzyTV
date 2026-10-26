import Foundation

/// Technical details of the stream being played.
struct StreamStats: Equatable {
    var videoCodec = "—"
    var resolution = "—"
    var nominalFPS = "—"
    var measuredFPS = "—"
    var bitrate = "—"
    var audioCodec = "—"
    var audioDetail = "—"
    var dropped = 0
    var buffering = false
    var scanType = "—"
    var width = 0
    var height = 0
    var fps: Double = 0
    var codecShort = ""
}

enum Codec {
    static func fourCC(_ v: UInt32) -> String {
        let bytes = [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    static func name(_ v: UInt32) -> String {
        let c = fourCC(v)
        switch c.lowercased() {
        case "h264", "avc1", "x264": return "H.264 (AVC)"
        case "hevc", "h265", "hvc1", "hev1": return "H.265 (HEVC)"
        case "mpgv", "mp2v", "mpg2": return "MPEG-2"
        case "mp4v", "fmp4": return "MPEG-4"
        case "av01": return "AV1"
        case "vp90", "vp09": return "VP9"
        case "vp80": return "VP8"
        case "mp4a", "aac": return "AAC"
        case "a52", "ac-3", "ac3": return "AC-3 (Dolby Digital)"
        case "eac3": return "E-AC-3 (Dolby Digital+)"
        case "mpga", "mp3", "mp2a": return "MPEG Audio (MP2/MP3)"
        case "opus": return "Opus"
        case "dts": return "DTS"
        case "flac": return "FLAC"
        case "": return "—"
        default: return c.uppercased()
        }
    }

    static func label(height h: Int) -> String {
        switch h {
        case 2000...: return "4K"
        case 1400...: return "1440p"
        case 1000...: return "1080p"
        case 700...: return "720p"
        case 540...: return "576p"
        default: return "SD"
        }
    }

    static func channels(_ n: Int) -> String {
        switch n {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(n) ch"
        }
    }
}
