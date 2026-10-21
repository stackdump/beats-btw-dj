import Testing

@testable import DJCore

/// A channel of three near-tempo genres, to hop between.
func houseChannel(_ tweak: (inout Channel) -> Void = { _ in }) -> Channel {
  var c = Channel(
    id: "deep-house", name: "Deep house", genres: ["house", "techno", "garage"], tempoMin: 120,
    tempoMax: 135, structure: ["standard"])
  tweak(&c)
  return c
}

/// The definition, the store, the pokes' codecs.
struct ChannelModelTests {
  @Test func aChannelRoundTripsThroughJSON() throws {
    let c = Channel(
      id: "bossa-nylon", name: "Bossa on nylon", genres: ["bossa", "jazz"],
      instruments: ["melody": ["nylon-guitar", "flute"], "bass": ["upright"]], palette: "acoustic",
      tempoMin: 80, tempoMax: 110, key: .pinned(root: "A", scale: "minor"), energy: .arc(tracks: 6),
      structure: ["standard", "extended"],
      sources: ChannelSources(generated: 2, composed: 3, library: 1), layers: true,
      pool: "bossa-pool", cuts: true)
    #expect(Channel(json: c.json) == c)
    let text = c.json.canonicalJS
    #expect(Channel(json: try JSONValue.parse(text)) == c)
    // a request in words: only the name and a genre are needed
    let minimal = try #require(Channel(json: try JSONValue.parse(#"{"name":"Rave + Industrial","genres":["edm"]}"#)))
    #expect(minimal.id == "rave-industrial" && minimal.name == "Rave + Industrial")
    #expect(minimal.sources == ChannelSources() && minimal.key == .free && minimal.energy == .flat)
    #expect(minimal.poolSet == "rave-industrial" && c.poolSet == "bossa-pool")
    #expect(Channel(json: try JSONValue.parse("{}")) == nil)
  }

  @Test func problemsNameTheThingAndTheChoices() {
    #expect(houseChannel().problems().isEmpty)
    let bad = Channel(
      id: "x", genres: ["nope"], instruments: ["melody": []], palette: "nope", tempoMin: 150,
      tempoMax: 100, key: .pinned(root: "H", scale: "minor"), energy: .arc(tracks: 1),
      structure: ["nope"])
    let p = bad.problems().joined(separator: "\n")
    for needle in [
      "unknown genre `nope`", "instruments.melody", "unknown palette", "tempo.min is above",
      "unknown structure", "key.root `H`", "arc needs",
    ] {
      #expect(p.contains(needle), "\(needle) in \(p)")
    }
  }

  @Test func theStoreSavesListsFindsAndDeletes() throws {
    let store = temporaryChannelStore()
    defer { removeChannelStore(store) }
    #expect(store.list().isEmpty)
    let a = houseChannel()
    var b = houseChannel()
    b.id = "acid-trance"
    b.name = "Acid trance"
    b.genres = ["trance"]
    let path = try store.save(a)
    try store.save(b)
    #expect(path.lastPathComponent == "deep-house.json")
    #expect(store.list().map(\.id) == ["acid-trance", "deep-house"], "by id: the order the dial walks")
    #expect(try store.load("deep-house") == a)
    #expect(try store.find("acid").id == "acid-trance", "any unique part of an id or name")
    #expect(throws: ChannelStore.StoreError.self) { try store.find("e") }  // two hits
    #expect(throws: ChannelStore.StoreError.self) { try store.load("nope") }
    var invalid = a
    invalid.genres = ["nope"]
    #expect(throws: ChannelStore.StoreError.self) { try store.save(invalid) }
    #expect(store.list().count == 2, "an invalid channel is not written")
    try store.delete("deep-house")
    #expect(store.list().map(\.id) == ["acid-trance"])
    #expect(throws: ChannelStore.StoreError.self) { try store.delete("deep-house") }
  }

  @Test func theDefaultDirectoryFollowsTheEnvironmentVariable() {
    // read at call time, never cached; without the variable the app's own folder
    #expect(channelDefaultDirectoryIsRight())
  }

  @Test func theNewPokesRoundTripAndAreInTheOpList() throws {
    let entry = ChannelPoolEntry(
      id: "20261021-x-ab12cd34", name: "X", source: "composed", tempo: 126, key: "A minor",
      energy: 0.7, bars: 32)
    let actions: [DeckAction] = [
      .tune(channel: houseChannel(), pool: [entry]), .tune(channel: nil, pool: []),
      .channelStep(delta: 1), .channelStep(delta: -1), .channelAdd(entry: entry),
    ]
    for a in actions {
      #expect(DeckAction(json: a.json) == a, "\(a.json.canonicalJS)")
      #expect(DeckAction.jsonOps.contains(a.json["op"]!.string!))
      #expect(DeckAction(json: try JSONValue.parse(a.json.canonicalJS)) == a)
    }
    // minimal forms decode (the op list is held to that): a bare tune is tuning away
    #expect(DeckAction(json: try JSONValue.parse(#"{"op":"tune"}"#)) == .tune(channel: nil, pool: []))
    #expect(DeckAction(json: try JSONValue.parse(#"{"op":"channelStep"}"#)) == .channelStep(delta: 1))
    #expect(DeckAction(json: try JSONValue.parse(#"{"op":"channelAdd"}"#)) == nil)
  }

  @Test func theStateRoundTripsThroughTheSessionAndCheckpoint() throws {
    var s = AutoMixState()
    #expect(s.isSessionDefault)
    s.channel = ChannelState()
    let state = try tunedState()
    #expect(!state.isSessionDefault)
    let back = AutoMixState(json: state.checkpointJSON)
    #expect(back.channel == state.channel)
    #expect(AutoMixState(start: state.sessionJSON).channel == state.channel)
    #expect(state.channel.unplayed.map(\.id) == ["b"], "a was played")
  }

  func tunedState() throws -> AutoMixState {
    let engine = try DJEngine(decks: ["A", "B"], offline: true, sampleRate: 22_050)
    engine.tune(
      houseChannel(), pool: [ChannelPoolEntry(id: "a", tempo: 126), ChannelPoolEntry(id: "b")])
    engine.autoMix.channel.played = ["a"]
    engine.tune(
      houseChannel { $0.id = "other" }, pool: [])  // pending: waits for a phrase boundary
    return engine.autoMix
  }
}

/// The rule, as a pure function.
struct ChannelPlanTests {
  func input(
    _ ch: Channel, pool: [ChannelPoolEntry] = [], played: Set<String> = [], n: Int = 0,
    mix: Double? = 128, key: WanderKey? = nil, cid: String = "cid-1"
  ) -> ChannelPlan.Input {
    ChannelPlan.Input(
      channel: ch, pool: pool, played: played, playingCID: cid, n: n, mixBPM: mix, key: key,
      context: nil)
  }

  let pool = [
    ChannelPoolEntry(id: "a", name: "A", source: "composed", tempo: 128, key: "A minor", energy: 0.6),
    ChannelPoolEntry(id: "b", name: "B", source: "composed", tempo: 124, key: "E minor", energy: 0.9),
    ChannelPoolEntry(id: "c", name: "C", source: "composed", tempo: 200, key: "A minor", energy: 0.6),
    ChannelPoolEntry(id: "d", name: "D", source: "library", tempo: 126, key: "A minor", energy: 0.6),
  ]

  @Test func aPoolPickIsTheCheapestUnplayedFit() throws {
    var ch = houseChannel()
    ch.sources = ChannelSources(generated: 0, composed: 1)
    let key = WanderKey(scale: "MinorScale", rootPC: 9, offset: 0)
    let first = try #require(ChannelPlan.plan(input(ch, pool: pool, key: key)))
    #expect(first.kind == "composed" && first.composition == "a" && first.spec == nil && !first.cut)
    let second = try #require(
      ChannelPlan.plan(input(ch, pool: pool, played: ["a"], n: 1, key: key)))
    #expect(second.composition == "b", "the next unplayed; c (200 BPM) is outside the window")
    let none = try #require(
      ChannelPlan.plan(input(ch, pool: pool, played: ["a", "b"], n: 2, key: key)))
    #expect(none.composition == nil && none.spec != nil, "a pool miss falls back to generated")
    #expect(none.detail.hasSuffix("pool empty"), "\(none.detail)")
  }

  @Test func aTrackTheFaderCannotReachIsACutOrNotTakenAtAll() throws {
    var ch = houseChannel()
    ch.sources = ChannelSources(generated: 0, composed: 1)
    ch.tempoMin = 100
    ch.tempoMax = 210
    let far = [pool[2]]  // 200 BPM against a 128 mix
    let blend = try #require(ChannelPlan.plan(input(ch, pool: far)))
    #expect(blend.composition == nil, "no cuts: not for a blend, generated instead")
    ch.cuts = true
    let cut = try #require(ChannelPlan.plan(input(ch, pool: far)))
    #expect(cut.composition == "c" && cut.cut && cut.detail.hasSuffix("cut"), "\(cut.detail)")
    // a blend that fits beats a cut
    let both = try #require(ChannelPlan.plan(input(ch, pool: far + [pool[0]])))
    #expect(both.composition == "a" && !both.cut)
    // half and double time are reachable on the fader
    ch.tempoMin = 50
    let half = ChannelPoolEntry(id: "h", source: "composed", tempo: 64)
    let h = try #require(ChannelPlan.plan(input(ch, pool: [half])))
    #expect(h.composition == "h" && !h.cut)
  }

  @Test func theKeyRuleFiltersThePool() throws {
    var ch = houseChannel()
    ch.sources = ChannelSources(generated: 0, composed: 1)
    let key = WanderKey(scale: "MinorScale", rootPC: 9, offset: 0)  // A minor
    ch.key = .pinned(root: "A", scale: "minor")
    let pinned = try #require(ChannelPlan.plan(input(ch, pool: [pool[1], pool[0]], key: key)))
    #expect(pinned.composition == "a", "E minor is not the pinned A minor")
    ch.key = .fifths
    let fifths = try #require(ChannelPlan.plan(input(ch, pool: [pool[1]], key: key)))
    #expect(fifths.composition == "b", "E minor is a fifth from A minor")
    ch.key = .pinned(root: "D", scale: "major")
    let miss = try #require(ChannelPlan.plan(input(ch, pool: [pool[0]], key: key)))
    #expect(miss.composition == nil, "nothing in D major")
  }

  @Test func theEnergyShapeAimsThePick() throws {
    var ch = houseChannel()
    ch.sources = ChannelSources(generated: 0, composed: 1)
    let two = [
      ChannelPoolEntry(id: "calm", source: "composed", tempo: 128, energy: 0.35),
      ChannelPoolEntry(id: "peak", source: "composed", tempo: 128, energy: 0.95),
    ]
    ch.energy = .arc(tracks: 5)
    #expect(ChannelPlan.plan(input(ch, pool: two, n: 0))?.composition == "calm")
    #expect(ChannelPlan.plan(input(ch, pool: two, n: 2))?.composition == "peak", "the middle of the arc")
    ch.energy = .rise
    #expect(ChannelPlan.plan(input(ch, pool: two, n: 9))?.composition == "peak")
    #expect(ChannelEnergy.flat.target(handoff: 7) == 0.6)
    #expect(ChannelEnergy.arc(tracks: 5).target(handoff: 5) == ChannelEnergy.arc(tracks: 5).target(handoff: 0))
  }

  @Test func sourcesAreDrawnByWeightAndReadOnlyTheirOwnEntries() throws {
    var ch = houseChannel()
    ch.sources = ChannelSources(generated: 1, composed: 1, library: 2)
    var seen: [String: Int] = [:]
    for n in 0..<200 {
      let plan = try #require(ChannelPlan.plan(input(ch, pool: pool, n: n, cid: "cid-\(n % 5)")))
      let kind = plan.composition == nil ? "generated" : plan.kind
      seen[kind, default: 0] += 1
      if let id = plan.composition {
        #expect(pool.first { $0.id == id }?.source == plan.kind, "a library pick is a library entry")
      }
    }
    #expect(seen["generated", default: 0] > 20 && seen["composed", default: 0] > 20)
    #expect(seen["library", default: 0] > seen["composed", default: 0], "weight 2 against 1")
    ch.sources = ChannelSources(generated: 1)
    #expect(ChannelPlan.plan(input(ch, pool: pool))?.composition == nil, "generated only")
  }

  @Test func theDrawIsAPureFunctionOfChannelCIDAndCounter() throws {
    var ch = houseChannel()
    ch.sources = ChannelSources(generated: 1, composed: 1)
    for n in 0..<8 {
      let a = ChannelPlan.plan(input(ch, pool: pool, n: n))
      let b = ChannelPlan.plan(input(ch, pool: pool, n: n))
      #expect(a == b)
    }
    let picks = (0..<8).compactMap { ChannelPlan.plan(input(ch, pool: pool, n: $0)) }
    #expect(Set(picks.map(\.detail)).count > 3, "the counter moves the pick")
    let other = (0..<8).compactMap {
      ChannelPlan.plan(input(ch, pool: pool, n: $0, cid: "another"))
    }
    #expect(picks != other, "so does the playing track")
    var renamed = ch
    renamed.id = "other-station"
    let third = (0..<8).compactMap { ChannelPlan.plan(input(renamed, pool: pool, n: $0)) }
    #expect(picks != third, "and the channel")
  }

  @Test func aFreshGeneratedPickStaysInsideTheChannel() throws {
    var ch = houseChannel()
    ch.instruments = ["melody": ["supersaw"], "bass": ["acid", "sub-bass"]]
    ch.palette = nil
    ch.tempoMin = 126
    ch.tempoMax = 132
    for n in 0..<24 {
      let plan = try #require(ChannelPlan.plan(input(ch, n: n, cid: "cid-\(n)")))
      let spec = try #require(plan.spec)
      #expect(ch.genres.contains(spec.genre), "\(spec.genre)")
      #expect(spec.structure == "standard")
      let bpm = Wander.bpm(of: spec)
      #expect(bpm >= 126 && bpm <= 132, "\(spec.genre) \(bpm)")
      let project = spec.project()
      #expect(project.tempo == bpm, "the compose honours the tempo override")
      func instrument(_ role: String) -> String? {
        Wander.channel(of: role, in: project).flatMap { c in
          project.nets.values.first { $0.track.channel == c }?.track.instrument
        }
      }
      #expect(instrument("melody") == "supersaw", "melody is locked to its one entry")
      #expect(["acid", "sub-bass"].contains(instrument("bass") ?? ""), "\(instrument("bass") ?? "-")")
    }
  }

  @Test func aPinnedKeyMovesTheGenreToIt() throws {
    var ch = houseChannel { $0.genres = ["trance", "techno", "edm"] }
    ch.key = .pinned(root: "C", scale: "minor")
    for n in 0..<12 {
      let spec = try #require(ChannelPlan.plan(input(ch, n: n, mix: nil))?.spec)
      let g = try #require(BeatsTables.shared.genres[spec.genre])
      #expect(ChannelPlan.scaleMatches(g.scaleName, "minor"), "techno (major) is passed over")
      let pc = (g.rootNote + (spec.pinnedKeyOffset ?? 0) + 12) % 12
      #expect(pc == 0, "\(spec.genre) plays in C")
    }
    #expect(ChannelPlan.pitchClass("F#") == 6 && ChannelPlan.pitchClass("Bb") == 10)
    #expect(ChannelPlan.pitchClass("H") == nil)
  }
}
