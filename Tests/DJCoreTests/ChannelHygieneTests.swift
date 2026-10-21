import Testing

@testable import DJCore

/// docs/CHANNELS.md §2, "Lessons from live use": a hand-off leaves both decks in a known state, a
/// load starts from one, a hand on a control is respected, and reading state moves nothing.
/// These were found by running a hand-rolled version of the channel from outside the app.
@MainActor
struct ChannelHygieneTests {
  func tuned(_ ch: Channel = houseChannel()) throws -> AutoMixRig {
    let r = try AutoMixRig(TrackSpec(genre: "house", seed: 42))
    r.dj.perform(.tune(channel: ch, pool: []))
    r.dj.perform(.play(deck: "A", on: true))
    try r.run(blocks: 4)
    return r
  }

  /// Hand off A → B and let the old deck's commands reach its render thread.
  func handOff(_ r: AutoMixRig) throws {
    r.dj.perform(.autoMixNow)
    #expect(try r.run(until: { r.dj.autoMix.log.count == 1 }))
    try r.run(blocks: 60)
  }

  @Test func theOutgoingDeckComesOutOfAHandOffAtRest() throws {
    let r = try tuned()
    defer { r.stop() }
    // state a hand-off leaves behind on the deck that played: pitch from a sync, an EQ and a
    // filter moved, a role muted, a STEMS group muted (set directly: the engine's, not the hand's)
    r.a.pitch = 0.4
    r.a.eqLow = 0.1
    r.a.eqHigh = 0.9
    r.a.filter = 0.8
    r.dj.perform(.role(deck: "A", role: "bass", on: false))
    r.dj.perform(.stemMute(deck: "A", stem: "music", on: true))
    r.a.setFx(try #require(FxParam(id: "crush")), 0.5)
    #expect(!r.a.fxUnit.isNeutral)
    #expect(r.a.stemsMuted["music"] != nil)
    try handOff(r)
    let a = r.a
    #expect(a.wave.latest?.tail != nil, "the project it stopped on still carries its mix-out tail …")
    #expect(!a.isMixingOut, "… but a stopped deck is not mixing out")
    #expect(!a.autoMixingOut && a.mixInEndTick == nil && !a.isMixingIn)
    #expect(a.stemsMuted.isEmpty && a.roles.allSatisfy { a.isRoleOn($0) }, "every part is back on")
    #expect(a.pitch == 0 && a.eqLow == 0.5 && a.eqMid == 0.5 && a.eqHigh == 0.5 && a.filter == 0.5)
    #expect(a.fxUnit.isNeutral)
    #expect(a.netNudge == 0)
  }

  @Test func aRoleThePerformerDisabledStaysDisabledAcrossTheHandOff() throws {
    let r = try tuned()
    defer { r.stop() }
    r.dj.perform(.roleDisable(deck: "A", role: "arp", on: true))
    try handOff(r)
    #expect(r.a.disabledRoles == ["arp"] && !r.a.isRoleOn("arp"), "disabled is the performer's call")
    #expect(r.b.disabledRoles == ["arp"], "one walk: the incoming deck leaves it out too")
    #expect(r.a.roles.filter { $0 != "arp" }.allSatisfy { r.a.isRoleOn($0) })
  }

  @Test func aLoadOnTheIdleDeckStartsFlatAtPitchZero() throws {
    let r = try tuned()
    defer { r.stop() }
    // what the last track left on B
    r.b.pitch = -0.6
    r.b.eqLow = 0.1
    r.b.eqMid = 0.9
    r.b.eqHigh = 0.2
    r.b.filter = 0.2
    r.dj.perform(.autoMixNow)
    #expect(try r.run(until: { r.dj.autoMix.run?.incomingReady == true }))
    #expect(r.b.pitch == 0, "a 125 BPM track is not played at 134")
    #expect(r.b.eqLow == 0.5 && r.b.eqMid == 0.5 && r.b.eqHigh == 0.5 && r.b.filter == 0.5)
    let base = try #require(r.b.baseBPM)
    #expect(r.b.effectiveBPM == base, "at its own tempo until it is synced")
    #expect(try r.run(until: { r.dj.autoMix.log.count == 1 }))
  }

  @Test func aControlThePerformerMovedIsTheirsUntilTheDeckIsTidied() throws {
    let r = try tuned()
    defer { r.stop() }
    // the performer EQs the idle deck and holds the playing deck's tempo fader
    r.dj.perform(.param(deck: "B", name: "eqLow", value: 0.2))
    r.dj.perform(.param(deck: "A", name: "pitch", value: 0.3))
    r.b.eqHigh = 0.9  // not the performer's: reset
    #expect(r.dj.handsOn == ["B.eqLow", "A.pitch"])
    // hands on pauses the channel for a phrase, then it goes on
    #expect(r.dj.autoMix.paused)
    #expect(try r.run(until: { !r.dj.autoMix.paused }))
    r.dj.perform(.autoMixNow)
    #expect(try r.run(until: { r.dj.autoMix.run?.incomingReady == true }))
    #expect(r.b.eqLow == 0.2, "the channel never writes a control the performer holds")
    #expect(r.b.eqHigh == 0.5)
    #expect(try r.run(until: { r.dj.autoMix.log.count == 1 }))
    try r.run(blocks: 60)
    #expect(r.a.pitch == 0.3, "A's tempo fader was the performer's")
    #expect(r.dj.handsOn == ["B.eqLow"], "A is tidied: its hands-on marks are spent; B's stay")
  }

  @Test func aHandOnAFaderPitchEQOrFXPausesTheChannelNotAPlainAutoMix() throws {
    let r = try tuned()
    defer { r.stop() }
    #expect(r.dj.autoMix.phase == .playing)
    for poke: DeckAction in [
      .param(deck: "A", name: "volume", value: 0.7), .param(deck: "A", name: "pitch", value: 0.1),
      .param(deck: "B", name: "eqMid", value: 0.4), .param(deck: "A", name: "filter", value: 0.3),
      .fx(deck: "A", param: "crush", value: 0.2), .fxKill(deck: "A", on: true, onBeat: false),
    ] {
      r.dj.autoMix.recoverForTest()
      r.dj.perform(poke)
      #expect(r.dj.autoMix.paused, "\(poke.json.canonicalJS) pauses a tuned channel")
    }
    // a mute is not a hand on the mix
    r.dj.autoMix.recoverForTest()
    r.dj.perform(.role(deck: "A", role: "bass", on: false))
    r.dj.perform(.param(deck: "A", name: "mute", value: 0))
    #expect(!r.dj.autoMix.paused)
    // with no channel the same pokes never pause auto-mix (the existing rule)
    r.dj.perform(.tune(channel: nil, pool: []))
    r.dj.perform(.autoMix(on: true, bars: 8, every: 0))
    r.dj.perform(.param(deck: "A", name: "eqLow", value: 0.3))
    #expect(!r.dj.autoMix.paused)
  }

  @Test func aHandOffInFlightIsNotCancelledByAHandOnAKnob() throws {
    let r = try tuned()
    defer { r.stop() }
    r.dj.perform(.autoMixNow)
    #expect(try r.run(until: { r.dj.autoMix.run != nil }))
    r.dj.perform(.param(deck: "B", name: "eqHigh", value: 0.3))
    #expect(r.dj.autoMix.run != nil && !r.dj.autoMix.paused)
    #expect(try r.run(until: { r.dj.autoMix.log.count == 1 }))
  }

  @Test func plainAutoMixIsUnchanged() throws {
    let r = try AutoMixRig(TrackSpec(genre: "house", seed: 42))
    defer { r.stop() }
    r.dj.perform(.autoMix(on: true, bars: 4, every: 0))
    r.dj.perform(.play(deck: "A", on: true))
    try r.run(blocks: 4)
    r.a.pitch = 0.4
    r.a.eqLow = 0.1
    r.b.eqLow = 0.2
    try handOff(r)
    #expect(r.a.eqLow == 0.1, "no channel: no tidy-up (auto-mix never touched EQ)")
    #expect(r.b.eqLow == 0.2)
  }

  @Test func readingStateMovesNoControl() throws {
    let r = try tuned()
    defer { r.stop() }
    func snapshot() -> String {
      let numbers: [Double] = [
        r.dj.crossfader, r.a.pitch, r.b.pitch, r.a.eqLow, r.b.eqLow, r.a.volume,
        Double(r.dj.handsOn.count), r.dj.autoMix.paused ? 1 : 0, Double(r.dj.autoMix.handoffs),
      ]
      return numbers.map { String($0) }.joined(separator: " ")
    }
    let before = snapshot()
    for _ in 0..<5 {
      _ = r.dj.channelJSON
      _ = r.dj.autoMixJSON
      _ = r.dj.channelStatus
      _ = r.dj.channelFit(ChannelPoolEntry(id: "x", tempo: 128), under: houseChannel())
    }
    #expect(snapshot() == before)
  }
}

extension AutoMixState {
  /// Test helper: un-pause without waiting out the quiet bars.
  mutating func recoverForTest() {
    paused = false
    quietBars = 0
  }
}
