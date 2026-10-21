import DJCore
import SwiftUI
import Testing

@testable import DJViews

// The "Runner" visualizer, rendered: the layer on a synthetic context at points of real composed
// songs (techno 42, standard: intro 0, buildup 64, drop 256, verse 448, drop 640, outro 832;
// lofi 7 with a bridge; jazz 3 with a solo). Set DJ_SHOT_DIR to also write the frames as PNGs.

@MainActor
@Suite struct StageRunnerRenderTests {
  static func level(_ genre: String, _ seed: Double, structure: String = "standard") -> RunnerLevel {
    let spec = TrackSpec(genre: genre, seed: seed, structure: structure)
    return RunnerLevel(project: DJMusicality.apply(spec.project(), spec: spec))
  }

  static let techno = level("techno", 42)
  static let lofi = level("lofi", 7)
  static let jazz = level("jazz", 3)

  static func frame(
    _ l: RunnerLevel, _ step: Double, name: String, w: Int = 1100, h: Int = 760,
    ghost: (RunnerLevel, Double)? = nil, playing: Bool = true, level vizLevel: Int = 0
  ) throws -> (Pixels, RunnerScene) {
    let m = StageRunnerModel()
    let ctx = StageContext(
      width: Double(w), height: Double(h),
      layout: StagePanelLayout.layoutRing(width: Double(w), height: Double(h), count: 0),
      now: 100, dt: 1.0 / 30, selection: .runner, visualizer: .runner, vizLevel: vizLevel)
    m.advance(ctx, level: l, step: step, ghost: ghost, bpm: l.tempo, deck: "A", playing: playing)
    let view = ZStack {
      StagePalette.background.color
      StageRunnerLayer(context: ctx, model: m)
    }
    savePNG(view, width: w, height: h, name: "runner-\(name)")
    return (try #require(renderPixels(view, width: w, height: h)), m.scene)
  }

  static func count(_ px: Pixels, _ match: (Int, Int, Int) -> Bool) -> Int {
    var n = 0
    for y in stride(from: 0, to: px.height, by: 2) {
      for x in stride(from: 0, to: px.width, by: 2) {
        let c = px.color(x, y)
        if match(c.r, c.g, c.b) { n += 1 }
      }
    }
    return n
  }

  @Test func aQuietIntroIsADaylitMeadowWithTheHeroRunning() throws {
    let (px, s) = try Self.frame(Self.techno, 40.5, name: "intro")
    #expect(s.zoneTo == .dawn && s.hud.section == "intro" && s.hud.world == 1)
    // the hero's headphones (magenta) and hoodie (yellow) are on the screen
    #expect(Self.count(px) { r, g, b in r > 240 && g < 90 && b > 110 && b < 170 } > 6)
    #expect(Self.count(px) { r, g, b in r > 240 && g > 190 && b < 90 } > 6)
    // there is sky above and ground below
    let sky = px.color(20, 120)
    #expect(sky.b > sky.r, "a sky: \(sky)")
  }

  @Test func theBuildupIsAStormWithRisingLava() throws {
    let (early, a) = try Self.frame(Self.techno, 100, name: "buildup")
    let (late, b) = try Self.frame(Self.techno, 245, name: "buildup-late")
    #expect(a.zoneTo == .storm && b.zoneTo == .storm)
    #expect(b.lava > a.lava && b.lava > 0.8)
    let hot = { (r: Int, g: Int, b: Int) in r > 200 && g > 60 && g < 150 && b < 110 }
    #expect(Self.count(late, hot) > Self.count(early, hot), "more lava on screen")
  }

  @Test func theDropIsACastleWithABoostAndAShake() throws {
    let (px, s) = try Self.frame(Self.techno, 258.5, name: "drop")
    #expect(s.zoneTo == .castle && s.boost > 0.8)
    #expect(abs(s.shakeX) + abs(s.shakeY) > 0 || s.flash > 0)
    _ = px
    _ = try Self.frame(Self.techno, 270, name: "drop-run")
  }

  @Test func theDropGapIsAPitJumpedInOneArc() throws {
    let (_, s) = try Self.frame(Self.techno, 253, name: "pit")
    #expect(s.columns.contains { $0.pit })
    #expect(s.hero.mode == .air && s.hero.ground - s.hero.feet > 10)
  }

  @Test func aBridgeIsTheSkyAndABreakdownTheDeep() throws {
    var found = false
    for (name, l) in [("lofi", Self.lofi), ("jazz", Self.jazz)] {
      guard let sec = l.timeline.sections.first(where: { $0.name == "bridge" || $0.name == "solo" })
      else { continue }
      found = true
      let start = Double(sec.startTick)
      let (_, warp) = try Self.frame(l, start - 1.5, name: "warp-\(name)")
      #expect(warp.ahead.contains { $0.kind == .pipe && $0.n > 0 })
      let (_, sky) = try Self.frame(l, start + 30, name: "bridge-sky-\(name)")
      #expect(sky.zoneTo == .sky)
      break
    }
    #expect(found, "a song with a bridge or a solo")
    let deep = Self.level("techno", 11, structure: "extended")
    if let k = deep.timeline.sections.firstIndex(where: { $0.name == "breakdown" }) {
      let (_, s) = try Self.frame(deep, Double(deep.timeline.sections[k].startTick) + 30, name: "deep")
      #expect(s.zoneTo == .underwater && s.hero.mode == .swim)
    }
  }

  @Test func theLoopTheGateAndTheGoalAreAllDrawn() throws {
    let l = Self.techno
    if let loop = l.setPieces.first(where: { $0.kind == .loop }) {
      let (_, s) = try Self.frame(l, Double(loop.start) + 7, name: "loop")
      #expect(s.loopPath.count > 10 && s.hero.mode == .roll)
    }
    if let gate = l.setPieces.first(where: { $0.kind == .gate }) {
      _ = try Self.frame(l, Double(gate.start) - 4, name: "gate")
      _ = try Self.frame(l, Double(gate.start) + 3, name: "gate-smash")
    }
    let goal = try #require(l.setPieces.first { $0.kind == .goal })
    _ = try Self.frame(l, Double(goal.start) + 0.8 * Double(goal.length), name: "goal")
  }

  @Test func theOtherDeckIsAGhostRunningBehind() throws {
    let (px, s) = try Self.frame(Self.techno, 300, name: "ghost", ghost: (Self.jazz, 120))
    #expect(s.ghost.visible && s.ghost.x < s.hero.x)
    _ = px
  }

  @Test func itReadsAtASmallerSizeToo() throws {
    let (_, s) = try Self.frame(Self.techno, 300, name: "small", w: 640, h: 420)
    #expect(s.scale == 2 && s.vw == 320)
    _ = try Self.frame(Self.techno, 40, name: "small-intro", w: 640, h: 420)
    _ = try Self.frame(Self.techno, 40, name: "tiny", w: 480, h: 300)
  }

  @Test func withNoNetDeckItSaysSo() throws {
    let (px, s) = try Self.frame(.empty, 0, name: "empty", playing: false)
    #expect(!s.hasLevel)
    #expect(Self.count(px) { r, g, b in r > 240 && g > 240 && b > 240 } > 10, "the message")
  }
}
