import Foundation

// Channels (docs/CHANNELS.md): a named, saved definition of a kind of music that the app mixes
// continuously, the way a radio plays a station. A channel is data (`Channel`, kept beside the
// sets: `…/dj-vevr-se/channels/<slug>.json`, `$DJ_CHANNELS_DIR`) and a rule: while one is tuned,
// auto-mix's draw is `ChannelPlan` instead of `AutoMix.plan`.
//
// The three things a feature names (CLAUDE.md, the theme):
// 1. the poke: `DeckAction.tune(channel:pool:)` (the whole value, definition and pool snapshot, so a
//    replay needs no files), `.channelStep(delta:)` (the dial: the next or previous channel the
//    store lists, taking over at the next phrase boundary) and `.channelAdd` (a track filed in the
//    tuned channel's pool);
// 2. the rule: `ChannelPlan.plan` — a pure function of (channel id, the playing track's CID, the
//    hand-off counter) over the channel and its pool snapshot: a generated pick (Wander's seed /
//    instrument / genre moves, constrained to the channel's genres, instruments, structures,
//    tempo and key), or the next fitting unplayed entry of the pool (`SetPlanner.cost`), falling
//    back to generated on a miss so a channel never goes quiet;
// 3. the boundary: auto-mix's — prepared a phrase ahead on the idle deck, started on a phrase
//    boundary, crossfaded over `bars`; a pool track whose tempo the pitch fader cannot reach is a
//    cut at the phrase end instead.

/// Where a channel's key may wander.
public enum ChannelKey: Equatable, Sendable {
  /// Whatever the track brings.
  case free
  /// Compatible keys only: the outgoing root or a fifth either way (auto-mix's own rule).
  case fifths
  /// One key: `root` ("A", "F#", "Bb") in `scale` ("minor", "major", …).
  case pinned(root: String, scale: String)

  var json: JSONValue {
    switch self {
    case .free: return .string("free")
    case .fifths: return .string("fifths")
    case .pinned(let root, let scale):
      return .object(JSONObject([("root", .string(root)), ("scale", .string(scale))]))
    }
  }

  init(json v: JSONValue?) {
    if let s = v?.string {
      self = s == "fifths" ? .fifths : .free
    } else if let r = v?["root"]?.string, let sc = v?["scale"]?.string {
      self = .pinned(root: r, scale: sc)
    } else {
      self = .free
    }
  }
}

/// The shape of a channel's energy over a run of tracks (the pool pick aims at it).
public enum ChannelEnergy: Equatable, Sendable {
  case flat
  /// Climbs hand-off by hand-off to the top, then holds.
  case rise
  /// Up and down again over `tracks` hand-offs (a warm-up, a peak, a cool-down), over and over.
  case arc(tracks: Int)

  /// Where hand-off `n` aims, 0…1.
  func target(handoff n: Int) -> Double {
    switch self {
    case .flat: return 0.6
    case .rise: return min(1, 0.3 + 0.1 * Double(max(0, n)))
    case .arc(let tracks):
      let len = max(2, tracks)
      let t = Double(((n % len) + len) % len) / Double(len - 1)
      return 0.35 + 0.6 * sin(Double.pi * t)
    }
  }

  var json: JSONValue {
    switch self {
    case .flat: return .string("flat")
    case .rise: return .string("rise")
    case .arc(let tracks): return .object(JSONObject([("arc", .int(tracks))]))
    }
  }

  init(json v: JSONValue?) {
    if let s = v?.string {
      self = s == "rise" ? .rise : .flat
    } else if let n = v?["arc"]?.int {
      self = .arc(tracks: max(2, n))
    } else {
      self = .flat
    }
  }
}

/// How often each kind of source supplies the next track (weights; 0 = never).
public struct ChannelSources: Equatable, Sendable {
  public var generated: Int
  public var composed: Int
  public var library: Int

  public init(generated: Int = 1, composed: Int = 0, library: Int = 0) {
    self.generated = max(0, generated)
    self.composed = max(0, composed)
    self.library = max(0, library)
  }

  var total: Int { generated + composed + library }

  var json: JSONValue {
    .object(
      JSONObject([
        ("generated", .int(generated)), ("composed", .int(composed)), ("library", .int(library)),
      ]))
  }

  init(json v: JSONValue?) {
    guard let v, v.object != nil else { self.init(); return }
    self.init(
      generated: v["generated"]?.int ?? 0, composed: v["composed"]?.int ?? 0,
      library: v["library"]?.int ?? 0)
    if total == 0 { self = ChannelSources() }
  }
}

/// A kind of music the app mixes continuously.
public struct Channel: Equatable, Sendable {
  public var id: String
  public var name: String
  /// The generator's genres it hops between; empty = no constraint (a composed / library channel).
  public var genres: [String]
  /// Allowed instruments per role; one entry = that role is locked to it.
  public var instruments: [String: [String]]
  /// A sound palette (`SoundPalette` id) every generated track plays in.
  public var palette: String?
  /// Hand-offs stay inside it (the mix's pitch-fader window still applies).
  public var tempoMin: Double?
  public var tempoMax: Double?
  public var key: ChannelKey
  public var energy: ChannelEnergy
  /// Structures the generator may use (`Wander.structures`); empty = any.
  public var structure: [String]
  public var sources: ChannelSources
  /// Loop layers on raw tracks (the existing feature), recorded for the producer; Wander's
  /// layer moves are not part of a hand-off.
  public var layers: Bool
  /// The set (a `DJSet`) its composed and library tracks live in; nil = the channel's id.
  public var pool: String?
  /// A pool track whose tempo the pitch fader cannot match may come in as a cut at a phrase end.
  public var cuts: Bool

  public init(
    id: String, name: String? = nil, genres: [String] = [], instruments: [String: [String]] = [:],
    palette: String? = nil, tempoMin: Double? = nil, tempoMax: Double? = nil,
    key: ChannelKey = .free, energy: ChannelEnergy = .flat, structure: [String] = [],
    sources: ChannelSources = ChannelSources(), layers: Bool = false, pool: String? = nil,
    cuts: Bool = false
  ) {
    self.id = id
    self.name = name ?? id
    self.genres = genres
    self.instruments = instruments
    self.palette = palette
    self.tempoMin = tempoMin
    self.tempoMax = tempoMax
    self.key = key
    self.energy = energy
    self.structure = structure
    self.sources = sources
    self.layers = layers
    self.pool = pool
    self.cuts = cuts
  }

  /// The set its pool lives in.
  public var poolSet: String { pool ?? id }

  public var json: JSONValue {
    var o = JSONObject([("v", .int(1)), ("id", .string(id)), ("name", .string(name))])
    o["genres"] = .array(genres.map { .string($0) })
    if !instruments.isEmpty {
      o["instruments"] = .object(
        JSONObject(instruments.sorted { $0.key < $1.key }.map { ($0.key, .array($0.value.map { .string($0) })) }))
    }
    if let palette { o["palette"] = .string(palette) }
    if tempoMin != nil || tempoMax != nil {
      var t = JSONObject()
      if let tempoMin { t["min"] = .number(tempoMin) }
      if let tempoMax { t["max"] = .number(tempoMax) }
      o["tempo"] = .object(t)
    }
    o["key"] = key.json
    o["energy"] = energy.json
    if !structure.isEmpty { o["structure"] = .array(structure.map { .string($0) }) }
    o["sources"] = sources.json
    if layers { o["layers"] = .bool(true) }
    if let pool { o["pool"] = .string(pool) }
    if cuts { o["cuts"] = .bool(true) }
    return .object(o)
  }

  /// Read a channel back; nil without an id (or a name to make one from).
  public init?(json v: JSONValue) {
    guard v.object != nil else { return nil }
    let given = v["id"]?.string ?? v["name"]?.string
    guard let given, !CompositionStore.slug(given).isEmpty, given != "" else { return nil }
    var instruments: [String: [String]] = [:]
    for (role, list) in v["instruments"]?.object?.entries ?? [] {
      let names = list.array?.compactMap(\.string) ?? list.string.map { [$0] } ?? []
      if !names.isEmpty { instruments[role] = names }
    }
    self.init(
      id: CompositionStore.slug(given), name: v["name"]?.string ?? given,
      genres: v["genres"]?.array?.compactMap(\.string) ?? [], instruments: instruments,
      palette: v["palette"]?.string, tempoMin: v["tempo"]?["min"]?.double,
      tempoMax: v["tempo"]?["max"]?.double, key: ChannelKey(json: v["key"]),
      energy: ChannelEnergy(json: v["energy"]),
      structure: v["structure"]?.array?.compactMap(\.string) ?? [],
      sources: ChannelSources(json: v["sources"]), layers: v["layers"]?.bool ?? false,
      pool: v["pool"]?.string, cuts: v["cuts"]?.bool ?? false)
  }

  /// What is wrong with the definition (empty: fine). Names the thing and the choices.
  public func problems() -> [String] {
    var out: [String] = []
    let t = BeatsTables.shared
    for g in genres where t.genres[g] == nil {
      out.append("unknown genre `\(g)` (dj_catalog lists the generator's)")
    }
    for (role, names) in instruments where names.isEmpty || names.contains("") {
      out.append("instruments.\(role) needs at least one instrument name")
    }
    if let p = palette, SoundPalette.named(p) == nil {
      out.append("unknown palette `\(p)` (dj_palettes)")
    }
    if let a = tempoMin, let b = tempoMax, a > b { out.append("tempo.min is above tempo.max") }
    if let a = tempoMin, a <= 0 { out.append("tempo.min must be above 0") }
    for s in structure where !Wander.structures.contains(s) {
      out.append("unknown structure `\(s)` (one of \(Wander.structures.joined(separator: ", ")))")
    }
    if case .pinned(let root, _) = key, ChannelPlan.pitchClass(root) == nil {
      out.append("key.root `\(root)` is not a note name (A, F#, Bb …)")
    }
    if case .arc(let n) = energy, n < 2 { out.append("energy arc needs at least 2 tracks") }
    if sources.generated > 0 && genres.isEmpty == false && genres.count > 19 {
      out.append("more genres than the generator has")
    }
    return out
  }

  /// One line for lists and the strip.
  public var summary: String {
    var parts: [String] = []
    if !genres.isEmpty { parts.append(genres.joined(separator: " + ")) }
    if let lo = tempoMin, let hi = tempoMax {
      parts.append("\(Int(lo))–\(Int(hi)) BPM")
    } else if let lo = tempoMin {
      parts.append("≥ \(Int(lo)) BPM")
    } else if let hi = tempoMax {
      parts.append("≤ \(Int(hi)) BPM")
    }
    for (role, names) in instruments.sorted(by: { $0.key < $1.key }) {
      parts.append("\(role): \(names.joined(separator: "/"))")
    }
    return parts.joined(separator: " · ")
  }
}

/// Channels as files, `…/dj-vevr-se/channels/<slug>.json` (`$DJ_CHANNELS_DIR`), beside the sets.
public struct ChannelStore {
  public let directory: URL

  public static var defaultDirectory: URL {
    if let d = ProcessInfo.processInfo.environment["DJ_CHANNELS_DIR"], !d.isEmpty {
      return URL(fileURLWithPath: d, isDirectory: true)
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("dj-vevr-se/channels", isDirectory: true)
  }

  public init(directory: URL = ChannelStore.defaultDirectory) { self.directory = directory }

  public enum StoreError: Error, Equatable, CustomStringConvertible {
    case noChannel(String)
    case invalid([String])
    public var description: String {
      switch self {
      case .noChannel(let n): return "no channel called `\(n)` (dj_channel list; dj_channel save defines one)"
      case .invalid(let p): return "the channel is not valid: " + p.joined(separator: "; ")
      }
    }
  }

  func url(_ id: String) -> URL {
    directory.appendingPathComponent(CompositionStore.slug(id) + ".json")
  }

  public func exists(_ id: String) -> Bool {
    FileManager.default.fileExists(atPath: url(id).path)
  }

  @discardableResult
  public func save(_ channel: Channel) throws -> URL {
    let problems = channel.problems()
    guard problems.isEmpty else { throw StoreError.invalid(problems) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let u = url(channel.id)
    try (channel.json.canonicalJS + "\n").write(to: u, atomically: true, encoding: .utf8)
    return u
  }

  public func load(_ id: String) throws -> Channel {
    guard let data = FileManager.default.contents(atPath: url(id).path),
      let v = try? JSONValue.parse(String(decoding: data, as: UTF8.self)), let c = Channel(json: v)
    else { throw StoreError.noChannel(id) }
    return c
  }

  /// A channel by id, or any unique part of an id or name.
  public func find(_ query: String) throws -> Channel {
    if exists(query) { return try load(query) }
    let q = query.lowercased()
    let hits = list().filter { $0.id.contains(q) || $0.name.lowercased().contains(q) }
    guard hits.count == 1 else { throw StoreError.noChannel(query) }
    return hits[0]
  }

  public func delete(_ id: String) throws {
    guard exists(id) else { throw StoreError.noChannel(id) }
    try FileManager.default.removeItem(at: url(id))
  }

  /// All channels, by id (the order the dial walks).
  public func list() -> [Channel] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return names.filter { $0.hasSuffix(".json") }.sorted().compactMap { f in
      FileManager.default.contents(atPath: directory.appendingPathComponent(f).path).flatMap {
        (try? JSONValue.parse(String(decoding: $0, as: UTF8.self))).flatMap(Channel.init(json:))
      }
    }.sorted { $0.id < $1.id }
  }
}

/// A saved composition filed under a channel: what the plan needs to fit it without opening
/// the file (the engine reads its payload through `DJEngine.compositionPayload` when it plays).
public struct ChannelPoolEntry: Equatable, Sendable {
  /// The `CompositionStore` entry id.
  public var id: String
  public var name: String
  /// "composed" (an LLM-written roll: `dj_compose` / `dj_inspired`) or "library" (an import, or
  /// anything else saved).
  public var source: String
  public var tempo: Double?
  public var key: String?
  public var energy: Double?
  public var bars: Int?

  public static let sources = ["composed", "library"]

  public init(
    id: String, name: String = "", source: String = "composed", tempo: Double? = nil,
    key: String? = nil, energy: Double? = nil, bars: Int? = nil
  ) {
    self.id = id
    self.name = name.isEmpty ? id : name
    self.source = Self.sources.contains(source) ? source : "library"
    self.tempo = tempo
    self.key = key
    self.energy = energy
    self.bars = bars
  }

  /// A saved composition as a pool entry: rolls written by a model are composed, the rest library.
  public init(_ e: CompositionStore.Entry) {
    self.init(
      id: e.id, name: e.name, source: ["compose", "inspired"].contains(e.kind) ? "composed" : "library",
      tempo: e.tempo, key: e.key, energy: e.energy, bars: e.bars)
  }

  var info: CompositionInfo {
    CompositionInfo(id: id, name: name, energy: energy, key: key, tempo: tempo, bars: bars)
  }

  public var json: JSONValue {
    var o = JSONObject([("id", .string(id)), ("name", .string(name)), ("source", .string(source))])
    if let tempo { o["tempo"] = .number(tempo) }
    if let key { o["key"] = .string(key) }
    if let energy { o["energy"] = .number(energy) }
    if let bars { o["bars"] = .int(bars) }
    return .object(o)
  }

  public init?(json v: JSONValue?) {
    guard let v, let id = v["id"]?.string else { return nil }
    self.init(
      id: id, name: v["name"]?.string ?? "", source: v["source"]?.string ?? "library",
      tempo: v["tempo"]?.double, key: v["key"]?.string, energy: v["energy"]?.double,
      bars: v["bars"]?.int)
  }
}

/// A channel with its pool as the engine is handed it.
public struct ChannelTuning: Equatable, Sendable {
  public var channel: Channel
  public var pool: [ChannelPoolEntry]
  public init(_ channel: Channel, pool: [ChannelPoolEntry] = []) {
    self.channel = channel
    self.pool = pool
  }
}

/// The tuner's state on the engine (inside `AutoMixState`, so sessions and checkpoints carry it).
public struct ChannelState: Equatable, Sendable {
  public internal(set) var tuned: Channel?
  /// The pool as it was when tuned and as tracks were filed since: the plan reads only this, so a
  /// replay does not depend on the set's file.
  public internal(set) var pool: [ChannelPoolEntry] = []
  /// Pool entries already played, in order (a track plays once per tune).
  public internal(set) var played: [String] = []
  /// The dial was turned: this channel takes over at the next phrase boundary.
  public internal(set) var pending: ChannelTuning?
  /// Auto-mix was on before the first tune (tuning away puts it back as it was).
  public internal(set) var autoMixWasOn = false

  public init() {}

  var isDefault: Bool { tuned == nil && pending == nil }

  var json: JSONValue {
    var o = JSONObject()
    if let tuned { o["tuned"] = tuned.json }
    o["pool"] = .array(pool.map(\.json))
    o["played"] = .array(played.map { .string($0) })
    if let pending {
      o["pending"] = .object(
        JSONObject([("channel", pending.channel.json), ("pool", .array(pending.pool.map(\.json)))]))
    }
    if autoMixWasOn { o["wasOn"] = .bool(true) }
    return .object(o)
  }

  init(json v: JSONValue?) {
    guard let v, v.object != nil else { return }
    tuned = v["tuned"].flatMap(Channel.init(json:))
    pool = v["pool"]?.array?.compactMap { ChannelPoolEntry(json: $0) } ?? []
    played = v["played"]?.array?.compactMap(\.string) ?? []
    if let p = v["pending"], let c = p["channel"].flatMap(Channel.init(json:)) {
      pending = ChannelTuning(c, pool: p["pool"]?.array?.compactMap { ChannelPoolEntry(json: $0) } ?? [])
    }
    autoMixWasOn = v["wasOn"]?.bool ?? false
  }

  /// Entries of the pool not played yet.
  public var unplayed: [ChannelPoolEntry] {
    let done = Set(played)
    return pool.filter { !done.contains($0.id) }
  }
}

// MARK: - the rule

public enum ChannelPlan {
  /// Keeps a channel's draw apart from auto-mix's and Wander's on the same configuration.
  static let salt: UInt64 = 0xC4A7_7E1D_5EED_BA5E
  /// The kinds a generated pick may take: Wander's new-track moves.
  static let kinds = AutoMix.kinds

  /// Everything a pick reads.
  struct Input {
    var channel: Channel
    var pool: [ChannelPoolEntry]
    var played: Set<String>
    /// The playing track's share CID (a raw-nets one's too).
    var playingCID: String
    var n: Int
    /// The outgoing deck's tempo, key; nil when it has none (a pick then fits anywhere).
    var mixBPM: Double?
    var key: WanderKey?
    /// The deck's walk context (locks, voices); nil when it plays a raw-nets track (no spec to
    /// walk from): a generated pick then starts fresh from the channel.
    var context: WanderContext?
  }

  /// Hand-off `n`'s pick. A pure function of the input. nil only when the draw is empty:
  /// every generated move is locked and the pool had nothing.
  static func plan(_ i: Input) -> AutoMixPlan? {
    var rng = WanderRandom(
      base: WanderRandom.base(cid: "channel:\(i.channel.id):\(i.playingCID)") ^ salt, step: i.n)
    let source = drawSource(i.channel.sources, &rng)
    if source != "generated", let p = poolPick(i, source: source) { return p }
    return generated(i, &rng, fellBack: source != "generated")
  }

  /// One weighted draw among the sources with weight (always consumes one value, so a pool miss
  /// and a generated pick draw the same rest of the stream).
  static func drawSource(_ s: ChannelSources, _ rng: inout WanderRandom) -> String {
    let table = [("generated", s.generated), ("composed", s.composed), ("library", s.library)]
    var r = rng.int(max(1, s.total))
    for (name, w) in table {
      r -= w
      if r < 0 { return name }
    }
    return "generated"
  }

  // MARK: pool

  enum Fit: Equatable {
    case blend(mult: Double)
    case cut
    case no
  }

  /// How a track at `tempo` meets the playing `mix` tempo and the channel's window.
  static func tempoFit(_ tempo: Double?, mix: Double?, _ ch: Channel) -> Fit {
    if let t = tempo {
      if let lo = ch.tempoMin, t < lo { return .no }
      if let hi = ch.tempoMax, t > hi { return .no }
    }
    guard let t = tempo, t > 0, let mix, mix > 0 else { return .blend(mult: 1) }
    let m = Deck.tempoMatch(base: t, target: mix)
    if !m.clamped { return .blend(mult: m.mult) }
    return ch.cuts ? .cut : .no
  }

  /// Does a key (a pool entry's "A minor") sit inside the channel's key rule next to the playing one?
  static func keyFits(_ key: String?, playing: String?, _ ch: Channel) -> Bool {
    switch ch.key {
    case .free: return true
    case .fifths:
      guard let key, let playing, let d = SetPlanner.keyDistance(playing, key) else { return true }
      return d <= 1
    case .pinned(let root, let scale):
      guard let key, let d = SetPlanner.keyDistance("\(root) \(scale)", key) else { return true }
      return d == 0
    }
  }

  static func keyLabel(_ k: WanderKey?) -> String? {
    k.map { "\(AutoMix.pitchNames[(($0.rootPC % 12) + 12) % 12]) \($0.scale)" }
  }

  /// The next fitting unplayed entry of `source`: the cheapest by `SetPlanner.cost` against the
  /// channel's energy target, the playing tempo and key; a cut costs one more than a blend.
  static func poolPick(_ i: Input, source: String) -> AutoMixPlan? {
    let slot = SetPlanSlot(
      label: "channel", energy: i.channel.energy.target(handoff: i.n), bpm: i.mixBPM,
      key: keyLabel(i.key))
    var best: (entry: ChannelPoolEntry, cost: Double, fit: Fit)?
    for e in i.pool where e.source == source && !i.played.contains(e.id) {
      let fit = tempoFit(e.tempo, mix: i.mixBPM, i.channel)
      guard fit != .no, keyFits(e.key, playing: slot.key, i.channel) else { continue }
      let cost = SetPlanner.cost(slot, e.info) + (fit == .cut ? 1 : 0)
      if best == nil || (cost, e.id) < (best!.cost, best!.entry.id) { best = (e, cost, fit) }
    }
    guard let b = best else { return nil }
    let cut = b.fit == .cut
    var detail = "\(source): \(b.entry.name)"
    if let t = b.entry.tempo { detail += " · \(Int(t.rounded())) BPM" }
    if cut { detail += " · cut" }
    return AutoMixPlan(
      n: i.n, spec: nil, kind: source, detail: detail, from: i.playingCID,
      composition: b.entry.id, cut: cut)
  }

  // MARK: generated

  static func generated(_ i: Input, _ rng: inout WanderRandom, fellBack: Bool) -> AutoMixPlan? {
    let ch = i.channel
    let lockedKey = i.context?.locked("key") ?? false
    var spec: TrackSpec
    var kind: String
    var detail: String
    if var c = i.context, !c.isRaw {
      c.genres = ch.genres.isEmpty ? nil : Set(ch.genres)
      constrain(&c.voices, to: ch.instruments)
      let inChannel = ch.genres.isEmpty || ch.genres.contains(c.spec.genre)
      if !inChannel, !c.locked("genre") {
        // the playing track is outside the channel: the first pick brings it in
        let g = pickGenre(ch, mix: i.mixBPM, &rng)
        spec = freshSpec(genre: g, ch, &rng, from: c.spec)
        Wander.carry(c, &spec, sameGenre: false)
        kind = "genre"
        detail = "\(c.spec.genre) → \(g) · seed \(Wander.seedText(spec.seed)) · into \(ch.id)"
      } else {
        let allowed = Wander.kinds(c).filter(kinds.contains)
        guard let p = Wander.plan(c, random: &rng, kinds: allowed), case .swap(let s) = p.action
        else { return nil }
        spec = s
        kind = p.kind.rawValue
        detail = p.detail
      }
    } else {
      let g = pickGenre(ch, mix: i.mixBPM, &rng)
      spec = freshSpec(genre: g, ch, &rng, from: nil)
      kind = "generated"
      detail = "\(g) · seed \(Wander.seedText(spec.seed))"
    }
    finish(&spec, ch, key: lockedKey ? nil : i.key, &rng, detail: &detail)
    var cut = false
    if let mix = i.mixBPM {
      let m = Deck.tempoMatch(base: Wander.bpm(of: spec), target: mix)
      cut = m.clamped && ch.cuts
    }
    if cut { detail += " · cut" }
    if fellBack { detail += " · pool empty" }
    return AutoMixPlan(
      n: i.n, spec: spec, kind: kind, detail: detail, from: i.playingCID, cut: cut)
  }

  /// A channel's instrument lists as the options of the voices that play those roles.
  static func constrain(_ voices: inout [WanderVoice], to lists: [String: [String]]) {
    for k in voices.indices {
      for role in voices[k].roles {
        if let allowed = lists[role] {
          voices[k].options = allowed
          break
        }
      }
    }
  }

  /// A genre of the channel for a track starting fresh: the ones the pitch fader reaches from
  /// the mix tempo first, else the nearest in tempo.
  static func pickGenre(_ ch: Channel, mix: Double?, _ rng: inout WanderRandom) -> String {
    let t = BeatsTables.shared
    var all = (ch.genres.isEmpty ? t.genreIDs : ch.genres).filter { t.genres[$0] != nil }.sorted()
    if all.isEmpty { all = t.genreIDs.sorted() }
    if case .pinned(_, let scale) = ch.key {
      let same = all.filter { scaleMatches(t.genres[$0]?.scaleName, scale) }
      if !same.isEmpty { all = same }
    }
    func bpm(_ g: String) -> Double {
      var b = t.genres[g]?.bpm ?? 120
      if let lo = ch.tempoMin { b = max(b, lo) }
      if let hi = ch.tempoMax { b = min(b, hi) }
      return b
    }
    guard let mix, mix > 0 else { return rng.pick(all) }
    let reach = all.filter { !Deck.tempoMatch(base: bpm($0), target: mix).clamped }
    if !reach.isEmpty { return rng.pick(reach) }
    return all.min { (abs(log(bpm($0) / mix)), $0) < (abs(log(bpm($1) / mix)), $1) } ?? all[0]
  }

  static func freshSpec(genre: String, _ ch: Channel, _ rng: inout WanderRandom, from: TrackSpec?)
    -> TrackSpec
  {
    var extra = from?.extra ?? JSONObject()
    extra["bpm"] = nil
    extra["keyOffset"] = nil
    let structure =
      ch.structure.isEmpty ? (from?.structure ?? "standard") : ch.structure[rng.int(ch.structure.count)]
    return TrackSpec(
      genre: genre, seed: Double(rng.int(999_999) + 1), structure: structure,
      cohesion: from?.cohesion ?? "v2", extra: extra)
  }

  /// The channel's constraints on a spec the walk (or a fresh draw) made: structure, the picked
  /// instruments, palette, tempo window, key.
  static func finish(
    _ s: inout TrackSpec, _ ch: Channel, key: WanderKey?, _ rng: inout WanderRandom,
    detail: inout String
  ) {
    if !ch.structure.isEmpty, !ch.structure.contains(s.structure ?? "") {
      s.structure = ch.structure[rng.int(ch.structure.count)]
    }
    if !ch.instruments.isEmpty { pinInstruments(&s, ch.instruments, &rng) }
    if let p = ch.palette, let id = SoundPalette.normalized(p), s.palette != id {
      let channels = s.project().channels
      if case .net(let next)? = DeckSourceDescriptor.net(s).withPalette(id, channels: channels) {
        s = next
      }
    }
    var bpm = Wander.bpm(of: s)
    if let lo = ch.tempoMin, bpm < lo { bpm = lo }
    if let hi = ch.tempoMax, bpm > hi { bpm = hi }
    if bpm != Wander.bpm(of: s) { s.extra["bpm"] = .number(bpm.rounded()) }
    guard let g = BeatsTables.shared.genres[s.genre] else { return }
    switch ch.key {
    case .free: break
    case .fifths:
      if let k = AutoMix.pinKey(&s, to: key, &rng) { detail += " · \(k)" }
    case .pinned(let root, let scale):
      if scaleMatches(g.scaleName, scale), let pc = pitchClass(root) {
        var offset = ((pc - g.rootNote % 12) % 12 + 12) % 12
        if offset > 6 { offset -= 12 }
        s.extra["keyOffset"] = .number(Double(offset))
        detail += " · key \(AutoMix.pitchNames[pc])"
      }
    }
  }

  /// Each listed role plays one of its channel's instruments: the one the spec already carries
  /// if it is allowed, else a draw from the list (a single entry: that one).
  static func pinInstruments(
    _ s: inout TrackSpec, _ lists: [String: [String]], _ rng: inout WanderRandom
  ) {
    let project = s.project()
    for role in lists.keys.sorted() {
      guard let names = lists[role], !names.isEmpty, let ch = Wander.channel(of: role, in: project)
      else { continue }
      let current = s.layers["tracks"]?.object?["\(ch)"]?["instrument"]?.string
      if let current, names.contains(current) { continue }
      Wander.setInstrument(&s, names.count == 1 ? names[0] : rng.pick(names), channel: ch)
    }
  }

  /// Does a genre's scale ("MinorScale") fit the name a channel gives ("minor", "Minor", "MinorScale")?
  static func scaleMatches(_ genreScale: String?, _ wanted: String) -> Bool {
    guard let g = genreScale?.lowercased() else { return false }
    let w = wanted.lowercased().replacingOccurrences(of: "scale", with: "")
    return !w.isEmpty && (g == w || g == w + "scale")
  }

  /// "A" → 9, "F#" / "F♯" → 6, "Bb" / "B♭" → 10; nil when it is not a note name.
  static func pitchClass(_ name: String) -> Int? {
    let s = name.trimmingCharacters(in: .whitespaces)
    guard let first = s.first,
      let base = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][String(first).uppercased()]
    else { return nil }
    let rest = s.dropFirst()
    if rest.isEmpty { return base }
    if rest == "#" || rest == "♯" { return (base + 1) % 12 }
    if rest == "b" || rest == "♭" { return (base + 11) % 12 }
    return nil
  }
}
