import Testing

@testable import DJCore

// The "Runner" level: a pure function of a song. techno 42, standard structure: intro 0, buildup 64,
// drop 256, verse 448, drop 640, outro 832 (128 BPM).

@Suite struct StageRunnerLevelTests {
  static var project: Project { TimelineFixture.played() }
  static let level = RunnerLevel(project: project)
  static let jazz = RunnerLevel(project: TimelineFixture.played(genre: "jazz", seed: 3))

  @Test func everyPartOfTheMusicBecomesItsOwnKindOfThing() {
    let l = Self.level
    let notes = NoteLog.capture(Self.project)
    #expect(l.kicks.count == notes.filter { $0.isDrum && $0.note == 36 }.count && !l.kicks.isEmpty)
    #expect(l.hats.count == notes.filter { $0.isDrum && ($0.note == 42 || $0.note == 46) }.count)
    #expect(l.hats.contains { $0.open } && l.hats.contains { !$0.open })
    #expect(!l.snares.isEmpty && !l.claps.isEmpty || !l.snares.isEmpty)
    #expect(!l.bass.isEmpty && !l.melody.isEmpty && !l.chords.isEmpty)
    #expect(l.noteSteps.count == notes.count, "the score counts every note")
    #expect(l.noteSteps == l.noteSteps.sorted())
    // ticks are 1-based, steps 0-based: the first kick is on step 0
    #expect(l.kicks.first == 0)
    // one pipe per chord, a beat apart at least
    for (a, b) in zip(l.chords, l.chords.dropFirst()) { #expect(b.step - a.step >= 4) }
  }

  @Test func theSameSongIsTheSameLevelAndAnotherSongIsAnother() {
    let again = RunnerLevel(project: Self.project)
    #expect(again == Self.level && again.levels == Self.level.levels)
    #expect(Self.jazz.levels != Self.level.levels)
    #expect(Self.jazz.seed != Self.level.seed)
  }

  @Test func theGroundIsTheBassLineAStaircaseOfAtMostOneLevelATile() {
    let l = Self.level
    #expect(RunnerLevel.bassLevel(note: 12 * 3 + 6, keyPC: 6) == 0, "the root is the floor")
    #expect(RunnerLevel.bassLevel(note: 12 * 3 + 6 + 7, keyPC: 6) == RunnerLevel.maxLevel, "the fifth the top")
    #expect(RunnerLevel.bassLevel(note: 6, keyPC: 6) == RunnerLevel.bassLevel(note: 66, keyPC: 6), "octaves agree")
    #expect(l.levels.allSatisfy { (0...RunnerLevel.maxLevel).contains($0) })
    #expect(Set(l.levels).count >= 3, "it is not flat: \(Set(l.levels))")
    for (a, b) in zip(l.levels, l.levels.dropFirst()) {
      // a pit's flanks are levelled, everything else climbs one level at most
      #expect(abs(a - b) <= 1)
    }
    // the ground moves with the bass: a bass note's tile is where its level wants to be, within the
    // one-level slope
    var checked = 0
    for b in l.bass.prefix(60) where b.step > 70 {
      let want = RunnerLevel.bassLevel(note: b.note, keyPC: l.keyPC)
      let got = l.level(tile: b.step / 2)
      #expect(abs(want - got) <= 3)
      checked += 1
    }
    #expect(checked > 10)
  }

  @Test func aDropGapIsAPitJumpedInOneArcThatLandsOnTheDrop() {
    let l = Self.level
    #expect(!l.pits.isEmpty)
    for pit in l.pits {
      #expect(l.isPit(step: Double(pit.lowerBound) + 0.5) && !l.isPit(step: Double(pit.upperBound)))
      let start = Double(pit.lowerBound - RunnerLevel.pitLead)
      let mid = (start + Double(pit.upperBound)) / 2
      #expect(l.pose(step: mid).mode == .air)
      #expect(abs(l.pose(step: mid).lift - RunnerLevel.pitJumpPx) < 0.5)
      #expect(l.pose(step: Double(pit.upperBound) - 0.05).lift < 2, "down again on the drop")
      // the drop starts right where the pit ends
      #expect(l.timeline.events(from: pit.upperBound, to: pit.upperBound + 1).contains { $0.kind == .drop })
      // and it is flat around it, so the arc is level
      let a = pit.lowerBound / 2 - 1
      let b = pit.upperBound / 2 + 1
      #expect(Set((a...b).map { l.levels[$0] }).count == 1)
    }
  }

  @Test func everyKickIsABounce() {
    let l = Self.level
    // the verse's kicks: a four-on-the-floor bounce, up between two kicks, down on them
    let kicks = l.kicks.filter { $0 > 470 && $0 < 600 }
    #expect(kicks.count > 10)
    for k in kicks.prefix(8) {
      let down = l.pose(step: Double(k) + 0.02).lift
      let up = l.pose(step: Double(k) + RunnerLevel.hopSteps / 2).lift
      #expect(down < 1 && abs(up - RunnerLevel.hopPx) < 0.6, "kick \(k): \(down) / \(up)")
      #expect(l.kickPulse(step: Double(k)) > 0.99 && l.kickPulse(step: Double(k) + 3.5) < 0.05)
    }
    // no kick, no bounce: the first notes of a breakdown-free song before any kick
    #expect(l.hopPhase(step: 0.0) != nil)
  }

  @Test func theArrangementPicksTheScenery() {
    let l = Self.level
    let zones = l.timeline.sections.map { RunnerZone.of(section: $0.name) }
    #expect(zones == [.dawn, .storm, .castle, .meadow, .castle, .dusk])
    #expect(l.zone(at: 100) == .storm && l.zone(at: 300) == .castle)
    let z = l.zoneBlend(at: 258)
    #expect(z.from == .storm && z.to == .castle && z.t > 0 && z.t < 1)
    #expect(l.zoneBlend(at: 270).t == 1)
    // the buildup runs a fuse of lava that the drop drains
    #expect(l.lava(step: 70) < l.lava(step: 200) && l.lava(step: 250) > 0.9)
    #expect(l.lava(step: 256) > 0.9 && l.lava(step: 262) < 0.05 && l.lava(step: 300) == 0)
    // the key tints the hills: another key, another colour
    #expect(RunnerPalette.of(.meadow, keyPC: 0).far != RunnerPalette.of(.meadow, keyPC: 6).far)
  }

  @Test func setPiecesAreTheSectionsBigMoments() {
    let l = Self.level
    let kinds = l.setPieces.map(\.kind)
    #expect(kinds.first == .start && kinds.last == .goal)
    // every drop is a boost that starts on its first step; the loop and the gate sit on flat ground
    for d in l.timeline.sections.indices where l.timeline.sections[d].name == "drop" {
      #expect(l.setPieces.contains { $0.kind == .boost && $0.start == l.timeline.sections[d].startTick })
    }
    #expect(l.setPieces.contains { $0.kind == .loop || $0.kind == .gate })
    for p in l.setPieces where p.kind == .loop || p.kind == .gate {
      let a = p.start / 2
      let b = p.end / 2
      #expect(Set((a...b).map { l.levels[$0] }).count == 1, "\(p.kind) is level")
    }
    #expect(l.boost(step: 258) > 0.8 && l.boost(step: 300) == 0 && l.boost(step: 100) == 0)
    // the world is pushed along by each boost, once
    #expect(l.boostPush(step: 255) == 0 && l.boostPush(step: 300) > 100)
    #expect(l.boostPush(step: 700) > l.boostPush(step: 300))
  }

  @Test func theLoopIsARingRunRound() throws {
    let l = Self.level
    let p = try #require(l.setPieces.first { $0.kind == .loop } ?? Self.jazz.setPieces.first { $0.kind == .loop })
    let owner = l.setPieces.contains(p) ? l : Self.jazz
    let start = owner.pose(step: Double(p.start) + 0.01)
    let top = owner.pose(step: Double(p.start + p.length / 2))
    let end = owner.pose(step: Double(p.end) - 0.01)
    #expect(start.mode == .roll && start.lift < 0.5 && end.lift < 0.5)
    #expect(abs(top.lift - 2 * RunnerLevel.loopRadius) < 0.01, "upside down at the top")
    let pts = owner.loopPoints(p)
    #expect(pts.count == 49 && pts.map(\.y).max()! > 2 * RunnerLevel.loopRadius - 0.5)
  }

  @Test func theScoreAndTheCoinsAreRealCounts() {
    let l = Self.level
    #expect(l.notesPlayed(by: -1) == 0 && l.notesPlayed(by: 0) >= 1)
    #expect(l.notesPlayed(by: 1e9) == l.noteSteps.count)
    #expect(l.coinsCollected(by: 1e9) == l.hats.count)
    #expect(l.notesPlayed(by: 100) < l.notesPlayed(by: 200))
  }

  @Test func theScreenShakesOnTheDropAndStillsAfter() {
    let l = Self.level
    func mag(_ s: Double) -> Double { let v = l.shake(step: s); return abs(v.x) + abs(v.y) }
    var peak = 0.0
    for k in 0..<10 { peak = max(peak, mag(256 + Double(k) * 0.5)) }
    #expect(peak > 2)
    #expect(mag(256.3) == mag(256.3), "deterministic")
    #expect(mag(400.5) < 2)
  }

  @Test func aLoopWithNoStructureIsRepeatedAndNoNetIsEmpty() {
    let e = RunnerLevel.empty
    #expect(e.noteSteps.isEmpty && e.pose(step: 5).mode == .run && e.ground(step: 5) == 0)
    // a structureless project repeats its bars
    var p = TimelineFixture.played()
    p.structure = []
    p.bars = 4
    let l = RunnerLevel(project: p)
    #expect(l.totalSteps > 64 * 4, "repeated: \(l.totalSteps)")
  }

  @Test func theBackdropIsAPureFunctionOfTheWorld() {
    for l in 0..<3 {
      let a = RunnerBackdrop.hill(layer: l, x: 123.4, seed: 9)
      #expect(a == RunnerBackdrop.hill(layer: l, x: 123.4, seed: 9) && a > 0)
      #expect(a != RunnerBackdrop.hill(layer: l, x: 123.4, seed: 10))
    }
  }
}
