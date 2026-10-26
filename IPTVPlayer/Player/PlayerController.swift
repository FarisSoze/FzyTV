import UIKit
import TVVLCKit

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

/// Wraps VLC: plays a URL into a view, reports time/state, and measures the stream.
final class PlayerController: NSObject, ObservableObject {
    let player = VLCMediaPlayer()
    let view: UIView = {
        let v = UIView()
        v.backgroundColor = .black
        return v
    }()

    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = true
    @Published private(set) var failed = false
    @Published private(set) var time: Double = 0
    @Published private(set) var length: Double = 0
    @Published private(set) var stats = StreamStats()

    private var poll: Timer?
    private var pendingSeek: Double = 0
    private var lastDisplayed = 0
    private var lastStatsAt = Date()
    private var openedAt = Date()

    override init() {
        super.init()
        player.drawable = view
    }

    deinit { poll?.invalidate() }

    func play(_ urlString: String, startAt: Double = 0, live: Bool) {
        guard let url = URL(string: urlString) else { failed = true; return }
        player.stop()
        let media = VLCMedia(url: url)
        let ms = AppStore.shared.settings.bufferMs
        media.addOption(":network-caching=\(ms)")
        media.addOption(":live-caching=\(ms)")
        media.addOption(":http-reconnect")
        media.addOption(":clock-jitter=0")
        media.addOption(":clock-synchro=0")
        if live { media.addOption(":deinterlace=-1"); media.addOption(":deinterlace-mode=blend") }   // auto: only for interlaced TV
        player.media = media
        pendingSeek = startAt > 5 ? startAt : 0
        failed = false
        isLoading = true
        time = 0; length = 0
        stats = StreamStats()
        lastDisplayed = 0
        openedAt = Date()
        player.play()
        startPolling()
    }

    func stop() {
        poll?.invalidate(); poll = nil
        player.stop()
        isPlaying = false
    }

    func togglePause() {
        if player.isPlaying { player.pause() } else { player.play() }
    }

    func seek(by seconds: Double) {
        guard player.isSeekable else { return }
        let target = max(0, min(length > 0 ? length - 2 : .greatestFiniteMagnitude, time + seconds))
        player.time = VLCTime(int: Int32(target * 1000))
        time = target
    }

    func seek(to fraction: Double) {
        guard player.isSeekable, length > 0 else { return }
        player.position = Float(max(0, min(0.99, fraction)))
    }

    // MARK: Audio / subtitle tracks
    struct Track: Identifiable, Hashable { let id: Int32; let name: String }
    var audioTracks: [Track] { tracks(player.audioTrackIndexes, player.audioTrackNames) }
    var subtitleTracks: [Track] { tracks(player.videoSubTitlesIndexes, player.videoSubTitlesNames) }
    var currentAudio: Int32 { player.currentAudioTrackIndex }
    var currentSubtitle: Int32 { player.currentVideoSubTitleIndex }
    func setAudio(_ i: Int32) { player.currentAudioTrackIndex = i }
    func setSubtitle(_ i: Int32) { player.currentVideoSubTitleIndex = i }

    private func tracks(_ idx: [Any]?, _ names: [Any]?) -> [Track] {
        let ids = (idx ?? []).compactMap { ($0 as? NSNumber)?.int32Value }
        let ns = (names ?? []).map { "\($0)" }
        return zip(ids, ns).map { Track(id: $0, name: $1) }
    }

    // MARK: Polling (state, time and stream measurements)
    private func startPolling() {
        poll?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        poll = t
    }

    private var tickCount = 0
    private func tick() {
        tickCount += 1
        let st = player.state
        let playing = player.isPlaying
        if playing != isPlaying { isPlaying = playing }
        let loading: Bool
        switch st {
        case .opening, .buffering: loading = !playing
        case .error, .ended, .stopped: loading = !playing && Date().timeIntervalSince(openedAt) < 3
        default: loading = false
        }
        if loading != isLoading { isLoading = loading }
        if st == .error, !failed { failed = true }

        let t = Double(player.time.intValue) / 1000
        if abs(t - time) > 0.4 { time = max(0, t) }
        if let m = player.media {
            let l = Double(m.length.intValue) / 1000
            if l > 0, abs(l - length) > 1 { length = l }
        }
        if pendingSeek > 0, playing, player.isSeekable {
            player.time = VLCTime(int: Int32(pendingSeek * 1000))
            pendingSeek = 0
        }
        if tickCount % 2 == 0 { measure() }
    }

    private func measure() {
        guard let media = player.media else { return }
        var s = stats
        for any in media.tracksInformation {
            guard let t = any as? [String: Any], let type = t[VLCMediaTracksInformationType] as? String else { continue }
            let fourcc = (t[VLCMediaTracksInformationCodec] as? NSNumber)?.uint32Value ?? 0
            if type == VLCMediaTracksInformationTypeVideo {
                s.videoCodec = Codec.name(fourcc)
                let w = (t[VLCMediaTracksInformationVideoWidth] as? NSNumber)?.intValue ?? 0
                let h = (t[VLCMediaTracksInformationVideoHeight] as? NSNumber)?.intValue ?? 0
                if w > 0, h > 0 { s.resolution = "\(w)×\(h) · \(Codec.label(height: h))"; s.width = w; s.height = h }
                s.codecShort = s.videoCodec.components(separatedBy: " ").first ?? ""
                let num = (t[VLCMediaTracksInformationFrameRate] as? NSNumber)?.doubleValue ?? 0
                let den = (t[VLCMediaTracksInformationFrameRateDenominator] as? NSNumber)?.doubleValue ?? 0
                if num > 0, den > 0 { s.fps = num / den }
                if num > 0, den > 0 { s.nominalFPS = String(format: "%.2f", num / den).replacingOccurrences(of: ".00", with: "") }
            } else if type == VLCMediaTracksInformationTypeAudio {
                s.audioCodec = Codec.name(fourcc)
                let ch = (t[VLCMediaTracksInformationAudioChannelsNumber] as? NSNumber)?.intValue ?? 0
                let rate = (t[VLCMediaTracksInformationAudioRate] as? NSNumber)?.intValue ?? 0
                var parts: [String] = []
                if ch > 0 { parts.append(Codec.channels(ch)) }
                if rate > 0 { parts.append(String(format: "%.1f kHz", Double(rate) / 1000).replacingOccurrences(of: ".0 ", with: " ")) }
                if !parts.isEmpty { s.audioDetail = parts.joined(separator: " · ") }
            }
        }
        let size = player.videoSize
        if size.width > 0, s.resolution == "—" { s.resolution = "\(Int(size.width))×\(Int(size.height)) · \(Codec.label(height: Int(size.height)))" }

        // Real frame rate: pictures actually shown per second.
        let now = Date()
        let shown = Int(media.numberOfDisplayedPictures)
        let dt = now.timeIntervalSince(lastStatsAt)
        if lastDisplayed > 0, dt > 0.2, shown >= lastDisplayed {
            s.measuredFPS = String(format: "%.1f", Double(shown - lastDisplayed) / dt)
        }
        lastDisplayed = shown
        lastStatsAt = now

        let kbps = Double(media.inputBitrate) * 8000
        if kbps > 0 { s.bitrate = kbps >= 1000 ? String(format: "%.1f Mbps", kbps / 1000) : String(format: "%.0f kbps", kbps) }
        s.dropped = Int(media.numberOfLostPictures)
        s.buffering = player.state == .buffering
        if s != stats { stats = s }
    }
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
