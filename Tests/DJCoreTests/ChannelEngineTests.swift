import Testing

@testable import DJCore

private let rate = 22_050.0

/// A rolled-out composition (a raw-nets envelope) at `tempo`: four bars of kick and bass.
func channelRoll(_ name: String, tempo: Double) throws -> JSONValue {
  try PianoRoll.envelope(
    JSONValue.parse(
      """
      {"name":"\(name)","tempo":\(tempo),"steps":64,"parts":{
        "kick":{"every":4,"notes":[[0]]},
        "snare":{"every":8,"notes":[[4]]},
        "bass":{"every":16,"notes":[[0,36,8,100],[8,43,8,100]]}}}
      """))
}

/// A channel tuned on an offline two-deck rig whose deck A plays a house loop.
@MainActor
struct ChannelEngineTests {
  func rig(
    _ ch: Channel = houseChannel(), pool: [ChannelPoolEntry] = [], record: Bool = false,
    payloads: [String: JSONValue] = [:], tune: Bool = true
  ) throws -> AutoMixRig {
    let r = try AutoMixRig(TrackSpec(genre: "house", seed: 42), record: record)
    r.dj.compositionPayload = { payloads[$0] }
    if tune { r.dj.perform(.tune(channel: ch, pool: pool)) }
    return r
  }

  func play(_ r: AutoMixRig) throws {
    r.dj.perform(.play(deck: "A", on: true))
    try r.run(blocks: 4)
  }

  func handOff(_ r: AutoMixRig) throws {
    r.dj.perform(.autoMixNow)
    #expect(try r.run(until: { r.dj.autoMix.log.count == 1 }))
    try r.run(blocks: 40)
  }

  @Test func tuningTurnsAutoMixOnAndTuningAwayPutsItBack() throws {
    let r = try rig(tune: false)
    defer { r.stop() }
    r.dj.perform(.tune(channel: houseChannel(), pool: []))
    #expect(r.dj.autoMix.settings.on && r.dj.autoMix.channel.tuned?.id == "deep-house")
    r.dj.perform(.tune(channel: nil, pool: []))
    #expect(!r.dj.autoMix.settings.on && r.dj.autoMix.channel.tuned == nil)
    // by hand first: tuning away leaves it as configured
    r.dj.perform(.autoMix(on: true, bars: 16, every: 4))
    r.dj.perform(.tune(channel: houseChannel(), pool: []))
    r.dj.perform(.tune(channel: nil, pool: []))
    #expect(r.dj.autoMix.settings == AutoMixSettings(on: true, bars: 16, every: 4))
    #expect(r.dj.autoMix.channel.isDefault)
    // the bars and phrases the performer set still apply under the channel
    r.dj.perform(.tune(channel: houseChannel(), pool: []))
    #expect(r.dj.autoMix.settings == AutoMixSettings(on: true, bars: 16, every: 4))
  }

  @Test func theDialTakesOverAtThePhraseBoundaryAndPausesTheChannel() throws {
    let two = [
      ChannelTuning(houseChannel()),
      ChannelTuning(houseChannel { $0.id = "zz-second"; $0.name = "Second" }),
    ]
    let r = try rig()
    defer { r.stop() }
    r.dj.channelCatalog = { two }
    try play(r)
    try r.run(blocks: 300)
    r.dj.perform(.channelStep(delta: 1))
    #expect(r.dj.autoMix.channel.tuned?.id == "deep-house", "not yet")
    #expect(r.dj.autoMix.channel.pending?.channel.id == "zz-second")
    #expect(r.dj.autoMix.paused, "the dial pauses the channel's own moves")
    var atBar: Int?
    #expect(
      try r.run(until: {
        if r.dj.autoMix.channel.tuned?.id == "zz-second" { atBar = r.a.wave.tick / 16 }
        return atBar != nil
      }))
    #expect(atBar.map { $0 % AutoMix.phraseBars == 0 } == true, "on a phrase boundary: \(atBar ?? -1)")
    #expect(r.dj.autoMix.channel.pending == nil && r.dj.autoMix.channel.played.isEmpty)
    // the dial walks the list like a radio's: round the end, and back
    r.dj.perform(.channelStep(delta: 1))
    #expect(r.dj.autoMix.channel.pending?.channel.id == "deep-house")
    r.dj.perform(.channelStep(delta: -1))
    #expect(
      r.dj.autoMix.channel.pending == nil && r.dj.autoMix.channel.tuned?.id == "zz-second",
      "back from the one it is heading to is the one it is on: the change is called off")
    // without a catalog (or channels) the dial does nothing
    r.dj.perform(.channelStep(delta: 1))
    #expect(r.dj.autoMix.channel.pending?.channel.id == "deep-house")
    r.dj.channelCatalog = nil
    r.dj.perform(.channelStep(delta: 1))
    #expect(r.dj.autoMix.channel.pending?.channel.id == "deep-house")
  }

  @Test func aGeneratedHandOffIsTheChannelsPickAndStaysInside() throws {
    let r = try rig()
    defer { r.stop() }
    try play(r)
    r.dj.perform(.autoMixNow)
    #expect(try r.run(until: { r.dj.autoMix.run != nil }))
    let plan = try #require(r.dj.autoMix.run?.plan)
    let spec = try #require(plan.spec)
    #expect(["seed", "instrument", "genre"].contains(plan.kind) && plan.composition == nil)
    #expect(spec.structure == "standard" || spec.structure == r.a.currentSpec?.structure)
    #expect(houseChannel().genres.contains(spec.genre))
    #expect(try r.run(until: { r.dj.autoMix.run == nil }))
    #expect(r.b.playing && !r.a.playing && r.b.currentSpec == spec)
    // the same pick from the same state, on a fresh engine
    let again = try rig()
    defer { again.stop() }
    try play(again)
    again.dj.autoMix.handoffs = 0
    let c = try #require(again.dj.channelPlan(out: again.a, inc: again.b))
    #expect(c.spec == spec && c.kind == plan.kind && c.detail == plan.detail)
  }

  @Test func theWalkNeverLeavesTheChannel() throws {
    let r = try rig(
      houseChannel {
        $0.instruments = ["melody": ["supersaw"]]
        $0.tempoMin = 124
        $0.tempoMax = 132
      })
    defer { r.stop() }
    try play(r)
    for n in 0..<16 {
      r.dj.autoMix.handoffs = n
      let p = try #require(r.dj.channelPlan(out: r.a, inc: r.b))
      let spec = try #require(p.spec)
      #expect(r.dj.autoMix.channel.tuned?.genres.contains(spec.genre) == true, "\(spec.genre)")
      let bpm = Wander.bpm(of: spec)
      #expect(bpm >= 124 && bpm <= 132, "\(spec.genre) \(bpm)")
      let project = spec.project()
      let melody = Wander.channel(of: "melody", in: project)
      #expect(
        project.nets.values.first { $0.track.channel == melody }?.track.instrument == "supersaw",
        "hand-off \(n): melody locked")
    }
  }

  @Test func theLocksOfBothDecksStillHold() throws {
    let r = try rig()
    defer { r.stop() }
    try play(r)
    r.dj.perform(.wanderLock(deck: "B", dimension: "genre", on: true))  // the idle deck's lock counts
    for n in 0..<10 {
      r.dj.autoMix.handoffs = n
      let spec = try #require(r.dj.channelPlan(out: r.a, inc: r.b)?.spec)
      #expect(spec.genre == "house", "no genre hop under a genre lock: \(spec.genre)")
    }
  }

  @Test func aTrackOutsideTheChannelIsBroughtIn() throws {
    let r = try AutoMixRig(TrackSpec(genre: "dnb", seed: 7))
    defer { r.stop() }
    r.dj.perform(.tune(channel: houseChannel(), pool: []))
    r.dj.perform(.play(deck: "A", on: true))
    try r.run(blocks: 4)
    let p = try #require(r.dj.channelPlan(out: r.a, inc: r.b))
    #expect(p.kind == "genre" && p.detail.contains("into deep-house"), "\(p.detail)")
    #expect(houseChannel().genres.contains(try #require(p.spec).genre))
    #expect(p.cut == false, "no cuts allowed: the fader does what it can")
    // with cuts allowed 174 → 128 BPM is a cut
    r.dj.perform(.tune(channel: houseChannel { $0.id = "deep-house"; $0.cuts = true }, pool: []))
    let q = try #require(r.dj.channelPlan(out: r.a, inc: r.b))
    #expect(q.cut)
  }

  @Test func aChannelHandOffReplaysToTheByte() throws {
    let r = try rig(record: true)
    defer { r.stop() }
    r.keepAudio = true
    try play(r)
    r.dj.perform(.autoMixNow)
    #expect(try r.run(until: { r.dj.autoMix.log.count == 1 }))
    try r.run(blocks: 200)
    let session = r.recorder!.finish()
    let actions = session.events.compactMap { e -> DeckAction? in
      if case .action(let a) = e.kind { return a }
      return nil
    }
    #expect(actions == [.tune(channel: houseChannel(), pool: []), .play(deck: "A", on: true), .autoMixNow])
    let back = try Session.decode(session.canonical, cid: session.cid)
    #expect(back == session)
    let x = try SessionPlayer(session: back).render()
    #expect(sameSamples(x.left, r.left) == .identical, "the replay is the live set")
    #expect(sameSamples(x.right, r.right) == .identical, "the replay is the live set")
  }

  // MARK: pool sources

  @Test func aComposedPickPlaysTheSavedTrackAndAPoolMissFallsBack() throws {
    let entry = ChannelPoolEntry(id: "roll-1", name: "Roll 1", source: "composed", tempo: 128)
    var ch = houseChannel()
    ch.sources = ChannelSources(generated: 0, composed: 1)
    let r = try rig(ch, pool: [entry], payloads: ["roll-1": try channelRoll("Roll 1", tempo: 128)])
    defer { r.stop() }
    try play(r)
    try handOff(r)
    let first = try #require(r.dj.autoMix.log.first)
    #expect(first.kind == "composed" && first.spec == nil && first.to == "B")
    #expect(r.b.currentSpec == nil && r.b.currentRawNets != nil && r.b.playing && !r.a.playing)
    #expect(r.dj.autoMix.channel.played == ["roll-1"])
    #expect(r.b.wave.latest?.songRests.mask(at: 0) == MixOutTail.restMask, "drums-forward in")
    // the pool is spent: the next hand-off, from a raw track, is a fresh generated pick
    r.dj.perform(.autoMixNow)
    #expect(try r.run(until: { r.dj.autoMix.log.count == 2 }))
    let second = try #require(r.dj.autoMix.log.last)
    #expect(second.kind == "generated" && second.to == "A")
    #expect(ch.genres.contains(try #require(second.spec).genre))
    #expect(second.n == 1)
  }

  @Test func anUnreadableCompositionIsStruckAndTheDrawGoesOn() throws {
    let entry = ChannelPoolEntry(id: "gone", source: "composed", tempo: 128)
    var ch = houseChannel()
    ch.sources = ChannelSources(generated: 0, composed: 1)
    let r = try rig(ch, pool: [entry], payloads: [:])
    defer { r.stop() }
    try play(r)
    let p = try #require(r.dj.channelPlan(out: r.a, inc: r.b))
    #expect(p.composition == nil && p.spec != nil)
  }

  @Test func aTooFarTempoIsAPhraseEndCutNotABlend() throws {
    let entry = ChannelPoolEntry(id: "fast", name: "Fast", source: "composed", tempo: 190)
    var ch = houseChannel { $0.tempoMin = 100; $0.tempoMax = 200; $0.cuts = true }
    ch.sources = ChannelSources(generated: 0, composed: 1)
    let r = try rig(ch, pool: [entry], payloads: ["fast": try channelRoll("Fast", tempo: 190)])
    defer { r.stop() }
    try play(r)
    r.dj.perform(.autoMixNow)
    #expect(try r.run(until: { r.dj.autoMix.run != nil }))
    let run = try #require(r.dj.autoMix.run)
    #expect(run.plan.cut && run.plan.composition == "fast")
    #expect(r.dj.channelStatus.contains("cut"))
    let h = run.handoffBar
    let aTempo = r.a.effectiveBPM
    #expect(try r.run(until: { r.dj.autoMix.run == nil }))
    #expect(r.dj.autoMix.log.count == 1)
    // no mix-out on the outgoing deck, no sync or leader on the incoming one
    #expect(r.a.wave.latest?.tail == nil, "the outgoing deck was not mixed out")
    #expect(r.b.leader == nil && r.b.pitch == 0)
    #expect(abs((r.b.effectiveBPM ?? 0) - 190) < 0.5, "its own tempo: \(r.b.effectiveBPM ?? 0)")
    #expect(r.a.effectiveBPM == aTempo)
    #expect(r.b.playing && !r.a.playing && r.dj.crossfader == 1)
    #expect(r.a.wave.tick / 16 <= h + 1, "A dropped out on the bar line, not later")
    #expect(r.b.wave.latest?.songRests.mask(at: 0) == [], "the incoming starts clean: no mix-in rest")
  }

  @Test func filingATrackAddsToThePoolOnce() throws {
    let r = try rig()
    defer { r.stop() }
    let e = ChannelPoolEntry(id: "x", tempo: 128)
    r.dj.perform(.channelAdd(entry: e))
    r.dj.perform(.channelAdd(entry: e))
    #expect(r.dj.autoMix.channel.pool == [e])
    r.dj.perform(.tune(channel: nil, pool: []))
    r.dj.perform(.channelAdd(entry: e))
    #expect(r.dj.autoMix.channel.pool.isEmpty, "nothing tuned, nothing to file under")
  }
}
