#if canImport(TVVLCKit) || canImport(MobileVLCKit)
import UIKit
import AVFoundation
import MediaPlayer
#if canImport(TVVLCKit)
import TVVLCKit
#else
import MobileVLCKit
#endif

/// Wraps VLC: plays a URL into a view, reports time/state, and measures the stream.
final class PlayerController: NSObject, ObservableObject {
    let player: VLCMediaPlayer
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
    @Published private(set) var aspect = VideoAspect(rawValue: UserDefaults.standard.string(forKey: "fzy.videoAspect") ?? "") ?? .fit

    private var poll: Timer?
    /// Every seek the user asks for: (from, to) in seconds. Resume jumps are not reported.
    var onUserSeek: ((Double, Double) -> Void)?

    // MARK: Sound from another channel (e.g. Arabic commentary over a foreign feed)
    @Published private(set) var externalAudio: Channel?
    @Published private(set) var externalFailed = false
    @Published private(set) var audioDelay: Double = UserDefaults.standard.double(forKey: "fzy.extAudioDelay")
    private var audioPlayer: VLCMediaPlayer?
    /// App volume 0…200 (100 = normal), applied to the picture and the borrowed sound.
    @Published private(set) var volume: Int = 100
    private var remoteReady = false
    private var externalStartedAt = Date()
    private var pendingSeek: Double = 0
    private var lastDisplayed = 0
    private var lastStatsAt = Date()
    private var openedAt = Date()

    override init() {
        // AirPlay / Bluetooth speakers only take stereo: let VLC downmix 5.1 for them.
        let wireless = AudioOut.isWireless()
        player = wireless ? VLCMediaPlayer(options: ["--stereo-mode=1"]) : VLCMediaPlayer()
        super.init()
        AudioOut.activate()
        player.drawable = view
        NotificationCenter.default.addObserver(self, selector: #selector(stopForReset), name: .fzyStopAllPlayback, object: nil)
    }

    /// Factory reset: stop whatever is playing.
    @objc private func stopForReset() { stop() }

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
        applyAspect()
        startPolling()
    }

    func stop() {
        poll?.invalidate(); poll = nil
        player.stop()
        stopExternalAudio()
        clearNowPlaying()
        isPlaying = false
    }

    func togglePause() {
        if player.isPlaying {
            player.pause(); audioPlayer?.pause()
        } else {
            player.play(); audioPlayer?.play()
        }
    }

    func setAspect(_ value: VideoAspect) {
        aspect = value
        UserDefaults.standard.set(value.rawValue, forKey: "fzy.videoAspect")
        applyAspect()
    }

    private func applyAspect() {
        // VLC accepts C strings and copies them during the setter call.
        func setRatio(_ ratio: String?) {
            let value = ratio.flatMap { strdup($0) }
            player.videoAspectRatio = value
            free(value)
        }
        func setCrop(_ geometry: String?) {
            let value = geometry.flatMap { strdup($0) }
            player.videoCropGeometry = value
            free(value)
        }
        setRatio(nil)
        setCrop(nil)
        player.scaleFactor = 0
        switch aspect {
        case .fit: break
        case .fill:
            let bounds = view.bounds
            if bounds.height > 0 { setCrop("\(Int(bounds.width)):\(Int(bounds.height))") }
        case .stretch:
            let bounds = view.bounds
            if bounds.height > 0 { setRatio("\(Int(bounds.width)):\(Int(bounds.height))") }
        case .ratio16x9: setRatio("16:9")
        case .ratio4x3: setRatio("4:3")
        case .ratio21x9: setRatio("21:9")
        }
    }

    func changeVolume(by delta: Int) {
        volume = max(0, min(200, volume + delta))
        Self.setVolume(player, volume)
        if let ap = audioPlayer { Self.setVolume(ap, volume) }
    }

    private static func setVolume(_ p: VLCMediaPlayer, _ v: Int) {
        let audio: VLCAudio? = p.audio      // optional or not depending on the VLCKit version
        audio?.volume = Int32(v)
    }

    /// Tell tvOS what is playing. Being the "Now Playing" app is what makes the remote's
    /// volume buttons control an AirPlay speaker (the same slider YouTube shows).
    func setNowPlaying(title: String, subtitle: String, live: Bool) {
        var info: [String: Any] = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: subtitle,
                                   MPNowPlayingInfoPropertyIsLiveStream: live,
                                   MPNowPlayingInfoPropertyPlaybackRate: 1.0]
        if !live, length > 0 { info[MPMediaItemPropertyPlaybackDuration] = length }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        guard !remoteReady else { return }
        remoteReady = true
        let rc = MPRemoteCommandCenter.shared()
        rc.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePause(); return .success }
        rc.playCommand.addTarget { [weak self] _ in self?.player.play(); self?.audioPlayer?.play(); return .success }
        rc.pauseCommand.addTarget { [weak self] _ in self?.player.pause(); self?.audioPlayer?.pause(); return .success }
    }

    private func clearNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        let rc = MPRemoteCommandCenter.shared()
        rc.togglePlayPauseCommand.removeTarget(nil); rc.playCommand.removeTarget(nil); rc.pauseCommand.removeTarget(nil)
        remoteReady = false
    }

    /// Play only the sound of another channel, and mute this one.
    func startExternalAudio(_ ch: Channel) {
        stopExternalAudio()
        guard let url = URL(string: ch.url) else { return }
        var opts = ["--no-video"]
        if AudioOut.isWireless() { opts.append("--stereo-mode=1") }
        let ap = VLCMediaPlayer(options: opts)
        let media = VLCMedia(url: url)
        let ms = AppStore.shared.settings.bufferMs
        media.addOption(":network-caching=\(ms)")
        media.addOption(":live-caching=\(ms)")
        media.addOption(":http-reconnect")
        ap.media = media
        Self.setVolume(ap, volume)
        audioPlayer = ap
        externalAudio = ch
        externalFailed = false
        externalStartedAt = Date()
        ap.play()
        applyDelay()
        player.currentAudioTrackIndex = -1          // mute the picture's own sound
    }

    func stopExternalAudio() {
        guard let ap = audioPlayer else { return }
        ap.stop()
        audioPlayer = nil
        externalAudio = nil
        externalFailed = false
        // give the picture its sound back
        if let first = (player.audioTrackIndexes ?? []).compactMap({ ($0 as? NSNumber)?.int32Value }).first(where: { $0 >= 0 }) {
            player.currentAudioTrackIndex = first
        }
    }

    /// Positive = the borrowed sound plays later (when it is ahead of the picture).
    func setAudioDelay(_ seconds: Double) {
        audioDelay = max(-5, min(20, (seconds * 4).rounded() / 4))
        UserDefaults.standard.set(audioDelay, forKey: "fzy.extAudioDelay")
        applyDelay()
    }

    private func applyDelay() {
        audioPlayer?.currentAudioPlaybackDelay = Int(audioDelay * 1_000_000)   // microseconds
    }

    func seek(by seconds: Double) {
        guard player.isSeekable else { return }
        let target = max(0, min(length > 0 ? length - 2 : .greatestFiniteMagnitude, time + seconds))
        let from = time
        player.time = VLCTime(int: Int32(target * 1000))
        time = target
        onUserSeek?(from, target)
    }

    func seek(to fraction: Double) {
        guard player.isSeekable, length > 0 else { return }
        let f = max(0, min(0.99, fraction))
        player.position = Float(f)
        onUserSeek?(time, f * length)
    }

    /// The intro chapter of the file, if one is named like an intro (seconds).
    func introChapter() -> IntroMark? {
        let title = max(0, player.currentTitleIndex)
        let raw: [Any]? = player.chapterDescriptions(ofTitle: title)
        let chapters: [(name: String, start: Double, duration: Double)] = (raw ?? []).compactMap { any in
            guard let d = any as? NSDictionary else { return nil }
            let name = d[VLCChapterDescriptionName] as? String ?? ""
            let start = (d[VLCChapterDescriptionTimeOffset] as? NSNumber)?.doubleValue ?? -1
            let dur = (d[VLCChapterDescriptionDuration] as? NSNumber)?.doubleValue ?? 0
            return start < 0 ? nil : (name, start / 1000, dur / 1000)
        }
        for (i, c) in chapters.enumerated() where IntroSkip.isIntroTitle(c.name) {
            var end = c.duration > 0 ? c.start + c.duration : 0
            if end <= c.start, i + 1 < chapters.count { end = chapters[i + 1].start }
            let mark = IntroMark(start: c.start, end: end)
            if mark.isValid { return mark }
        }
        return nil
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
        if let ap = audioPlayer {
            // keep the picture muted (zapping resets its audio track) and watch the second stream
            if player.isPlaying, player.currentAudioTrackIndex != -1 { player.currentAudioTrackIndex = -1 }
            if ap.state == .error || ((ap.state == .ended || ap.state == .stopped) && Date().timeIntervalSince(externalStartedAt) > 4) {
                if !externalFailed { externalFailed = true }
            }
        }
        tickCount += 1
        let st = player.state
        let playing = player.isPlaying
        if playing != isPlaying { isPlaying = playing; if playing { applyAspect() } }
        if playing && failed { failed = false }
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

/// Audio session for a long-form video player. Without the long-form policy,
/// Apple TV does not route the app's sound to AirPlay 2 speakers.
enum AudioOut {
    static func activate() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .moviePlayback, policy: AudioPolicy.longForm, options: [])
        try? s.setActive(true)
    }

    static func isWireless() -> Bool {
        // AirPlay, Bluetooth A2DP / LE (raw names compile on both tvOS and iPadOS)
        let wireless: Set<String> = ["AirPlay", "BluetoothA2DPOutput", "BluetoothLE", "BluetoothHFP"]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { wireless.contains($0.portType.rawValue) }
    }
}
#endif
