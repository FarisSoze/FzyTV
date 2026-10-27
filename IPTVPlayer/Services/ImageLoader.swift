import SwiftUI
import ImageIO

/// Loads logos and posters, downscaled to the size they're shown at (fast scrolling,
/// low memory), with a memory cache and the shared URL disk cache.
final class ImageLoader {
    static let shared = ImageLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var waiting: [String: [(UIImage?) -> Void]] = [:]
    private let lock = NSLock()

    init() {
        cache.countLimit = 600
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 400 << 20)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 15
        c.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: c)
    }

    /// Factory reset: forget downloaded logos and posters.
    func clear() {
        cache.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    func cached(_ url: String, _ px: CGFloat) -> UIImage? { cache.object(forKey: key(url, px)) }

    func load(_ url: String, _ px: CGFloat, done: @escaping (UIImage?) -> Void) {
        let k = key(url, px)
        if let img = cache.object(forKey: k) { done(img); return }
        guard let u = URL(string: url) else { done(nil); return }
        lock.lock()
        if waiting[k as String] != nil { waiting[k as String]?.append(done); lock.unlock(); return }
        waiting[k as String] = [done]
        lock.unlock()
        session.dataTask(with: u) { [weak self] data, _, _ in
            guard let self = self else { return }
            let img = data.flatMap { Self.downsample($0, maxPixel: px) }
            if let img = img { self.cache.setObject(img, forKey: k) }
            self.lock.lock()
            let cbs = self.waiting.removeValue(forKey: k as String) ?? []
            self.lock.unlock()
            DispatchQueue.main.async { cbs.forEach { $0(img) } }
        }.resume()
    }

    private func key(_ url: String, _ px: CGFloat) -> NSString { "\(Int(px))|\(url)" as NSString }

    static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts) else { return nil }
        let thumbOpts = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixel),
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Image from a URL, with a placeholder while it loads.
struct RemoteImage<Placeholder: View>: View {
    let url: String?
    var maxPixel: CGFloat = 400
    var contentMode: ContentMode = .fill
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var loadedURL: String?

    var body: some View {
        ZStack {
            if let img = image {
                Image(uiImage: img).resizable().aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .onAppear(perform: start)
        .onChange(of: url) { _ in image = nil; start() }
    }

    private func start() {
        guard let u = url, !u.isEmpty else { return }
        if let img = ImageLoader.shared.cached(u, maxPixel) { image = img; loadedURL = u; return }
        loadedURL = u
        ImageLoader.shared.load(u, maxPixel) { img in
            if loadedURL == u { image = img }
        }
    }
}
