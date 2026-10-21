import Testing

@testable import DJCore

// The "Highway" visualizer's model: the note chart read from a real composed song's nets (techno
// 42, standard: intro 0, buildup 64, drop 256, verse 448, drop 640, outro 832), and the scene it
// composes at points of that song. Pure functions of (chart, timeline, step).

private func note(
  _ tick: Int, _ n: Int, channel: Int = 1, group: String = "melody", net: String = "m", steps: Double = 1
) -> NoteEvent {
  NoteEvent(
    tick: tick, net: net, group: group, note: n, velocity: 100, channel: channel, steps: steps)
}

@MainActor
@Suite struct StageHighwayModelTests {
  static let played = TimelineFixture.played()
  static let timeline = StageControlTimeline.build(played)
  static let chart = HighwayChart.build(played, timeline: timeline)

  private func context(width: Double = 1100, height: Double = 760, level: Int = 0) -> StageContext {
    StageContext(
      width: width, height: height,
      layout: StagePanelLayout.layoutRing(width: width, height: height, count: 0),
      now: 100, dt: 1.0 / 60, selection: .highway, visualizer: .highway, vizLevel: level)
  }

  private func input(
    _ deck: String = "A", step: Double, presence: Double = 1, playing: Bool = true
  ) -> HighwayDeckInput {
    HighwayDeckInput(
      deck: deck, chart: Self.chart, timeline: Self.timeline, step: step, tickSec: 0.05,
      tempo: 300, playing: playing, presence: presence)
  }

  private func scene(_ decks: [HighwayDeckInput], _ m: StageHighwayModel = StageHighwayModel())
    -> StageHighwayScene
  {
    m.compose(context(), decks: decks)
    return m.scene
  }

  // MARK: the chart

  @Test func theChartIsTheSongsOwnNotesSortedIntoParts() {
    let c = Self.chart
    #expect(!c.loops && c.period == Self.timeline.totalSteps)
    #expect(c.notes.count > 1000, "a whole song")
    #expect(c.notes.map(\.step) == c.notes.map(\.step).sorted())
    #expect(c.notes.allSatisfy { $0.step >= 0 && $0.step < c.period })
    var counts: [HighwayRole: Int] = [:]
    for n in c.notes { counts[n.role, default: 0] += 1 }
    for role in HighwayRole.allCases where role != .arp {  // (this techno has no arp line)
      #expect(counts[role, default: 0] > 0, "a techno song plays \(role): \(counts)")
    }
    // the first drop: the kick is four on the floor
    let kicks = c.notes.filter { $0.role == .kick && $0.step >= 264 && $0.step < 288 }.map(\.step)
    #expect(kicks == [264, 268, 272, 276, 280, 284], "\(kicks)")
  }

  @Test func theRestsOfTheRunnerAreNotOnTheHighway() {
    let t = Self.timeline
    let c = Self.chart
    let g = t.event(.dropGap, 0)
    for n in c.notes where n.step >= g.tick && n.step < g.end {
      #expect(n.role.isLifted, "only the tune plays through the drop gap: \(n)")
    }
    for i in 0..<t.count(.kickOut) {
      let k = t.event(.kickOut, i)
      #expect(!c.notes.contains { $0.role == .kick && $0.step >= k.tick && $0.step < k.end })
    }
  }

  @Test func eachNoteGoesToItsPart() {
    #expect(HighwayChart.role(of: note(1, 36, channel: 10, group: "drums")) == .kick)
    #expect(HighwayChart.role(of: note(1, 38, channel: 10, group: "drums")) == .snare)
    #expect(HighwayChart.role(of: note(1, 39, channel: 10, group: "drums")) == .snare, "a clap")
    #expect(HighwayChart.role(of: note(1, 42, channel: 10, group: "drums")) == .hat)
    #expect(HighwayChart.role(of: note(1, 49, channel: 10, group: "drums")) == .hat, "a crash")
    #expect(HighwayChart.role(of: note(1, 40, group: "bass")) == .bass)
    #expect(HighwayChart.role(of: note(1, 64, group: "harmony")) == .harmony)
    #expect(HighwayChart.role(of: note(1, 64, group: "arp")) == .arp)
    #expect(HighwayChart.role(of: note(1, 72, group: "melody")) == .melody)
    #expect(HighwayChart.role(of: note(1, 72, group: "stinger")) == .arp)
    // no group: by net name, then by register
    #expect(HighwayChart.role(of: note(1, 72, group: "", net: "bass-0")) == .bass)
    #expect(HighwayChart.role(of: note(1, 40, group: "", net: "x")) == .bass)
    #expect(HighwayChart.role(of: note(1, 70, group: "", net: "x")) == .melody)
    #expect(HighwayRole.lanes.count == 6 && HighwayRole.kick.lane == nil)
  }

  @Test func theTickIsOneAheadOfTheStep() {
    let c = HighwayChart.build(
      events: [note(1, 60), note(5, 62, steps: 3)], period: 16, loops: true)
    #expect(c.notes.map(\.step) == [0, 4])
    #expect(c.notes[1].length == 3)
  }

  // MARK: combo

  @Test func theComboCountsNotesUntilABarOfNothing() {
    // notes on steps 0, 2, 4, then silence, then 40, 41
    let ev = [1, 3, 5, 41, 42].map { note($0, 60) }
    let c = HighwayChart.build(events: ev, period: 64, loops: false)
    #expect(c.combo(at: -1) == 0 && c.combo(at: 0) == 1 && c.combo(at: 1.9) == 1)
    #expect(c.combo(at: 2) == 2 && c.combo(at: 4) == 3 && c.combo(at: 19.9) == 3)
    #expect(c.combo(at: 20.1) == 0, "a bar passed with nothing played")
    #expect(c.combo(at: 39.9) == 0)
    #expect(c.combo(at: 40) == 1 && c.combo(at: 41) == 2, "a new run")
  }

  @Test func chordsCountEachNote() {
    let c = HighwayChart.build(
      events: [note(1, 60), note(1, 64), note(1, 67)], period: 16, loops: false)
    #expect(c.notes.count == 3 && c.combo(at: 0) == 3)
    let dup = HighwayChart.build(events: [note(1, 60), note(1, 60)], period: 16, loops: false)
    #expect(dup.notes.count == 1, "one note per step and pitch")
  }

  @Test func aLoopRunsOnAcrossCyclesWhenItNeverGoesQuiet() {
    let ev = [1, 5, 9, 13].map { note($0, 60) }
    let c = HighwayChart.build(events: ev, period: 16, loops: true)
    #expect(c.continuous)
    #expect(c.combo(at: 0) == 1 && c.combo(at: 12) == 4)
    #expect(c.combo(at: 16) == 5 && c.combo(at: 33) == 9, "cycles add up")
    // a loop with a long hole restarts each cycle
    let hole = HighwayChart.build(events: [note(1, 60), note(3, 60)], period: 64, loops: true)
    #expect(!hole.continuous)
    #expect(hole.combo(at: 2) == 2 && hole.combo(at: 30) == 0 && hole.combo(at: 64) == 1)
  }

  @Test func aLoopUnrollsOverItsCycles() {
    let c = HighwayChart.build(
      events: [note(1, 60), note(9, 62)], period: 16, loops: true)
    var seen: [Double] = []
    c.visit(from: 5, to: 40) { _, abs, _ in seen.append(abs) }
    #expect(seen == [8, 16, 24, 32, 40], "\(seen)")
    var song = HighwayChart.build(events: [note(1, 60), note(9, 62)], period: 16, loops: false)
    seen = []
    song.visit(from: 5, to: 40) { _, abs, _ in seen.append(abs) }
    #expect(seen == [8], "a song does not repeat")
    song = .empty
    song.visit(from: 0, to: 10) { _, _, _ in Issue.record("an empty chart has no notes") }
  }

  // MARK: the frame

  @Test func thePerspectiveShrinksTowardTheHorizon() {
    let f = HighwayFrame(region: StageRect(x: 0, y: 0, w: 500, h: 760), push: 0)
    #expect(f.scale(0) == 1 && f.screenY(z: 0) == f.strikeY)
    #expect(f.screenY(z: HighwayFrame.lookahead) > f.horizonY)
    var prev = 1.0
    for z in stride(from: 1.0, through: 32, by: 1) {
      #expect(f.scale(z) < prev)
      prev = f.scale(z)
    }
    #expect(f.scale(-2) > 1 && f.scale(-1e6).isFinite, "past the line it grows, but stays finite")
    #expect(f.screenX(lane: -1, z: 10) + f.screenX(lane: 1, z: 10) == 2 * f.cx)
    #expect(abs(HighwayFrame.laneCenter(0) + HighwayFrame.laneCenter(5)) < 1e-12)
    // a push comes closer
    let p = HighwayFrame(region: StageRect(x: 0, y: 0, w: 500, h: 760), push: 1)
    #expect(p.halfW > f.halfW && p.strikeY > f.strikeY && p.k > f.k)
  }

  // MARK: the scene

  @Test func theUpcomingNotesAreTheCharts() {
    let step = 300.0
    let s = scene([input(step: step)])
    #expect(s.highways.count == 1 && s.hasNet)
    let hw = s.highways[0]
    // every chart note within the look-ahead is there, once, at the right depth
    var expected: [(HighwayRole, Double)] = []
    Self.chart.visit(from: step + 0.0001, to: step + HighwayFrame.lookahead - 0.0001) { n, abs, _ in
      expected.append((n.role, abs - step))
    }
    let upcoming = hw.items.filter { $0.age == 0 && $0.z > 0 }
    #expect(upcoming.count == expected.count && !upcoming.isEmpty)
    for e in expected {
      #expect(
        upcoming.contains { $0.role == e.0 && abs($0.z - e.1) < 1e-9 }, "\(e.0) at \(e.1)")
    }
    #expect(hw.items.map(\.z) == hw.items.map(\.z).sorted(), "near to far")
    #expect(hw.items.allSatisfy { $0.z >= 0 && $0.z <= HighwayFrame.lookahead && $0.alpha > 0 })
    // a note far away is faint, one near is solid
    #expect(upcoming.filter { $0.z > 30 }.allSatisfy { $0.alpha < 0.5 })
    #expect(upcoming.filter { $0.z < 20 }.allSatisfy { $0.alpha == 1 })
  }

  @Test func aNoteIsStruckWhenTheClockReachesIt() {
    // the kick on step 264: a step before it is on its way, on it is struck and bursting
    let before = scene([input(step: 263)]).highways[0]
    let on = scene([input(step: 264.01)]).highways[0]
    let later = scene([input(step: 266)]).highways[0]
    func kick(_ hw: StageHighway) -> StageHighwayItem? {
      hw.items.filter { $0.role == .kick }.min { abs($0.z - 0) < abs($1.z - 0) }
    }
    #expect(before.bursts.filter { $0.role == .kick }.allSatisfy { $0.age > 0.5 }, "only the last kick's tail")
    #expect(before.items.contains { $0.role == .kick && abs($0.z - 1) < 1e-9 })
    #expect(on.bursts.contains { $0.role == .kick && $0.age < 0.05 })
    #expect(on.kickPulse > 0.95 && later.kickPulse < on.kickPulse)
    #expect((kick(on)?.age ?? 9) < 0.1 && kick(on)?.z == 0, "stays on the line while it fades")
    #expect(later.bursts.contains { $0.role == .kick && $0.age > 0.4 })
    // the burst is over when its life is
    let gone = scene([input(step: 264 + HighwayRole.kick.burstSteps + 0.2)]).highways[0]
    #expect(!gone.bursts.contains { $0.role == .kick && $0.seed == on.bursts.first { $0.role == .kick }?.seed })
  }

  @Test func theLanesGlowWhenTheirPartPlays() {
    let hw = scene([input(step: 264.5)]).highways[0]
    // the snare / hat / bass lanes hear their parts in the drop
    #expect(hw.laneGlow.contains { $0 > 0.5 })
    #expect(hw.laneGlow.count == HighwayFrame.laneCount)
    // one bass note on step 0: its lane is lit as it is struck, and dark a bar later
    let one = HighwayChart.build(
      events: [note(1, 36, group: "bass")], period: 64, loops: false)
    func lit(_ step: Double) -> [Double] {
      scene([HighwayDeckInput(deck: "A", chart: one, timeline: .empty, step: step)])
        .highways[0].laneGlow
    }
    let bass = HighwayRole.bass.lane!
    #expect(lit(0.1)[bass] > 0.9 && lit(0.1).enumerated().allSatisfy { $0.offset == bass || $0.element == 0 })
    #expect(lit(20)[bass] < 0.01)
  }

  @Test func tonalNotesRiseWithTheirPitch() {
    let c = Self.chart
    let mel = c.notes.filter { $0.role == .melody }
    let lo = mel.min { $0.pitch < $1.pitch }!
    let hi = mel.max { $0.pitch < $1.pitch }!
    #expect(c.pitch01(lo) == 0 && c.pitch01(hi) == 1)
    // and a drum or the bass stays on the floor
    let hw = scene([input(step: 300)]).highways[0]
    #expect(hw.items.filter { !$0.role.isLifted }.allSatisfy { $0.lift == 0 })
    #expect(hw.items.filter { $0.role.isLifted }.contains { $0.lift > 0 })
  }

  @Test func theCameraPushesOnADropAndPullsBackThroughTheGap() {
    let t = Self.timeline
    let drop = Double(t.event(.drop, 0).tick)
    let gap = t.event(.dropGap, 0)
    let at = { (s: Double) in StageHighwayModel.push(t, at: s, kick: 0) }
    #expect(at(drop + 0.5) > 1, "slams in on the drop")
    #expect(at(drop + 0.5) > at(drop + 30) * 3, "and eases back")
    #expect(at(Double(gap.tick) + 1) < at(Double(gap.tick) - 20), "pulled back for the gap")
    // a buildup creeps in
    let b = t.event(.buildup, 0)
    #expect(at(Double(b.tick) + 10) < at(Double(b.end) - 10) || at(Double(b.tick) + 10) < 0.8)
    // every section start gives a smaller push
    let verse = Double(t.sections[3].startTick)
    #expect(at(verse + 0.1) > 0.3 && at(verse + 0.1) < at(drop + 0.1))
    #expect(StageHighwayModel.push(.empty, at: 50, kick: 1) == 0.06, "a loop only thumps on the kick")
    #expect((-0.3...1.4).contains(at(drop)))
  }

  @Test func starPowerFillsOverTheBuildupAndLightsInTheDrop() {
    let t = Self.timeline
    let b = t.event(.buildup, 0)
    let early = StageHighwayModel.star(t, at: Double(b.tick) + 4, combo: 0)
    let late = StageHighwayModel.star(t, at: Double(b.end) - 4, combo: 0)
    #expect(late.meter > early.meter && late.active == 0)
    let drop = t.event(.drop, 0)
    #expect(StageHighwayModel.star(t, at: Double(drop.tick), combo: 0).active == 0, "ramps in")
    let lit = StageHighwayModel.star(t, at: Double(drop.tick) + 20, combo: 0)
    #expect(lit.active == 1 && lit.meter == 1)
    #expect(StageHighwayModel.star(t, at: Double(drop.end) - 0.5, combo: 0).active < 0.2, "and out")
    #expect(StageHighwayModel.star(t, at: 10, combo: 0).meter == 0)
    #expect(StageHighwayModel.star(.empty, at: 10, combo: 100).meter == 100.0 / 512)
  }

  @Test func theCounterAndTheSectionFollowTheStep() {
    let hw = scene([input(step: 300)]).highways[0]
    #expect(hw.combo == Self.chart.combo(at: 300) && hw.combo > 50)
    #expect(hw.multiplier == min(8, 1 + hw.combo / 32))
    #expect(hw.section == "drop" && hw.bar == 19)
    #expect(scene([input(step: 100)]).highways[0].section == "buildup")
    #expect(hw.beatZ.first.map { $0 >= 0 && $0 < 4 } == true && hw.beatZ.count == hw.barLines.count)
    #expect(zip(hw.beatZ, hw.barLines).allSatisfy { z, bar in bar == (Int(300 + z) % 16 == 0) })
  }

  @Test func twoDecksSitSideBySideAndOneInTheMiddle() {
    let both = scene([input("A", step: 300), input("B", step: 120, presence: 0.2)])
    #expect(both.highways.map(\.deck) == ["A", "B"])
    #expect(both.highways[0].frame.cx < 550 && both.highways[1].frame.cx > 550)
    #expect(both.highways[0].frame.w == 550 && both.highways[1].presence == 0.2)
    #expect(both.highways[0].section == "drop" && both.highways[1].section == "buildup")
    let one = scene([input("B", step: 300)])
    #expect(one.highways.count == 1 && abs(one.highways[0].frame.cx - 550) < 1e-9)
    #expect(one.highways[0].frame.w <= 760 * 1.35 + 1e-9)
    let none = scene([])
    #expect(none.highways.isEmpty && !none.hasNet && none.width == 1100)
  }

  @Test func theLoudestDecksSectionColoursTheSkyAndADropShakesIt() {
    let calm = scene([input(step: 100)])
    let drop = scene([input(step: 256.5)])
    #expect(calm.mood == HighwayMood.of(section: "buildup"))
    #expect(drop.mood != calm.mood)
    #expect(drop.flash > 0.1 && drop.flash <= 0.5 && (drop.shake.x != 0 || drop.shake.y != 0))
    let later = scene([input(step: 330)])
    #expect(later.flash == 0 && later.shake == (0, 0))
    // the sky blends in over the first eight steps of a section
    let mid = scene([input(step: 256 + 4)]).mood
    #expect(mid != HighwayMood.of(section: "drop") && mid != HighwayMood.of(section: "buildup"))
    // a quiet deck does not colour the sky
    let quiet = scene([input("A", step: 300, presence: 0.1), input("B", step: 100)])
    #expect(quiet.mood == HighwayMood.of(section: "buildup"))
  }

  @Test func aSceneIsAFunctionOfTheStep() {
    let m = StageHighwayModel()
    let a = scene([input(step: 270.25)], m)
    _ = scene([input(step: 100)], m)
    _ = scene([input(step: 500)], m)
    let b = scene([input(step: 270.25)], m)
    #expect(a == b, "the same step draws the same picture, whatever came before")
    #expect(a == scene([input(step: 270.25)]))
  }

  @Test func theBuffersAreReusedAndNeverShared() {
    let m = StageHighwayModel()
    m.compose(context(), decks: [input(step: 300)])
    let first = m.scene
    m.compose(context(), decks: [input(step: 310)])
    #expect(first.highways[0].step == 300, "the held scene is not overwritten")
    #expect(m.scene.highways[0].step == 310)
  }

  @Test func aPausedDeckStandsStill() {
    let hw = scene([input(step: 300, playing: false)]).highways[0]
    #expect(!hw.playing)
    #expect(hw.items == scene([input(step: 300)]).highways[0].items)
  }

  @Test func lowQualityDropsSparklesAndShake() {
    let full = StageHighwayModel()
    full.compose(context(level: 0), decks: [input(step: 256.5)])
    let low = StageHighwayModel()
    low.compose(context(level: 2), decks: [input(step: 256.5)])
    #expect(low.scene.level == 2 && low.scene.flash < full.scene.flash)
    #expect(abs(low.scene.shake.x) <= abs(full.scene.shake.x) + 1e-9 || full.scene.shake.x == 0)
  }

  @Test func theChartIsBuiltOncePerTrackFromTheFeed() {
    // a context without a feed composes the attract screen and builds nothing
    let m = StageHighwayModel()
    m.advance(context())
    #expect(m.scene.highways.isEmpty && m.chart(deck: "A") == nil)
    // another visualizer showing: it does nothing at all
    var other = context()
    other.visualizer = .dig
    let fresh = StageHighwayModel()
    fresh.advance(other)
    #expect(fresh.scene.width == 0)
  }
}
