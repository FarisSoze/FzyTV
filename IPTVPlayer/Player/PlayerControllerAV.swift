#if !canImport(TVVLCKit) && !canImport(MobileVLCKit)
import UIKit
import AVFoundation

/// Fallback player used only when VLC isn't linked (simulator screenshot builds).
/// Same interface as the VLC PlayerController.
final class PlayerController: NSObject, ObservableObject {
    private let player = AVPlayer()
    let view: UIView = PlayerLayerView()

    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = true
    @Published private(set) var failed = false
    @Published private(set) var time: Double = 0
    @Published private(set) var length: Double = 0
    @Published private(set) var stats = StreamStats()
    @Published private(set) var aspect = VideoAspect(rawValue: UserDefaults.standard.string(forKey: "fzy.videoAspect") ?? "") ?? .fit

    private var poll: Timer?

    // Sound from another channel (simulator version: no delay control in AVPlayer)
    @Published private(set) var externalAudio: Channel?
    @Published private(set) var externalFailed = false
    @Published private(set) var audioDelay: Double = UserDefaults.standard.double(forKey: "fzy.extAudioDelay")
    private var audioPlayer: AVPlayer?
    @Published private(set) var volume: Int = 100

    override init() {
        super.init()
        (view as? PlayerLayerView)?.playerLayer.player = player
        applyAspect()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: AudioPolicy.longForm, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        view.backgroundColor = .black
        NotificationCenter.default.addObserver(self, selector: #selector(stopForReset), name: .fzyStopAllPlayback, object: nil)
    }

    /// Factory reset: stop whatever is playing.
    @objc private func stopForReset() { stop() }

    func play(_ urlString: String, startAt: Double = 0, live: Bool) {
        guard let url = URL(string: urlString) else { failed = true; return }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        if startAt > 5 { player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600)) }
        failed = false; isLoading = true; time = 0; length = 0; stats = StreamStats()
        player.play()
        poll?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        poll = t
    }

    func stop() { poll?.invalidate(); poll = nil; player.pause(); player.replaceCurrentItem(with: nil); stopExternalAudio(); isPlaying = false }

    func changeVolume(by delta: Int) {
        volume = max(0, min(200, volume + delta))
        player.volume = Float(min(volume, 100)) / 100
        audioPlayer?.volume = Float(min(volume, 100)) / 100
    }

    func setNowPlaying(title: String, subtitle: String, live: Bool) {}

    func startExternalAudio(_ ch: Channel) {
        stopExternalAudio()
        guard let url = URL(string: ch.url) else { return }
        let ap = AVPlayer(url: url)
        ap.play()
        audioPlayer = ap
        externalAudio = ch
        player.isMuted = true
    }

    func stopExternalAudio() {
        audioPlayer?.pause()
        audioPlayer = nil
        externalAudio = nil
        externalFailed = false
        player.isMuted = false
    }

    func setAudioDelay(_ seconds: Double) {
        audioDelay = max(-5, min(20, (seconds * 4).rounded() / 4))
        UserDefaults.standard.set(audioDelay, forKey: "fzy.extAudioDelay")
    }
    func togglePause() { player.timeControlStatus == .playing ? player.pause() : player.play() }
    func setAspect(_ value: VideoAspect) {
        aspect = value
        UserDefaults.standard.set(value.rawValue, forKey: "fzy.videoAspect")
        applyAspect()
    }
    private func applyAspect() {
        (view as? PlayerLayerView)?.playerLayer.videoGravity = aspect == .fill ? .resizeAspectFill :
            aspect == .stretch ? .resize : .resizeAspect
    }
    var onUserSeek: ((Double, Double) -> Void)?
    func introChapter() -> IntroMark? { nil }
    func seek(by seconds: Double) {
        let to = max(0, time + seconds)
        player.seek(to: CMTime(seconds: to, preferredTimescale: 600)); onUserSeek?(time, to)
    }
    func seek(to fraction: Double) {
        guard length > 0 else { return }
        player.seek(to: CMTime(seconds: length * fraction, preferredTimescale: 600)); onUserSeek?(time, length * fraction)
    }

    struct Track: Identifiable, Hashable { let id: Int32; let name: String }
    var audioTracks: [Track] { [] }
    var subtitleTracks: [Track] { [] }
    var currentAudio: Int32 { 0 }
    var currentSubtitle: Int32 { 0 }
    func setAudio(_ i: Int32) {}
    func setSubtitle(_ i: Int32) {}

    private func tick() {
        guard let item = player.currentItem else { return }
        let playing = player.timeControlStatus == .playing
        if playing != isPlaying { isPlaying = playing }
        if playing && failed { failed = false }
        let loading = player.timeControlStatus == .waitingToPlayAtSpecifiedRate && !playing
        if loading != isLoading { isLoading = loading }
        if item.status == .failed { failed = true; isLoading = false }
        time = max(0, player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0)
        let d = item.duration.seconds
        length = d.isFinite ? d : 0

        var s = stats
        let size = item.presentationSize
        if size.height > 0 {
            s.width = Int(size.width); s.height = Int(size.height)
            s.resolution = "\(Int(size.width))×\(Int(size.height)) · \(Codec.label(height: Int(size.height)))"
        }
        if let ev = item.accessLog()?.events.last {
            if ev.indicatedBitrate > 0 { s.bitrate = String(format: "%.1f Mbps", ev.indicatedBitrate / 1_000_000) }
            s.dropped = max(0, ev.numberOfDroppedVideoFrames)
        }
        if let track = item.tracks.first(where: { $0.assetTrack?.mediaType == .video })?.assetTrack {
            if track.nominalFrameRate > 0 { s.fps = Double(track.nominalFrameRate); s.nominalFPS = String(format: "%.0f", track.nominalFrameRate) }
            if let fd = track.formatDescriptions.first {
                let sub = CMFormatDescriptionGetMediaSubType(fd as! CMFormatDescription)
                s.videoCodec = Codec.name(sub.bigEndian)
            }
        }
        if s.videoCodec == "—" { s.videoCodec = "H.264 (AVC)" }
        s.codecShort = s.videoCodec.components(separatedBy: " ").first ?? ""
        if s.audioCodec == "—" { s.audioCodec = "AAC"; s.audioDetail = "Stereo · 48 kHz" }
        if s.measuredFPS == "—", s.fps > 0 { s.measuredFPS = String(format: "%.1f", s.fps) }
        if s != stats { stats = s }
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
#endif
