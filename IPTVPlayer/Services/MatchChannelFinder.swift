import Combine
import Foundation

/// Which channels show a match.
///
/// 1. Index, once per playlist: every live channel's name is folded once; a word index (name word -> channels),
///    the broadcaster channels (beIN, SSC / Thmanyah) and the sports channels are picked out.
/// 2. Guide: the full programme guide (XMLTV, downloaded once a day by `EPGService`) is already in memory with
///    its own word index. Nothing is asked from the server when a match is opened, except the short guide of
///    broadcaster channels the full guide does not cover.
/// 3. Search: the match's broadcaster channels first, then every channel whose name or guide title holds a
///    home-team word (no channel cap). Unknown broadcasters therefore still get found through the guide.
/// 4. Score: both teams must appear, as whole words, in a programme that starts 2 h before to 30 min after
///    kick-off or is on air at kick-off. Title / sub-title beat description, which beats the channel name.
///
/// Without a full guide (download failed, still loading) it falls back to asking the server per channel:
/// broadcaster channels first, then sports channels, at most `maxCandidates`.
@MainActor
final class MatchChannelFinder: ObservableObject {
    static let shared = MatchChannelFinder(listenToGuide: true)

    /// Bumps (coalesced) whenever new guide data arrives, so the picker redraws.
    @Published private(set) var version = 0

    private let fetchGuide: (Channel) async -> [EPGItem]
    private let catalog: () -> Catalog
    private let fullGuide: () -> (gen: Int, data: GuideData)
    private let pickFor: (String) -> String?
    private let savePick: (String, String) -> Void
    private let parallel: Int

    /// How long a channel's short guide is trusted (same as the guide service's own cache).
    static let guideLife: TimeInterval = 15 * 60
    /// Without a full guide, at most this many channels are asked per match.
    static let maxCandidates = 160
    /// With a full guide, at most this many broadcaster channels it lacks are asked per match.
    static let maxRegionalFetch = 40

    init(parallel: Int = 8,
         listenToGuide: Bool = false,
         catalog: @escaping () -> Catalog = { Library.shared.catalog },
         fullGuide: @escaping () -> (gen: Int, data: GuideData) = { (EPGService.shared.guideGen, EPGService.shared.guide) },
         pickFor: @escaping (String) -> String? = { AppStore.shared.settings.matchPicks[$0] },
         savePick: @escaping (String, String) -> Void = { league, id in AppStore.shared.settings.matchPicks[league] = id },
         fetchGuide: @escaping (Channel) async -> [EPGItem] = { await EPGService.shared.fetch($0) }) {
        self.parallel = parallel
        self.catalog = catalog
        self.fullGuide = fullGuide
        self.pickFor = pickFor
        self.savePick = savePick
        self.fetchGuide = fetchGuide
        if listenToGuide {
            guideSub = EPGService.shared.$guideGen.dropFirst().sink { [weak self] _ in
                Task { @MainActor in self?.guideChanged() }
            }
        }
    }

    // MARK: Index

    private struct CatalogKey: Equatable { let updated: Date; let count: Int; let first: String?; let last: String? }
    private var indexedFor: CatalogKey?
    private var ix = MatchIndex.build(Catalog())

    private var index: MatchIndex {
        let c = catalog()
        let key = CatalogKey(updated: c.updated, count: c.live.count, first: c.live.first?.id, last: c.live.last?.id)
        if key != indexedFor {
            indexedFor = key
            ix = MatchIndex.build(c)
            guide = [:]
            memo = [:]
        }
        return ix
    }

    /// The full guide, if it has anything.
    private var guideNow: GuideData? {
        let g = fullGuide().data
        return g.items.isEmpty ? nil : g
    }

    /// Channels searched for a match: its broadcaster's first, then the ones whose name or guide title
    /// holds a home-team word, in playlist order. Without a full guide: broadcaster, then sports channels.
    func candidates(_ m: Match) -> [Channel] {
        let ix = index
        return candidateIdx(m).map { ix.channels[$0] }
    }

    private func candidateIdx(_ m: Match) -> [Int] {
        let ix = index
        var out: [Int] = []
        var seen = Set<Int>()
        func add(_ i: Int) { if seen.insert(i).inserted { out.append(i) } }
        if let p = pickIdx(m) { add(p) }
        if let r = Regional(m) { for i in ix.regional[r] ?? [] { add(i) } }
        guard let g = guideNow else {
            for i in ix.channels.indices {
                if out.count >= Self.maxCandidates { break }
                if ix.sport[i] { add(i) }
            }
            return Array(out.prefix(Self.maxCandidates))
        }
        var found = Set<Int>()
        for w in MatchText.keyWords(MatchText.teamTokens(m.home.name, short: m.home.short)) {
            for id in g.words[w] ?? [] { found.formUnion(ix.byEpg[id] ?? []) }
            found.formUnion(ix.nameWords[w] ?? [])
        }
        for i in found.sorted() { add(i) }
        return out
    }

    private func pickIdx(_ m: Match) -> Int? {
        guard let id = pickFor(m.leagueSlug) else { return nil }
        return index.byId[id]
    }

    /// Remember `ch` for the match's competition: it is listed first next time.
    func remember(_ m: Match, _ ch: Channel) {
        savePick(m.leagueSlug, ch.id)
        gen += 1
        version += 1
    }

    // MARK: Short guide (per channel, only what the full guide lacks)

    private var guide: [String: (at: Date, progs: [Prog])] = [:]
    private var inflight: [String: Task<Void, Never>] = [:]
    private var gen = 0
    private var notifyPending = false
    private var guideSub: AnyCancellable?

    private func fresh(_ c: Channel) -> Bool {
        guard let g = guide[c.id] else { return false }
        return Date().timeIntervalSince(g.at) < Self.guideLife
    }

    /// The full guide has programmes for `c`.
    private func inFull(_ c: Channel, _ g: GuideData?) -> Bool {
        guard let g = g, let e = c.epgId else { return false }
        return g.items[e] != nil
    }

    /// `c` must be asked from the server before it can be scored.
    private func needsFetch(_ c: Channel, _ g: GuideData?, regional: Bool) -> Bool {
        if inFull(c, g) { return false }
        if g == nil { return true }
        return regional && c.streamId != nil
    }

    private func toFetch(_ m: Match) -> [Channel] {
        let ix = index, g = guideNow, r = Regional(m)
        var out: [Channel] = []
        for i in candidateIdx(m) {
            let c = ix.channels[i]
            let regional = r.map { ix.isRegional(i, $0) } ?? false
            if needsFetch(c, g, regional: regional) { out.append(c) }
            if g != nil && out.count >= Self.maxRegionalFetch { break }
        }
        return out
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

    /// Loads the short guide for `channels` that are not fresh yet, `parallel` at a time, in the given order.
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

    /// A new full guide re-scores every match.
    private func guideChanged() {
        gen += 1
        notifySoon()
    }

    // MARK: Matching

    private var memo: [String: (gen: Int, guideGen: Int, result: MatchChannels)] = [:]
    private var prefetchTask: Task<Void, Never>?
    /// Full-guide programmes folded once, per XMLTV channel id, for the guide generation `foldedGen`.
    private var foldedFull: [String: [Prog]] = [:]
    private var foldedGen = -1

    private func fullProgs(_ epgId: String, _ g: GuideData, gen: Int) -> [Prog] {
        if gen != foldedGen { foldedFull = [:]; foldedGen = gen }
        if let p = foldedFull[epgId] { return p }
        let p = (g.items[epgId] ?? []).map(Prog.init)
        foldedFull[epgId] = p
        return p
    }

    /// Warm what the full guide lacks for the matches on the home screen, live ones first. Coalesced, in the background.
    func prefetch(_ matches: [Match]) {
        prefetchTask?.cancel()
        prefetchTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, EPGService.shared.isReady else { return }
            let ordered = matches.filter { $0.state == .live } + matches.filter { $0.state != .live }
            var seen = Set<String>()
            let channels = ordered.flatMap { toFetch($0) }.filter { seen.insert($0.id).inserted }
            await loadAll(channels)
        }
    }

    /// Factory reset: drop cached short guides and results.
    func clear() {
        prefetchTask?.cancel()
        prefetchTask = nil
        for t in inflight.values { t.cancel() }
        inflight = [:]
        guide = [:]
        memo = [:]
        foldedFull = [:]
        foldedGen = -1
        gen += 1
        version += 1
    }

    /// Make sure what the match needs is loading (joins work already running).
    func ensure(_ m: Match) async { await loadAll(toFetch(m)) }

    /// What is known now for the match. Cheap: in memory, cached until new guide data arrives.
    func result(_ m: Match) -> MatchChannels {
        let ix = index
        let full = fullGuide()
        let g: GuideData? = full.data.items.isEmpty ? nil : full.data
        if let hit = memo[m.id], hit.gen == gen, hit.guideGen == full.gen { return hit.result }

        let idx = candidateIdx(m)
        let r = Regional(m)
        func isReg(_ i: Int) -> Bool { r.map { ix.isRegional(i, $0) } ?? false }
        let home = MatchText.teamTokens(m.home.name, short: m.home.short)
        let away = MatchText.teamTokens(m.away.name, short: m.away.short)
        var sure: [(i: Int, h: MatchHit)] = []
        var maybe: [Channel] = [], regional: [Channel] = []
        var fetchBudget = Self.maxRegionalFetch
        for i in idx {
            let c = ix.channels[i]
            let reg = isReg(i)
            if reg { regional.append(c) }
            let progs: [Prog]
            if let g = g, let e = c.epgId, g.items[e] != nil {
                progs = fullProgs(e, g, gen: full.gen)
            } else {
                var need = false
                if needsFetch(c, g, regional: reg) {
                    if g == nil { need = true } else if fetchBudget > 0 { fetchBudget -= 1; need = true }
                }
                if let s = guide[c.id] { progs = s.progs } else if need { continue } else { progs = [] } // not loaded yet
            }
            let h = MatchText.matchHit(progs, channelName: ix.folded[i], home: home, away: away, kickoff: m.date)
            if h.tier > 0 {
                sure.append((i, h))
            } else if h.oneTeam && reg {
                maybe.append(c)
            }
        }
        // Strong (title / sub-title) first, then the broadcaster's channels, then tier, closeness to kick-off, playlist order.
        func key(_ i: Int, _ h: MatchHit) -> Int { (h.tier <= 2 ? 0 : 1) * 2 + (isReg(i) ? 0 : 1) }
        sure.sort { a, b in
            let ka = key(a.i, a.h), kb = key(b.i, b.h)
            if ka != kb { return ka < kb }
            if a.h.tier != b.h.tier { return a.h.tier < b.h.tier }
            if a.h.gap != b.h.gap { return a.h.gap < b.h.gap }
            return a.i < b.i
        }
        // Confident = the top rank is held by one channel alone, or only by streams of one guide channel (SD / HD / RAW).
        var confident = !sure.isEmpty
        if let top = sure.first {
            let topEpg = ix.channels[top.i].epgId
            for s in sure.dropFirst() {
                guard key(s.i, s.h) == key(top.i, top.h), s.h.tier == top.h.tier else { break }
                if topEpg == nil || ix.channels[s.i].epgId != topEpg { confident = false; break }
            }
        }

        let picked = pickIdx(m).map { ix.channels[$0] }
        let sureCh = sure.map { ix.channels[$0.i] }
        let sureIds = Set(sureCh.map(\.id)), maybeIds = Set(maybe.map(\.id))
        var shown = sureIds.union(maybeIds).union(regional.map(\.id))
        if let p = picked { shown.insert(p.id) }
        var others: [Channel] = []
        if g == nil {
            for i in idx where !shown.contains(ix.channels[i].id) { others.append(ix.channels[i]) }
        } else {
            for i in ix.channels.indices {
                if others.count >= Self.maxCandidates { break }
                if ix.sport[i] && !shown.contains(ix.channels[i].id) { others.append(ix.channels[i]) }
            }
        }
        let res = MatchChannels(
            candidates: idx.map { ix.channels[$0] },
            sure: sureCh,
            maybe: maybe,
            regional: regional.filter { !sureIds.contains($0.id) && !maybeIds.contains($0.id) },
            others: others,
            checked: idx.count - pending(idx, g, r),
            picked: picked,
            best: confident ? sureCh.first : nil,
            fromFullGuide: g != nil)
        memo[m.id] = (gen, full.gen, res)
        return res
    }

    /// Candidates still waiting for their short guide.
    private func pending(_ idx: [Int], _ g: GuideData?, _ r: Regional?) -> Int {
        var n = 0, budget = Self.maxRegionalFetch
        for i in idx {
            let c = ix.channels[i]
            if inFull(c, g) { continue }
            let reg = r.map { ix.isRegional(i, $0) } ?? false
            guard needsFetch(c, g, regional: reg) else { continue }
            if g != nil {
                guard budget > 0 else { continue }
                budget -= 1
            }
            if guide[c.id] == nil { n += 1 }
        }
        return n
    }
}

/// Channels for one match, grouped the way the picker shows them.
struct MatchChannels {
    let candidates: [Channel]
    let sure: [Channel]
    let maybe: [Channel]
    let regional: [Channel]
    let others: [Channel]
    /// How many of `candidates` could be scored (guide known, or nothing to ask).
    let checked: Int
    var done: Bool { checked >= candidates.count }
    /// The channel the viewer chose last time for this competition.
    let picked: Channel?
    /// The one channel that alone holds the best rank, safe to start with one tap. Nil on a tie.
    let best: Channel?
    /// Found with the full guide (no per-channel requests).
    let fromFullGuide: Bool
}

/// How a channel shows a match. `tier`: 0 none, 1 both teams in the title or the sub-title, 2 split over
/// title and sub-title, 3 only with the description, 4 only the channel name. `gap`: minutes from kick-off.
struct MatchHit {
    let tier: Int
    let gap: Int
    let oneTeam: Bool
}

/// Team-name matching on folded text (see `fold`). No state, usable from any thread.
enum MatchText {
    /// Kick-off window: a programme counts if it starts 2 h before to 30 min after kick-off, or is on air at kick-off.
    static func inWindow(start: Date, end: Date, kickoff: Date) -> Bool {
        let starts = start >= kickoff.addingTimeInterval(-2 * 3600) && start <= kickoff.addingTimeInterval(30 * 60)
        let onAir = start <= kickoff && end > kickoff
        return starts || onAir
    }

    /// How well `progs` / `channelName` (folded) show `home` v `away` at `kickoff`.
    static func matchHit(_ progs: [Prog], channelName: String, home: [String], away: [String], kickoff: Date) -> MatchHit {
        var tier = 0, gap = Int.max, one = false
        for p in progs where inWindow(start: p.start, end: p.end, kickoff: kickoff) {
            let hT = hasAny(p.title, home), aT = hasAny(p.title, away)
            let hS = hasAny(p.sub, home), aS = hasAny(p.sub, away)
            var t = 0
            if (hT && aT) || (hS && aS) {
                t = 1
            } else if (hT || hS) && (aT || aS) {
                t = 2
            } else {
                let hD = hT || hS || hasAny(p.desc, home), aD = aT || aS || hasAny(p.desc, away)
                if hD && aD { t = 3 }
                if hD || aD { one = true }
            }
            if hT || aT || hS || aS { one = true }
            if t > 0 {
                let g = abs(Int(p.start.timeIntervalSince(kickoff) / 60))
                if tier == 0 || t < tier || (t == tier && g < gap) { tier = t; gap = g }
            }
        }
        if tier == 0 && hasAny(channelName, home) && hasAny(channelName, away) { tier = 4; gap = 0 }
        return MatchHit(tier: tier, gap: tier == 0 ? 0 : gap, oneTeam: one)
    }

    /// Whole-word test on folded text.
    static func hasAny(_ folded: String, _ tokens: [String]) -> Bool {
        tokens.contains { folded.contains(" " + $0 + " ") }
    }

    /// The index words to look a team up by: the longest word of each token.
    static func keyWords(_ tokens: [String]) -> Set<String> {
        var out = Set<String>()
        for t in tokens {
            let words: [Substring] = t.split(separator: Character(" "))
            if let w = words.max(by: { $0.count < $1.count }) { out.insert(String(w)) }
        }
        return out
    }

    /// Ways a team may be written in the guide, folded: "al hilal", "hilal", "الهلال", "هلال",
    /// plus the ESPN short name and known spellings ("nasr" for Nassr).
    static func teamTokens(_ name: String, short: String? = nil) -> [String] {
        var t: [String] = []
        var seen = Set<String>()
        func add(_ s: String) { if seen.insert(s).inserted { t.append(s) } }
        func addName(_ n: String) {
            let f = fold(n).trimmingCharacters(in: .whitespaces)
            guard !f.isEmpty else { return }
            add(f)
            let words = f.split(separator: " ").map(String.init)
            let bare = words.filter { !articles.contains($0) }.joined(separator: " ")
            if !bare.isEmpty && bare != f { add(bare) }
            for w in words where w.count >= 3 && !stop.contains(w) {
                add(w)
                for a in aliases[w] ?? [] { add(a) }
            }
        }
        addName(name)
        if let s = short, !s.isEmpty { addName(s) }
        let ar = MatchesService.arabic(name)
        if ar != name {
            let f = fold(ar).trimmingCharacters(in: .whitespaces)
            if !f.isEmpty {
                add(f)
                if !f.contains(" "), f.hasPrefix("ال"), f.count > 4 { add(String(f.dropFirst(2))) }
            }
        }
        return t
    }

    static let articles: Set<String> = ["al", "el"]
    static let stop: Set<String> = [
        "al", "el", "fc", "sc", "sfc", "afc", "ssc", "cf", "ac", "as", "cd", "ud", "sd", "fk", "sk", "club", "calcio", "football",
        "united", "city", "real", "sporting", "athletic", "saudi", "saint", "the", "and", "de", "des", "del",
    ]
    static let aliases: [String: [String]] = [
        "nassr": ["nasr"], "ittihad": ["ittehad", "etihad"], "ahli": ["ahly"], "ettifaq": ["etifaq"],
        "taawoun": ["taawon"], "qadsiah": ["qadisiyah", "qadsia"], "feiha": ["fayha"], "fayha": ["feiha"],
    ]
}

/// One programme, its text fields folded once.
struct Prog {
    let start: Date, end: Date
    let title: String, sub: String, desc: String
    init(_ i: EPGItem) { start = i.start; end = i.end; title = fold(i.title); sub = fold(i.sub); desc = fold(i.desc) }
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

/// The match's regional broadcaster in Saudi Arabia / MENA.
enum Regional: CaseIterable {
    case bein, sscThmanyah

    init?(_ m: Match) {
        guard let r = m.regional?.lowercased() else { return nil }
        if r.contains("bein") { self = .bein } else if r.contains("ssc") || r.contains("thmanyah") { self = .sscThmanyah } else { return nil }
    }

    var words: [String] {
        switch self {
        case .bein: return ["bein", "بي ان", "بين سبورت"]
        case .sscThmanyah: return ["ssc", "اس اس سي", "thmanyah", "thamanya", "thamania", "ثمانية"]
        }
    }

    /// `n` is a lower-cased channel name.
    func inName(_ n: String) -> Bool { words.contains { hasWord(n, $0) } }
}

/// Which playlist channels are sports channels. Shared by the guide sync (what to keep) and the finder.
enum SportChannels {
    static let words = [
        "sport", "رياض", "bein", "ssc", "alkass", "الكاس", "ad sport", "dubai sport", "abu dhabi sport", "shahid", "thmanyah", "thamanya",
        "thamania", "ثمانية", "espn", "sky sport", "tnt sport", "dazn", "canal+ sport", "supersport", "eleven", "arena sport", "sport tv",
        "football", "كرة",
    ]

    static func isSportName(_ n: String) -> Bool { words.contains { hasWord(n, $0) } }

    /// Category id -> sports category.
    static func categories(_ c: Catalog) -> [String: Bool] {
        Dictionary(c.liveCats.map { ($0.id, isSportName($0.name.lowercased())) }, uniquingKeysWith: { a, _ in a })
    }

    /// `n` is the lower-cased channel name. Broadcaster channels always count.
    static func isSport(_ ch: Channel, name n: String, cats: [String: Bool]) -> Bool {
        Regional.allCases.contains { $0.inName(n) } || (cats[ch.categoryId] ?? false) || isSportName(n)
    }

    /// XMLTV ids of the sports channels: the only ones the full guide keeps for match lookups.
    static func epgIds(_ c: Catalog) -> Set<String> {
        let cats = categories(c)
        var out = Set<String>()
        for ch in c.live {
            guard let e = ch.epgId, !e.isEmpty, !out.contains(e) else { continue }
            if isSport(ch, name: ch.name.lowercased(), cats: cats) { out.insert(e) }
        }
        return out
    }
}

/// The playlist, prepared once for match lookups.
private struct MatchIndex {
    let channels: [Channel]
    let folded: [String]
    let sport: [Bool]
    let regional: [Regional: [Int]]
    let regionalSet: [Regional: Set<Int>]
    let byEpg: [String: [Int]]
    let nameWords: [String: [Int]]
    let byId: [String: Int]

    func isRegional(_ i: Int, _ r: Regional) -> Bool { regionalSet[r]?.contains(i) ?? false }

    static func build(_ c: Catalog) -> MatchIndex {
        let cats = SportChannels.categories(c)
        let channels = c.live
        var folded: [String] = [], sport: [Bool] = []
        folded.reserveCapacity(channels.count)
        sport.reserveCapacity(channels.count)
        var regional: [Regional: [Int]] = [:]
        var byEpg: [String: [Int]] = [:], nameWords: [String: [Int]] = [:], byId: [String: Int] = [:]
        for (i, ch) in channels.enumerated() {
            let n = ch.name.lowercased()
            byId[ch.id] = i
            var reg = false
            for r in Regional.allCases where r.inName(n) {
                regional[r, default: []].append(i)
                reg = true
            }
            sport.append(reg || (cats[ch.categoryId] ?? false) || SportChannels.isSportName(n))
            let f = fold(ch.name)
            folded.append(f)
            for w in foldedWords(f) where nameWords[w]?.last != i { nameWords[w, default: []].append(i) }
            if let e = ch.epgId, !e.isEmpty { byEpg[e, default: []].append(i) }
        }
        let sets = regional.mapValues { Set($0) }
        return MatchIndex(channels: channels, folded: folded, sport: sport, regional: regional, regionalSet: sets,
                          byEpg: byEpg, nameWords: nameWords, byId: byId)
    }
}
