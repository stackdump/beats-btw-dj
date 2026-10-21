import Testing

@testable import DJCore

/// The browser section of the Inpulse while a channel is tuned (docs/CHANNELS.md §3): the wheel
/// dials, the push toggles mixing, SHIFT + wheel sets the hand-off length, SHIFT + push skips.
/// With nothing tuned the bindings are Wander's. All four are `[MIXXX]`, never captured on the
/// unit: these tests hold the routing, not the hardware.
@MainActor
struct ChannelControllerTests {
  let cw: [UInt8] = [0xB0, 0x01, 0x01]
  let ccw: [UInt8] = [0xB0, 0x01, 0x7F]
  let push: [UInt8] = [0x90, 0x00, 0x7F]
  let shiftCW: [UInt8] = [0xB3, 0x01, 0x01]
  let shiftCCW: [UInt8] = [0xB3, 0x01, 0x7F]
  let shiftPush: [UInt8] = [0x93, 0x00, 0x7F]

  func make() throws -> (DJEngine, SurfaceController) {
    let dj = try DJEngine(decks: ["A", "B"], offline: true, sampleRate: 22_050)
    dj.deterministic = true
    for d in dj.decks.values { d.loadDemo() }
    let a = dj["A"]!
    a.loadNet(
      PreparedTrack(
        spec: TrackSpec(genre: "house", seed: 5, structure: "standard"), sampleRate: 22_050,
        opts: a.waveOptions))
    a.setPlaying(true)
    dj.channelCatalog = {
      [
        ChannelTuning(houseChannel()),
        ChannelTuning(houseChannel { $0.id = "zz-second"; $0.name = "Second" }),
      ]
    }
    return (dj, SurfaceController(profile: .inpulse200MK3, engine: dj))
  }

  @Test func withNothingTunedTheBindingsAreWanders() throws {
    let (dj, s) = try make()
    s.handle(bytes: cw)
    #expect(dj["A"]!.currentSpec?.seed == 6, "the wheel steps the seed")
    #expect(dj.autoMix.channel.isDefault)
    s.handle(bytes: push)
    #expect(dj["A"]!.wander.on, "the push is wander")
    s.handle(bytes: shiftCW)
    #expect(dj["A"]!.wander.pace == 32, "SHIFT + wheel is the wander pace")
    s.handle(bytes: shiftPush)
    #expect(!dj.autoMix.settings.on && !dj.autoMix.nowRequested, "SHIFT + push is unbound")
  }

  @Test func withAChannelTunedTheWheelDialsAndNothingElseMoves() throws {
    let (dj, s) = try make()
    dj.tune(houseChannel(), pool: [])
    let seed = dj["A"]!.currentSpec?.seed
    s.handle(bytes: cw)
    #expect(dj.autoMix.channel.pending?.channel.id == "zz-second")
    #expect(dj.autoMix.channel.tuned?.id == "deep-house", "at the next phrase boundary")
    #expect(dj["A"]!.currentSpec?.seed == seed, "the seed is not stepped")
    #expect(dj.autoMix.paused, "the dial pauses the channel's own moves")
    s.handle(bytes: ccw)  // back from the one it is heading to: the change is called off
    #expect(dj.autoMix.channel.pending == nil && dj.autoMix.channel.tuned?.id == "deep-house")
    s.handle(bytes: ccw)  // round the end of the list
    #expect(dj.autoMix.channel.pending?.channel.id == "zz-second")
    #expect(!dj["A"]!.wander.on)
  }

  @Test func thePushIsChannelMixingOnOffAndTheChannelStaysTuned() throws {
    let (dj, s) = try make()
    dj.tune(houseChannel(), pool: [])
    #expect(dj.autoMix.settings.on)
    s.handle(bytes: push)
    #expect(!dj.autoMix.settings.on && dj.autoMix.channel.tuned?.id == "deep-house")
    #expect(!dj["A"]!.wander.on, "not wander")
    s.handle(bytes: push)
    #expect(dj.autoMix.settings.on && dj.autoMix.channel.tuned != nil)
  }

  @Test func shiftWheelSetsTheHandOffLengthAndStopsAtTheEnds() throws {
    let (dj, s) = try make()
    dj.tune(houseChannel(), pool: [])
    #expect(dj.autoMix.settings.bars == 8)
    let steps: [([UInt8], Int)] = [
      (shiftCW, 16), (shiftCW, 32), (shiftCW, 32), (shiftCCW, 16), (shiftCCW, 8), (shiftCCW, 4),
      (shiftCCW, 4),
    ]
    for (bytes, bars) in steps {
      s.handle(bytes: bytes)
      #expect(dj.autoMix.settings.bars == bars)
      #expect(dj.autoMix.settings.on && dj["A"]!.wander.pace == WanderState.defaultPace)
    }
  }

  @Test func shiftPushSkipsToTheNextPickNow() throws {
    let (dj, s) = try make()
    s.handle(bytes: shiftPush)
    #expect(!dj.autoMix.nowRequested, "no channel, no skip")
    dj.tune(houseChannel(), pool: [])
    dj.serviceAutoMix()
    s.handle(bytes: shiftPush)
    #expect(dj.autoMix.nowRequested, "a hand-off at the next phrase boundary ≥ 4 bars away")
    // mixing off: nothing to skip to
    dj.autoMix.nowRequested = false
    s.handle(bytes: push)
    s.handle(bytes: shiftPush)
    #expect(!dj.autoMix.nowRequested)
  }

  @Test func aTouchOnTheIdleDecksFaderIsAHandOnAndMarksTheControl() throws {
    let (dj, s) = try make()
    dj.tune(houseChannel(), pool: [])
    dj.serviceAutoMix()
    #expect(!dj.autoMix.paused)
    // the Inpulse's channel EQ on deck B (a 14-bit pair or a CC, whichever the profile says)
    let b = SurfaceProfile.inpulse200MK3.layout.first {
      $0.deck == "B" && $0.action == .eqLow && $0.shift != true
    }
    let binding = try #require(b)
    let group = try #require(SurfaceProfile.inpulse200MK3.group(binding.group))
    let number = try #require(SurfaceProfile.inpulse200MK3.number(group: binding.group, index: binding.index ?? 0))
    let status: UInt8 = 0xB0 | (group.channel ?? 0)
    if group.type == .cc14 {
      s.handle(bytes: [status, number, 20])
      s.handle(bytes: [status, number + 32, 0])
    } else {
      s.handle(bytes: [status, number, 20])
    }
    #expect(dj.handsOn.contains("B.eqLow"))
    #expect(dj.autoMix.paused, "a hand on an EQ pauses the channel for a phrase")
  }

  @Test func theProfileStaysHonestAboutTheHardware() {
    let p = SurfaceProfile.inpulse200MK3
    for id in ["mixer.buttons", "mixer.browser", "mixer.shiftBrowser", "mixer.shiftButtons"] {
      let c = p.group(id)?.comment ?? ""
      #expect(c.contains("never captured") || c.contains("[UNVERIFIED]"), "\(id): \(c)")
    }
    for id in ["mixer.browser", "mixer.shiftBrowser", "mixer.shiftButtons"] {
      #expect(p.group(id)?.comment?.contains("[MIXXX]") == true, "\(id)")
    }
    #expect(p.group("mixer.browser")?.comment?.contains("channel") == true)
    #expect(p.group("mixer.shiftBrowser")?.comment?.contains("hand-off length") == true)
    #expect(p.group("mixer.shiftButtons")?.comment?.contains("channelSkip") == true)
    #expect(
      p.layout.first { $0.group == "mixer.shiftButtons" }?.action == .channelSkip,
      "SHIFT + push is the skip")
    let rows = p.deviceMap()
    #expect(rows.first { $0.group == "mixer.browser" }?.action.contains("channel") == true)
  }
}
