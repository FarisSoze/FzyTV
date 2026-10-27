import Combine
import Foundation

/// Which channels show a match.
///
/// 1. Index: the sports channels are picked out of the playlist once per catalog, names lower-cased once.
///    Opening a match never scans the whole playlist.
/// 2. Guide: the programme guide for those channels is loaded once, in the background, as soon as the
///    matches list is known (the live match first, its broadcaster's channels first, 8 at a time).
///    Every match shares it, so the second match costs nothing.
/// 3. Match: team names are looked up in memory in that guide. Opening a match shows its channels at once
///    and fills the "sure / maybe" groups as the guide arrives.
@MainActor
final class MatchChannelFinder: ObservableObject {
    static let shared = MatchChannelFinder(listenToGuide: true)

    /// Bumps (coalesced) whenever new guide data arrives, so the picker redraws.
    @Published private(set) var version = 0

    private let fetchGuide: (Channel) async -> [EPGItem]
    private let catalog: () -> Catalog
    private let parallel: Int

    /// How long a channel's guide is trusted (same as the guide service's own cache).
    static let guideLife: TimeInterval = 15 * 60
    /// At most this many channels are searched per match.
    static let maxCandidates = 160

    init(parallel: Int = 8,
         listenToGuide: Bool = false,
         catalog: @escaping () -> Catalog = { Library.shared.catalog },
         fetchGuide: @escaping (Channel) async -> [EPGItem] = { await EPGService.shared.fetch($0) }) {
        self.parallel = parallel
        self.catalog = catalog
        self.fetchGuide = fetchGuide
        if listenToGuide {
            guideSub = EPGService.shared.$version.dropFirst().sink { [weak self] _ in
                Task { @MainActor in self?.guideChanged() }
            }
        }
    }

    // MARK: Index

    private struct CatalogKey: Equatable { let updated: Date; let count: Int; let first: String?; let last: String? }
    private var indexedFor: CatalogKey?
    private var sports: [SportChannel] = []

    private var index: [SportChannel] {
        let c = catalog()
        let key = CatalogKey(updated: c.updated, count: c.live.count, first: c.live.first?.id, last: c.live.last?.id)
        if key != indexedFor {
            indexedFor = key
            sports = SportChannel.build(c)
            guide = [:]
            memo = [:]
        }
        return sports
    }

    /// Sports channels for a match: its regional broadcaster's first, in playlist order.
    func candidates(_ m: Match) -> [Channel] {
        let r = Regional(m)
        var first: [Channel] = [], rest: [Channel] = []
        for s in index {
            if let r = r, s.isRegional(r) { first.append(s.channel) } else if s.sport { rest.append(s.channel) }
        }
        return Array((first + rest).prefix(Self.maxCandidates))
    }

    // MARK: Guide

    private var guide: [String: (at: Date, progs: [Prog])] = [:]
    private var inflight: [String: Task<Void, Never>] = [:]
    private var gen = 0
    private var notifyPending = false
    private var guideSub: AnyCancellable?

    private func fresh(_ c: Channel) -> Bool {
        guard let g = guide[c.id] else { return false }
        return Date().timeIntervalSince(g.at) < Self.guideLife
    }

    private func load(_ c: Channel) async {
        if fresh(c) { return }
        if let t = inflight[c.id] { return await t.value }
        let fetch = fetchGuide
        let t = Task { @MainActor in
            let items = await fetch(c)
            self.guide[c.id] = (Date(), items.map(Prog.init))
            self.inflight[c.id] = nil
            self.gen += 1
            self.notifySoon()
        }
        inflight[c.id] = t
        await t.value
    }

    /// Loads the guide for `channels` that are not fresh yet, `parallel` at a time, in the given order.
    private func loadAll(_ channels: [Channel]) async {
        let todo = channels.filter { !fresh($0) }
        guard !todo.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            var it = todo.makeIterator()
            for _ in 0..<parallel {
                guard let c = it.next() else { break }
                group.addTask { await self.load(c) }
            }
            while await group.next() != nil {
                if let c = it.next() { group.addTask { await self.load(c) } }
            }
        }
    }

    /// Many arrivals -> one redraw.
    private func notifySoon() {
        guard !notifyPending else { return }
        notifyPending = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            self.notifyPending = false
            self.version += 1
        }
    }

    /// The guide service has new data. Channels read from a local XMLTV file (M3U, no stream id)
    /// are read again; server guides (Xtream) keep their own 15-minute life.
    private func guideChanged() {
        let local = sports.map(\.channel).filter { $0.streamId == nil && guide[$0.id] != nil }
        guard !local.isEmpty else { return }
        for c in local { guide[c.id] = nil }
        Task { await loadAll(local) }
    }

    // MARK: Matching

    private var memo: [String: (gen: Int, result: MatchChannels)] = [:]
    private var prefetchTask: Task<Void, Never>?

    /// Warm the guide for the matches on the home screen, live ones first. Coalesced, runs in the background.
    func prefetch(_ matches: [Match]) {
        prefetchTask?.cancel()
        prefetchTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, EPGService.shared.isReady else { return }
            let ordered = matches.filter { $0.state == .live } + matches.filter { $0.state != .live }
            var seen = Set<String>()
            let channels = ordered.flatMap { candidates($0) }.filter { seen.insert($0.id).inserted }
            await loadAll(channels)
        }
    }

    /// Make sure the guide for the match's channels is loading (joins work already running).
    func ensure(_ m: Match) async { await loadAll(candidates(m)) }

    /// What is known now for the match. Cheap: in memory, cached until new guide data arrives.
    func result(_ m: Match) -> MatchChannels {
        let cands = candidates(m)
        if let hit = memo[m.id], hit.gen == gen { return hit.result }
        let home = Self.teamTokens(m.home.name), away = Self.teamTokens(m.away.name)
        var sure: [Channel] = [], maybe: [Channel] = [], checked = 0
        for c in cands {
            guard let g = guide[c.id] else { continue }
            checked += 1
            switch Self.score(g.progs, home: home, away: away, kickoff: m.date) {
            case 2: sure.append(c)
            case 1: maybe.append(c)
            default: break
            }
        }
        let r0 = Regional(m)
        let regional = r0.map { r in cands.filter { r.inName($0.name.lowercased()) } } ?? []
        let shown = Set((sure + maybe + regional).map(\.id))
        let r = MatchChannels(candidates: cands, sure: sure, maybe: maybe, regional: regional,
                              others: cands.filter { !shown.contains($0.id) }, checked: checked)
        memo[m.id] = (gen, r)
        return r
    }

    /// 2 = both teams in a programme that covers kick-off, 1 = one team, 0 = none.
    private static func score(_ progs: [Prog], home: [String], away: [String], kickoff: Date) -> Int {
        var best = 0
        for p in progs where p.start <= kickoff.addingTimeInterval(15 * 60) && p.end >= kickoff.addingTimeInterval(20 * 60) {
            let h = home.contains { p.text.contains($0) }, a = away.contains { p.text.contains($0) }
            best = max(best, (h && a) ? 2 : ((h || a) ? 1 : 0))
        }
        return best
    }

    /// Ways a team may be written in the guide: "Al Hilal", "Hilal", "الهلال", "هلال".
    nonisolated static func teamTokens(_ name: String) -> [String] {
        var t = Set<String>()
        let en = name.lowercased()
        t.insert(en)
        let stripped = en.replacingOccurrences(of: "al-", with: "").replacingOccurrences(of: "al ", with: "")
        let common: Set<String> = ["united", "city", "club", "real", "sporting", "athletic", "fc", "saudi"]
        for w in stripped.split(separator: " ") where w.count >= 4 && !common.contains(String(w)) { t.insert(String(w)) }
        let ar = MatchesService.arabic(name)
        if ar != name {
            t.insert(ar)
            if ar.hasPrefix("ال"), ar.count > 4 { t.insert(String(ar.dropFirst(2))) }
        }
        return Array(t)
    }
}

/// Channels for one match, grouped the way the picker shows them.
struct MatchChannels {
    let candidates: [Channel]
    let sure: [Channel]
    let maybe: [Channel]
    let regional: [Channel]
    let others: [Channel]
    /// How many of `candidates` have their guide loaded.
    let checked: Int
    var done: Bool { checked >= candidates.count }
}

/// One programme, its text lower-cased once.
private struct Prog {
    let start: Date, end: Date, text: String
    init(_ i: EPGItem) { start = i.start; end = i.end; text = (i.title + " " + i.desc).lowercased() }
}

private enum Regional {
    case bein, ssc

    init?(_ m: Match) {
        guard let r = m.regional?.lowercased() else { return nil }
        self = r.contains("bein") ? .bein : .ssc
    }

    var words: [String] { self == .bein ? ["bein", "بي ان", "بين سبورت"] : ["ssc", "اس اس سي"] }

    /// `n` is a lower-cased channel name.
    func inName(_ n: String) -> Bool { words.contains { hasWord(n, $0) } }
}

/// `word` appears in `text`. A short word (3 letters or fewer) must not touch other letters,
/// so "ssc" finds "AR: SSC 1" but not "TAGESSCHAU24" or "Van Assche".
func hasWord(_ text: String, _ word: String) -> Bool {
    guard word.count <= 3 else { return text.contains(word) }
    func letter(_ c: Character) -> Bool { ("a"..."z").contains(c) }
    var from = text.startIndex
    while let r = text.range(of: word, range: from..<text.endIndex) {
        let before = r.lowerBound > text.startIndex && letter(text[text.index(before: r.lowerBound)])
        let after = r.upperBound < text.endIndex && letter(text[r.upperBound])
        if !before && !after { return true }
        from = text.index(after: r.lowerBound)
    }
    return false
}

private struct SportChannel {
    let channel: Channel
    let sport: Bool, bein: Bool, ssc: Bool

    func isRegional(_ r: Regional) -> Bool { r == .bein ? bein : ssc }

    static let sportWords = ["sport", "رياض", "bein", "ssc", "alkass", "الكاس", "ad sport", "dubai sport", "abu dhabi sport",
                             "shahid", "thmanyah", "ثمانية", "espn", "sky sport", "tnt sport", "dazn", "canal+ sport",
                             "supersport", "eleven", "arena sport", "sport tv", "football", "كرة"]

    static func isSport(_ n: String) -> Bool { sportWords.contains { hasWord(n, $0) } }

    /// One pass over the playlist: keeps sports channels and the regional broadcasters' channels.
    static func build(_ c: Catalog) -> [SportChannel] {
        let cats = Dictionary(c.liveCats.map { k in (k.id, isSport(k.name.lowercased())) },
                              uniquingKeysWith: { a, _ in a })
        return c.live.compactMap { ch in
            let n = ch.name.lowercased()
            let bein = Regional.bein.inName(n), ssc = Regional.ssc.inName(n)
            let sport = (cats[ch.categoryId] ?? false) || isSport(n)
            return sport || bein || ssc ? SportChannel(channel: ch, sport: sport, bein: bein, ssc: ssc) : nil
        }
    }
}
