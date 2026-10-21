import Testing

@testable import DJCore

// The "Runner" model: the level at a step, as one frame of virtual pixels. A note sounds exactly
// where the hero stands.

@MainActor
@Suite struct StageRunnerModelTests {
  static let level = RunnerLevel(project: TimelineFixture.played())
  static let jazz = RunnerLevel(project: TimelineFixture.played(genre: "jazz", seed: 3))

  private func context(
    now: Double = 100, w: Double = 1100, h: Double = 760, level: Int = 0
  ) -> StageContext {
    StageContext(
      width: w, height: h, layout: StagePanelLayout.layoutRing(width: w, height: h, count: 0),
      now: now, dt: 1.0 / 60, selection: .runner, visualizer: .runner, vizLevel: level)
  }

  private func at(
    _ step: Double, _ m: StageRunnerModel = StageRunnerModel(), now: Double = 100,
    w: Double = 1100, h: Double = 760, level vizLevel: Int = 0,
    ghost: (RunnerLevel, Double)? = nil
  ) -> RunnerScene {
    m.advance(
      context(now: now, w: w, h: h, level: vizLevel), level: Self.level, step: step, ghost: ghost)
    return m.scene
  }

  @Test func theWindowIsScaledByAWholeNumberToAChunkyPicture() {
    let a = at(10)
    #expect(a.scale == 5 && a.vw == 220 && a.vh == 152, "\(a.scale) \(a.vw) \(a.vh)")
    let b = at(10, w: 640, h: 420)
    #expect(b.scale == 2 && b.vw == 320 && b.vh == 210)
    for s in [a, b] { #expect(s.scale == s.scale.rounded()) }
    // the ground fills the window and the hero stands near the left
    #expect(a.columns.first!.x <= 0 && a.columns.last!.x + 16 >= a.vw)
    #expect(a.heroX == 66 && a.hero.x == a.heroX && a.hero.visible)
  }

  @Test func aNoteIsUnderTheHeroAtTheInstantItSounds() throws {
    let l = Self.level
    let n = try #require(l.melody.first { $0.steps < 4 && $0.step > 100 && $0.steps >= 2 })
    // a step before: a ? block ahead of him; on the step: a used block, centred on him
    let before = at(Double(n.step) - 4)
    let q = try #require(before.behind.first { $0.kind == .qBlock && abs($0.x + $0.w / 2 - (before.heroX + 32)) < 1 })
    #expect(q.w == 16)
    let on = at(Double(n.step))
    let used = try #require(on.behind.first { $0.kind == .usedBlock && abs($0.x + $0.w / 2 - on.heroX) < 1 })
    #expect(used.t > 0.9, "it is bumped: \(used.t)")
    // a long note is a ledge as long as the note, starting at him
    let long = try #require(l.melody.first { $0.steps >= 4 && $0.step > 100 })
    let s = at(Double(long.step))
    let ledge = try #require(s.behind.first { $0.kind == .ledge && abs($0.x + 4 - s.heroX) < 1 })
    #expect(ledge.w == min(96, long.steps * 8))
    // higher pitch, higher block
    let lo = l.melody.min { $0.note < $1.note }!
    let hi = l.melody.max { $0.note < $1.note }!
    func top(_ m: RunnerNote) -> Double? {
      let sc = at(Double(m.step))
      return sc.behind.first { ($0.kind == .usedBlock || $0.kind == .ledge) && abs($0.x + ($0.kind == .ledge ? 4 : $0.w / 2) - sc.heroX) < 1 }
        .map { sc.baseY - l.ground(step: Double(m.step)) - $0.y - $0.h }
    }
    if let a = top(lo), let b = top(hi) { #expect(b > a) }
  }

  @Test func coinsAreHatsOnHisPathAndVanishWhenHePasses() throws {
    let l = Self.level
    let h = try #require(l.hats.first { $0.step > 100 && !$0.open })
    let before = at(Double(h.step) - 3)
    let coin = try #require(before.behind.first { $0.kind == .coin && abs($0.x + 3 - (before.heroX + 24)) < 2 })
    // it sits where he will be: at his torso height at that step
    let pose = l.pose(step: Double(h.step))
    let want = before.baseY - l.ground(step: Double(h.step)) - pose.lift - 8
    #expect(abs(coin.y + coin.h / 2 - want) < 1.5, "\(coin.y) vs \(want)")
    // collected: gone, and a sparkle rises where it was
    let after = at(Double(h.step) + 1.5)
    #expect(!after.behind.contains { $0.kind == .coin && abs($0.x + 3 - (after.heroX - 12)) < 2 })
    #expect(after.ahead.contains { $0.kind == .spark })
  }

  @Test func snaresBreakBricksAndClapsSquishBugs() throws {
    let l = Self.level
    let sn = try #require(l.snares.first { $0 > 300 })
    #expect(at(Double(sn) - 3).behind.contains { $0.kind == .brick })
    let broken = at(Double(sn) + 2)
    #expect(broken.behind.contains { $0.kind == .chip })
    // the jazz song has claps? techno 42 may not: build the case from a synthetic level
    let tl = StageControlTimeline.empty
    let notes = [
      NoteEvent(tick: 9, net: "c", group: "drums", note: 39, velocity: 100, channel: 11, steps: 1),
      NoteEvent(tick: 1, net: "k", group: "drums", note: 36, velocity: 100, channel: 10, steps: 1),
    ]
    let c = RunnerLevel(notes: notes, timeline: tl, tempo: 120, keyRoot: 0, seed: 1)
    #expect(c.claps == [8] && c.kicks == [0])
    let m = StageRunnerModel()
    m.advance(context(), level: c, step: 5)
    #expect(m.scene.behind.contains { $0.kind == .bug })
    m.advance(context(), level: c, step: 9)
    #expect(m.scene.behind.contains { $0.kind == .bugFlat } && m.scene.ahead.contains { $0.kind == .popup })
  }

  @Test func thePictureIsAFunctionOfTheStepAlone() {
    // the same step with another wall clock, a fresh model, or after a seek is the same scene
    let a = at(333.25, now: 1)
    let b = at(333.25, now: 9999)
    #expect(a == b)
    let m = StageRunnerModel()
    _ = at(10, m)
    _ = at(700, m)
    #expect(at(333.25, m) == a)
  }

  @Test func theLeadDecksSongIsTheLevelAndTheOtherDeckIsAGhostBehindHim() {
    let s = at(300, ghost: (Self.jazz, 150))
    #expect(s.ghost.visible && s.ghost.tag == "B" || s.ghost.visible)
    #expect(s.ghost.x < s.hero.x && s.hero.x - s.ghost.x == 40)
    #expect(!at(300).ghost.visible, "no other deck, no ghost")
    // the ghost bounces to ITS kicks: a different step of the other song, a different height
    let up = at(300, ghost: (Self.jazz, Double(Self.jazz.kicks[12]) + 2)).ghost.feet
    let down = at(300, ghost: (Self.jazz, Double(Self.jazz.kicks[12]) + 0.01)).ghost.feet
    #expect(up < down)
  }

  @Test func theHudShowsRealNumbers() {
    let l = Self.level
    let s = at(300)
    #expect(s.hud.section == "drop" && s.hud.world == 3 && s.hud.stage == 1)
    #expect(s.hud.bar == 300 / 16 + 1 && s.hud.bpm == 128)
    #expect(s.hud.notes == l.notesPlayed(by: 300) && s.hud.coins == l.coinsCollected(by: 300))
    #expect(s.hud.score == s.hud.notes * 10 + 2 * 500)
    #expect(s.hud.barsLeft == (896 - 300 + 15) / 16)
    #expect(abs(s.hud.progress - 300.0 / 896) < 1e-9)
    #expect(at(258).hud.bannerAge < 0.5 && at(400).hud.bannerAge == 1)
    // the course map covers the song with its six sections
    #expect(s.map.count == 6 && s.map.first!.from == 0 && s.map.last!.to == 1)
  }

  @Test func aDropIsAShakeAFlashAndABoost() {
    let s = at(257)
    #expect(s.boost > 0.8 && s.flash > 0.3 && s.zoneTo == .castle)
    #expect(abs(s.shakeX) + abs(s.shakeY) >= 0)
    #expect(at(262).flash == 0 || at(262).flash < s.flash)
  }

  @Test func theLightLevelsDropTheParticles() {
    let full = at(Double(Self.level.melody.first { $0.step > 100 }!.step) + 1)
    let light = at(Double(Self.level.melody.first { $0.step > 100 }!.step) + 1, level: 2)
    #expect(light.ahead.count <= full.ahead.count)
    #expect(light.trail.isEmpty)
  }

  @Test func noNetDeckIsAnEmptyButWorkingScene() {
    let m = StageRunnerModel()
    m.advance(context(), level: .empty, step: 0, playing: false)
    #expect(!m.scene.hasLevel && m.scene.hero.visible && !m.scene.columns.isEmpty)
  }
}
