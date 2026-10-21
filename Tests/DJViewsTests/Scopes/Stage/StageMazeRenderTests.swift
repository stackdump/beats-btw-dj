import DJCore
import SwiftUI
import Testing

@testable import DJViews

// The "Maze" visualizer, rendered: the layer over injected rings (a real composed song's nets,
// and synthetic long ones), and once on the whole stage over a running engine. Set DJ_SHOT_DIR to
// also write the frames as PNGs (twice the point size).

@MainActor
@Suite struct StageMazeRenderTests {
  static let timeline: StageControlTimeline = {
    let spec = TrackSpec(genre: "techno", seed: 42, structure: "standard")
    return StageControlTimeline.build(DJMusicality.apply(spec.project(), spec: spec))
  }()

  static let song: [MazeRingInput] = {
    let spec = TrackSpec(genre: "techno", seed: 42, structure: "standard")
    return MazeRingInput.rings(of: DJMusicality.apply(spec.project(), spec: spec))
  }()

  /// A long ring with a note on every `every`th step, velocities cycling 70...127.
  static func long(_ id: String, _ role: MazeRole, size: Int, every: Int) -> MazeRingInput {
    var v = [Int](repeating: 0, count: size)
    var k = 0
    var i = 0
    while k < size {
      v[k] = 70 + (i * 19) % 58
      k += every + (i % 3 == 0 ? 1 : 0)
      i += 1
    }
    return MazeRingInput(id: "A/\(id)", deck: "A", netId: id, role: role, size: size, velocities: v, token: 0)
  }

  static func context(_ w: Int, _ h: Int) -> StageContext {
    StageContext(
      width: Double(w), height: Double(h),
      layout: StagePanelLayout.layoutRing(width: Double(w), height: Double(h), count: 0),
      now: 100, dt: 1.0 / 30, selection: .maze, visualizer: .maze)
  }

  static func frame(
    _ rings: [MazeRingInput], step: Double, name: String, w: Int = 1100, h: Int = 760,
    transport: ScopeTransport = .playing, macro: Bool = false, timeline t: StageControlTimeline = .empty,
    serial: Int32 = 1, decks: Int = 1, warm: Double = 24
  ) throws -> (Pixels, StageMazeModel) {
    let m = StageMazeModel()
    let ctx = context(w, h)
    var s = max(0, step - warm)
    // a few frames before, so scores and ghosts have a history as live ones do
    while s < step {
      m.advance(
        ctx,
        input: MazeInput(
          rings: rings, leadDeck: "A", step: s, transport: transport, macro: macro, timeline: t,
          trackSerial: serial, decks: decks))
      s += 4
    }
    m.advance(
      ctx,
      input: MazeInput(
        rings: rings, leadDeck: "A", step: step, transport: transport, macro: macro, timeline: t,
        trackSerial: serial, decks: decks))
    let view = ZStack {
      StagePalette.background.color
      StageMazeLayer(context: ctx, model: m)
    }
    savePNG(view, width: w, height: h, name: name)
    return (try #require(renderPixels(view, width: w, height: h)), m)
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

  static let yellow = { (r: Int, g: Int, b: Int) in r > 170 && g > 150 && b < 90 }
  static let wall = { (r: Int, g: Int, b: Int) in b > 160 && r < 120 && g < 120 }
  static let pink = { (r: Int, g: Int, b: Int) in r > 180 && g > 110 && g < 200 && b > 100 && b < 190 }

  /// A yellow patch in a box round `p` (the hero, a text).
  func yellowAt(_ px: Pixels, _ p: StagePoint, r: Int = 8) -> Int {
    let x = Int(p.x)
    let y = Int(p.y)
    return px.count(inX: max(0, x - r)..<min(px.width, x + r), y: max(0, y - r)..<min(px.height, y + r)) {
      Self.yellow($0, $1, $2)
    }
  }

  @Test func aSongIsAMazeOfCorridorsWithAHeroPelletsAndWalls() throws {
    var rings = Self.song
    rings.append(
      MazeRingInput(
        id: "B/kick-0", deck: "B", netId: "kick-0", role: .kick, size: 16,
        velocities: [Int](repeating: 0, count: 16), token: 3))
    let (px, m) = try Self.frame(rings, step: 85.5, name: "maze-techno", decks: 2)
    let s = m.scene
    #expect(s.layout.corridors.count == 7 && s.layout.hidden == 0, "six roles and one stinger corridor")
    // the corridors' blue walls, the pink pellets, the yellow heroes
    #expect(Self.count(px, Self.wall) > 800, "walls: \(Self.count(px, Self.wall))")
    #expect(Self.count(px, Self.pink) > 100, "pellets: \(Self.count(px, Self.pink))")
    for r in s.rings where !r.muted {
      #expect(yellowAt(px, r.hero) > 10, "the \(r.role) hero at \(r.hero)")
    }
    // the other deck's kick is a red ghost on the kick corridor
    #expect(s.ghosts.count == 1 && s.ghosts[0].mode == .chase)
    let g = s.ghosts[0].point
    let red = px.count(inX: Int(g.x) - 9..<Int(g.x) + 9, y: Int(g.y) - 9..<Int(g.y) + 9) { r, gg, b in
      r > 170 && gg < 90 && b < 90
    }
    #expect(red > 20, "the ghost is red: \(red)")
    // the header is white pixel text on black
    let head = px.count(inX: 0..<px.width, y: 0..<70) { r, g, b in r > 200 && g > 200 && b > 200 }
    #expect(head > 150, "1UP, the scores")
    // the CRT: the corners are darker than the middle of the black ground
    let corner = px.color(2, 2)
    #expect(corner.r < 20 && corner.g < 20 && corner.b < 40)
  }

  @Test func aMutedRingIsFloodedBlue() throws {
    var rings = Self.song
    let i = rings.firstIndex { $0.role == .bass }!
    rings[i].muted = true
    let (px, m) = try Self.frame(rings, step: 40.5, name: "maze-muted")
    let bass = m.scene.rings.first { $0.role == .bass }!
    let c = m.scene.layout.corridors[bass.corridor]
    let mid = c.nodes[c.size / 2]
    // the corridor floor is deep blue, not black, and carries no pellets
    let floor = px.color(Int(mid.x), Int(mid.y))
    #expect(floor.b > 40 && floor.b > floor.r + 20, "\(floor)")
    #expect(yellowAt(px, bass.hero) < 4, "the muted hero is a faint outline, not Pac-Man")
  }

  @Test func theBigMazeFoldsLongRingsIntoSerpentines() throws {
    let rings = [
      Self.long("melody", .melody, size: 1024, every: 3),
      Self.long("harmony", .harmony, size: 512, every: 4),
      Self.long("bass", .bass, size: 256, every: 3),
      Self.long("hat", .hat, size: 128, every: 2),
      Self.song.first { $0.role == .snare }!,
      Self.song.first { $0.role == .kick }!,
    ]
    let (px, m) = try Self.frame(rings, step: 600.25, name: "maze-big-serpentine", warm: 12)
    let s = m.scene
    #expect(s.layout.hidden == 0 && s.layout.corridors.count == 6)
    #expect(s.layout.corridors[0].rows >= 8, "the 1024 ring has \(s.layout.corridors[0].rows) rows")
    #expect(Self.count(px, Self.wall) > 1500)
    for r in s.rings { #expect(yellowAt(px, r.hero) > 4, "\(r.role) hero") }
    // every corridor stays inside the framed playfield
    for c in s.layout.corridors {
      #expect(c.bounds.y >= s.field.y && c.bounds.y + c.bounds.h <= s.field.y + s.field.h)
    }
  }

  @Test func aDropTurnsTheGhostsBlue() throws {
    var rings = Self.song
    rings.append(
      MazeRingInput(
        id: "B/kick-0", deck: "B", netId: "kick-0", role: .kick, size: 16,
        velocities: [Int](repeating: 0, count: 16), token: 5))
    rings.append(
      MazeRingInput(
        id: "B/bass-0", deck: "B", netId: "bass-0", role: .bass, size: 64,
        velocities: [Int](repeating: 0, count: 64), token: 20))
    let (px, m) = try Self.frame(
      rings, step: 262, name: "maze-drop-power", timeline: Self.timeline, decks: 2, warm: 40)
    #expect(m.scene.power && m.scene.ghosts.count == 2 && m.scene.ghosts.allSatisfy { $0.mode == .scared })
    for g in m.scene.ghosts {
      let p = g.point
      let n = px.count(inX: Int(p.x) - 9..<Int(p.x) + 9, y: Int(p.y) - 9..<Int(p.y) + 9) { r, gg, b in
        b > 150 && r < 100 && gg < 100 || (r > 200 && gg > 200 && b > 200)
      }
      #expect(n > 30, "a blue (or flickering white) ghost at \(p): \(n)")
    }
  }

  @Test func readyGameOverAndInsertCoin() throws {
    let (ready, m1) = try Self.frame(Self.song, step: 3.5, name: "maze-ready", warm: 3)
    #expect(m1.scene.banner == .ready)
    // READY! is yellow pixel text in the middle of the maze
    let f = m1.scene.field
    let cx = Int(f.x + f.w / 2)
    let cy = Int(f.y + f.h / 2)
    #expect(
      ready.count(inX: cx - 80..<cx + 80, y: cy - 40..<cy + 40) { Self.yellow($0, $1, $2) } > 60,
      "READY!")
    let (over, m2) = try Self.frame(Self.song, step: 120, name: "maze-gameover", transport: .stopped)
    #expect(m2.scene.banner == .gameOver)
    #expect(
      over.count(inX: cx - 90..<cx + 90, y: cy - 30..<cy + 30) { r, g, b in r > 170 && g < 90 && b < 90 } > 60,
      "GAME OVER in red")
    let (coin, m3) = try Self.frame([], step: 0, name: "maze-insert-coin", transport: .noNet, decks: 0)
    #expect(m3.scene.banner == .insertCoin)
    #expect(Self.count(coin, Self.yellow) > 100, "INSERT COIN and the attract lineup")
  }

  @Test func itFitsASmallWindow() throws {
    let (px, m) = try Self.frame(Self.song, step: 85.5, name: "maze-small", w: 520, h: 360)
    let s = m.scene
    #expect(s.layout.hidden == 0 && s.layout.corridors.count == 7)
    #expect(Self.count(px, Self.wall) > 300)
    for r in s.rings where !r.muted { #expect(yellowAt(px, r.hero, r: 5) > 3, "\(r.role)") }
    for t in s.texts { #expect(t.left >= 0 && t.left + t.width <= 520, "\(t.text)") }
  }

  @Test func nothingIsDrawnUnlessTheMazeIsShowing() throws {
    let m = StageMazeModel()
    var ctx = Self.context(400, 300)
    ctx.visualizer = .constellation
    m.advance(ctx)  // (does not even compose)
    let view = ZStack {
      StagePalette.background.color
      StageMazeLayer(context: ctx, model: m)
    }
    let px = try #require(renderPixels(view, width: 400, height: 300))
    #expect(px.near(200, 150, (10, 10, 26), tol: 3) && px.near(5, 5, (10, 10, 26), tol: 3))
  }

  @Test func theMazeIsOnThePickerButNotInTheArrowKeyWalk() {
    #expect(StageVisualizer.allCases.contains(.maze) && StageVisualizer.maze.title == "Maze")
    #expect(StageVisualizer.maze.isSolo)
    #expect(!StageVisualizer.real.contains(.maze))
  }

  @Test func theWholeStageShowsTheMazeOverARunningEngine() throws {
    let rig = try StageViewRig()
    defer { rig.stop() }
    rig.model.settings.visualizer = .maze
    try rig.run(seconds: 1.5)
    let ctx = rig.model.context
    #expect(ctx.visualizer == .maze && ctx.isSolo)
    let m = rig.model.layers.maze
    let s = m.scene
    // (the Hit stingers have no panel until they are unmuted)
    #expect(s.rings.count == 6, "kick, snare, hat, bass, harmony, melody: \(s.rings.map(\.role))")
    #expect(s.layout.corridors.count == 6 && s.step > 0)
    #expect(s.score > 0, "the hero has eaten something: \(s.score)")
    #expect(s.lives == 1)
    #expect(m.scene.rings.allSatisfy { $0.pos >= 0 })
    savePNG(rig.scene(), width: 1000, height: 800, name: "maze-stage")
    let px = try #require(renderPixels(rig.scene(), width: 1000, height: 800))
    #expect(Self.count(px, Self.wall) > 600)
    for r in s.rings where !r.muted { #expect(yellowAt(px, r.hero) > 4, "\(r.role) hero") }
  }
}
