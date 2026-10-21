import DJCore
import SwiftUI
import Testing

@testable import DJViews

// The "Highway" visualizer, rendered: the layer on a synthetic context at points of a real composed
// song (techno 42, standard: intro 0, buildup 64, drop 256, verse 448). Set DJ_SHOT_DIR to also
// write the frames as PNGs.

@MainActor
@Suite struct StageHighwayRenderTests {
  static let project: Project = {
    let spec = TrackSpec(genre: "techno", seed: 42, structure: "standard")
    return DJMusicality.apply(spec.project(), spec: spec)
  }()
  static let timeline = StageControlTimeline.build(project)
  static let chart = HighwayChart.build(project, timeline: timeline)

  static func deck(
    _ name: String, _ step: Double, presence: Double = 1, playing: Bool = true
  ) -> HighwayDeckInput {
    HighwayDeckInput(
      deck: name, chart: chart, timeline: timeline, step: step, tickSec: 0.117, tempo: 128,
      playing: playing, presence: presence)
  }

  static func frame(
    _ decks: [HighwayDeckInput], name: String, w: Int = 1100, h: Int = 760, level: Int = 0
  ) throws -> (Pixels, StageHighwayScene) {
    let m = StageHighwayModel()
    let ctx = StageContext(
      width: Double(w), height: Double(h),
      layout: StagePanelLayout.layoutRing(width: Double(w), height: Double(h), count: 0),
      now: 100, dt: 1.0 / 30, selection: .highway, visualizer: .highway, vizLevel: level)
    m.compose(ctx, decks: decks)
    let view = ZStack {
      StagePalette.background.color
      StageHighwayLayer(context: ctx, model: m)
    }
    savePNG(view, width: w, height: h, name: "highway-\(name)")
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

  static let cyan = { (r: Int, g: Int, b: Int) in r < 150 && g > 200 && b > 220 }
  static let hot = { (r: Int, g: Int, b: Int) in r > 235 && g < 120 && b < 140 }
  static let yellow = { (r: Int, g: Int, b: Int) in r > 220 && g > 190 && b < 130 }

  @Test func aQuietIntroShowsItsNotesComingDownTheLanes() throws {
    let (px, s) = try Self.frame(
      [Self.deck("A", 20), Self.deck("B", 100, presence: 0.35)], name: "intro-two-decks")
    #expect(s.highways.count == 2)
    // the sky is dark, and something is lit on both sides of the window
    let sky = px.color(30, 60)
    #expect(sky.r < 90 && sky.g < 60 && sky.b < 140, "\(sky)")
    let lit = { (xs: Range<Int>) in
      px.count(inX: xs, y: 150..<700) { r, g, b in max(r, g, b) > 170 }
    }
    #expect(lit(0..<550) > 150 && lit(550..<1100) > 150)
  }

  @Test func theDropLightsUpWithTheShockwaveAndStarPower() throws {
    let (quiet, _) = try Self.frame([Self.deck("A", 20)], name: "intro-one-deck")
    let (drop, s) = try Self.frame([Self.deck("A", 264.4), Self.deck("B", 160)], name: "drop")
    #expect(s.highways[0].section == "drop" && s.highways[0].kickPulse > 0.5)
    #expect(s.highways[0].bursts.contains { $0.role == .kick })
    let bright = { (px: Pixels) in Self.count(px) { r, g, b in r + g + b > 520 } }
    #expect(bright(drop) > bright(quiet), "the drop is brighter than the intro")
    // the kick's red and the cyan snare lightning are on screen
    #expect(Self.count(drop, Self.hot) > 20)
    #expect(Self.count(drop, Self.cyan) > 20)
  }

  @Test func starPowerTurnsTheRailsGold() throws {
    let (px, s) = try Self.frame([Self.deck("A", 300)], name: "star-power")
    #expect(s.highways[0].starActive == 1)
    #expect(Self.count(px, Self.yellow) > 30)
    let (none, _) = try Self.frame([Self.deck("A", 20)], name: "no-star")
    #expect(Self.count(px, Self.yellow) > Self.count(none, Self.yellow))
  }

  @Test func theSamePictureTwiceAndADifferentOneAStepLater() throws {
    let (a, _) = try Self.frame([Self.deck("A", 300.3)], name: "twice-a")
    let (b, _) = try Self.frame([Self.deck("A", 300.3)], name: "twice-b")
    #expect(a.rgba == b.rgba, "a frame is a function of the step")
    let (c, _) = try Self.frame([Self.deck("A", 302.3)], name: "later")
    #expect(a.rgba != c.rgba)
  }

  @Test func aSmallWindowAndTheLowQualityLevelStillDraw() throws {
    let (small, s) = try Self.frame(
      [Self.deck("A", 268), Self.deck("B", 120)], name: "small", w: 560, h: 380)
    #expect(s.highways.count == 2)
    #expect(small.count(inX: 0..<560, y: 60..<340) { r, g, b in max(r, g, b) > 170 } > 100)
    let (low, _) = try Self.frame([Self.deck("A", 268)], name: "low", w: 700, h: 480, level: 2)
    #expect(low.count(inX: 0..<700, y: 60..<440) { r, g, b in max(r, g, b) > 170 } > 100)
  }

  @Test func aPausedDeckSaysSo() throws {
    _ = try Self.frame([Self.deck("A", 150, playing: false)], name: "paused")
  }

  @Test func withNoNetDeckItIsTheAttractScreen() throws {
    let (px, s) = try Self.frame([], name: "attract")
    #expect(s.highways.isEmpty)
    // the title's magenta glow is somewhere in the upper middle
    let pink = px.count(inX: 300..<800, y: 250..<340) { r, g, b in r > 200 && b > 150 && g < 140 }
    #expect(pink > 30)
  }

  @Test func aTranceHighwayWithAnArp() throws {
    let spec = TrackSpec(genre: "trance", seed: 7, structure: "standard")
    let p = DJMusicality.apply(spec.project(), spec: spec)
    let t = StageControlTimeline.build(p)
    let c = HighwayChart.build(p, timeline: t)
    let d = HighwayDeckInput(deck: "A", chart: c, timeline: t, step: 130)
    _ = try Self.frame([d], name: "trance")
  }
}
