import Foundation

// StageRunnerModel: the "Runner" solo visualizer, one frame at a time. The level is
// `RunnerLevel` (read its header for what each part of the music becomes); this turns the level
// at the lead deck's song step into a `RunnerScene` of VIRTUAL pixels: a 16-bit picture of about
// 275 x 190 pixels that the view scales up by a whole number, so every pixel is a chunky square.
//
// A pure function of (level, step, window size): the camera sits at `step * stepPx`, the hero at
// a fixed screen x, and everything is placed by the step it sounds on, so a note is under the
// hero's feet at the instant it is heard. Time (`ctx.now`) is never read: a paused deck is a
// still picture, a seek or a replay draws the same level.
//
// Two decks: the LEAD deck (the loudest net deck, the feed's `leadDeck`) is the hero's level.
// The other net deck is a ghost: a translucent runner a few steps behind, bouncing to ITS kicks
// on ITS clock (`ScopeFeed.playheads()`), tagged with its deck letter.
//
// Allocation: the scene is written into one of two reused buffers (the view may still hold the
// other), as `StageDigModel` does, so a frame appends into capacity it already has. The level is
// built once per track (and the ghost's once per its track), off the frame path's hot loops.

/// What a sprite is.
public enum RunnerSpriteKind: Int, Sendable {
  case ledge, qBlock, usedBlock, brick, chip, pipe, coin, bigCoin, spark, gem, star, bug, bugFlat,
    puff, popup, dash, gate, flag, sign, castle
}

/// One thing in the picture, in screen virtual pixels (top-left, y down).
public struct RunnerSprite: Equatable, Sendable {
  public var kind: RunnerSpriteKind
  public var x: Double
  public var y: Double
  public var w: Double
  public var h: Double
  /// 0...1: how far through its animation (a bump, a squash, a burst), else 0.
  public var t: Double
  /// A variant: a colour, a spin frame, a score, 1 for a warp pipe.
  public var n: Int

  public init(
    _ kind: RunnerSpriteKind, x: Double, y: Double, w: Double, h: Double, t: Double = 0, n: Int = 0
  ) {
    self.kind = kind
    self.x = x
    self.y = y
    self.w = w
    self.h = h
    self.t = t
    self.n = n
  }
}

/// One tile of ground, in screen virtual pixels.
public struct RunnerColumn: Equatable, Sendable {
  public var x: Double
  /// Top edge of the ground (y down); nil-equivalent `pit` when there is none.
  public var top: Double
  public var pit: Bool
  public var level: Int
  /// The tile's number in the world (for a stable pattern).
  public var tile: Int
}

/// The hero, or the ghost.
public struct RunnerFigure: Equatable, Sendable {
  /// Centre x and the y of the feet, in screen virtual pixels.
  public var x = 0.0
  public var feet = 0.0
  /// The y of the ground under him (for the shadow).
  public var ground = 0.0
  public var mode = RunnerPose.Mode.run
  public var frame = 0
  public var phase = 0.0
  public var visible = false
  /// Deck letter (ghost) or "" .
  public var tag = ""

  public init() {}
}

public struct RunnerPoint: Equatable, Sendable {
  public var x: Double
  public var y: Double
}

/// A section as the course map shows it (0...1 along the song).
public struct RunnerMapSegment: Equatable, Sendable {
  public var from: Double
  public var to: Double
  public var zone: RunnerZone
}

/// The numbers of the HUD, all real (read from the music, not invented).
public struct RunnerHUD: Equatable, Sendable {
  /// Notes sounded so far x 10, plus 500 for each section entered after the first.
  public var score = 0
  public var notes = 0
  /// Hats collected.
  public var coins = 0
  /// 1-based bar of the song.
  public var bar = 1
  /// Section number (1-based) and the 4-bar phrase within it: "WORLD 3-2".
  public var world = 1
  public var stage = 1
  /// Bars to go in the song (the countdown "TIME").
  public var barsLeft = 0
  public var bpm = 0
  public var section = ""
  public var deck = "A"
  /// 0...1: the song's progress.
  public var progress = 0.0
  /// 0...1: how long the section banner has been up (0 fresh ... 1 gone).
  public var bannerAge = 1.0
  /// The run is playing (else the picture is still).
  public var playing = false

  public init() {}
}

public struct RunnerScene: Equatable, Sendable {
  public var width = 0.0
  public var height = 0.0
  /// Points per virtual pixel (a whole number).
  public var scale = 1.0
  /// Virtual size.
  public var vw = 0.0
  public var vh = 0.0
  public var step = 0.0
  /// World x at the screen's left edge, the baseline (y of level-0 ground) and the hero's x.
  public var camX = 0.0
  public var baseY = 0.0
  public var heroX = 0.0
  public var shakeX = 0.0
  public var shakeY = 0.0
  public var zoneFrom = RunnerZone.meadow
  public var zoneTo = RunnerZone.meadow
  public var zoneBlend = 1.0
  public var palette = RunnerPalette.of(.meadow)
  /// Extra far-scenery scroll from the boosts, world pixels.
  public var push = 0.0
  public var boost = 0.0
  public var lava = 0.0
  /// 0...1: a lightning flash (storm and castle), and the step it was struck on (its bolt's shape).
  public var lightning = 0.0
  public var lightningStep = 0
  /// 1 on a kick, decaying.
  public var kick = 0.0
  /// 0...1 white wash (the drop's hit).
  public var flash = 0.0
  /// The key's pitch class (hue of the hills), the track's seed.
  public var keyPC = 0
  public var seed: UInt64 = 0
  /// A net deck is behind the picture (else the HUD says so).
  public var hasLevel = false

  public var columns: [RunnerColumn] = []
  /// Drawn before the hero, back to front.
  public var behind: [RunnerSprite] = []
  /// Drawn over him: warp pipes, popups, sparks.
  public var ahead: [RunnerSprite] = []
  public var hero = RunnerFigure()
  /// Where he was a moment ago, oldest first (a trail in a boost or a roll); `visible` set.
  public var trail: [RunnerFigure] = []
  public var ghost = RunnerFigure()
  public var loopPath: [RunnerPoint] = []
  public var map: [RunnerMapSegment] = []
  public var hud = RunnerHUD()

  public init() {}
}

@MainActor
public final class StageRunnerModel: StageLayerModel {
  public private(set) var level = RunnerLevel.empty
  public private(set) var ghostLevel: RunnerLevel?

  private var scenes = [RunnerScene(), RunnerScene()]
  private var current = 0
  private var builtSerial: Int32?
  private var builtHasProject = false
  private var ghostDeck: String?
  private var ghostSerial: Int32 = -1
  private var map: [RunnerMapSegment] = []

  /// The virtual height the window is scaled to: a whole number of points per pixel.
  public static func scale(forHeight h: Double) -> Double { max(1, (h / 150).rounded(.down)) }

  public init() {
    for i in scenes.indices {
      scenes[i].columns.reserveCapacity(40)
      scenes[i].behind.reserveCapacity(200)
      scenes[i].ahead.reserveCapacity(80)
      scenes[i].trail.reserveCapacity(4)
      scenes[i].loopPath.reserveCapacity(64)
    }
  }

  /// The last frame's scene.
  public var scene: RunnerScene { scenes[current] }

  public func reset() {}

  // MARK: per frame

  public func advance(_ ctx: StageContext) {
    guard ctx.visualizer == .runner else { return }
    guard let feed = ctx.feed else {
      advance(ctx, level: level, step: scene.step, deck: scene.hud.deck, playing: false)
      return
    }
    let hasProject = feed.leadProject != nil
    if builtSerial != feed.trackSerial || builtHasProject != hasProject {
      builtSerial = feed.trackSerial
      builtHasProject = hasProject
      setLevel(feed.leadProject.map { RunnerLevel(project: $0) } ?? .empty)
    }
    // the ghost: the other net deck, on its own clock
    var ghost: (RunnerLevel, Double)?
    let heads = feed.playheads()
    if let other = heads.first(where: { $0.name != feed.leadDeck }) {
      if ghostDeck != other.name || ghostSerial != other.serial {
        ghostDeck = other.name
        ghostSerial = other.serial
        ghostLevel = feed.project(deck: other.name).map { RunnerLevel(project: $0) }
      }
      if let g = ghostLevel, other.playing {
        ghost = (g, max(0, Double(other.tick - 1) + other.tickPhase))
      }
    } else {
      ghostDeck = nil
      ghostLevel = nil
      ghostSerial = -1
    }
    let c = feed.clock
    advance(
      ctx, level: level, step: max(0, Double(c.tick - 1) + c.tickPhase), ghost: ghost,
      bpm: c.tempo, deck: feed.leadDeck ?? "A", playing: c.playing)
  }

  /// Install a level (tests, or a track change).
  public func setLevel(_ l: RunnerLevel) {
    level = l
    var segs: [RunnerMapSegment] = []
    let total = Double(max(1, l.totalSteps))
    for s in l.timeline.sections {
      segs.append(
        RunnerMapSegment(
          from: Double(s.startTick) / total, to: Double(s.startTick + s.steps) / total,
          zone: RunnerZone.of(section: s.name)))
    }
    map = segs
  }

  /// One frame at song step `step`.
  public func advance(
    _ ctx: StageContext, level l: RunnerLevel, step: Double,
    ghost: (RunnerLevel, Double)? = nil, bpm: Double? = nil, deck: String = "A",
    playing: Bool = true
  ) {
    if l != level || (map.isEmpty && !l.timeline.sections.isEmpty) { setLevel(l) }
    current = 1 - current
    var s = scenes[current]
    scenes[current] = RunnerScene()  // drop the buffer's other reference
    compose(
      &s, ctx: ctx, step: max(0, step), ghost: ghost, bpm: bpm ?? level.tempo, deck: deck,
      playing: playing)
    scenes[current] = s
  }

  // MARK: composition

  private func compose(
    _ s: inout RunnerScene, ctx: StageContext, step: Double, ghost: (RunnerLevel, Double)?,
    bpm: Double, deck: String, playing: Bool
  ) {
    let L = level
    let light = ctx.vizLevel >= 2
    s.columns.removeAll(keepingCapacity: true)
    s.behind.removeAll(keepingCapacity: true)
    s.ahead.removeAll(keepingCapacity: true)
    s.trail.removeAll(keepingCapacity: true)
    s.loopPath.removeAll(keepingCapacity: true)

    let scale = Self.scale(forHeight: ctx.height)
    let vw = (ctx.width / scale).rounded(.down)
    let vh = (ctx.height / scale).rounded(.down)
    s.width = ctx.width
    s.height = ctx.height
    s.scale = scale
    s.vw = vw
    s.vh = vh
    s.step = step
    s.hasLevel = !L.timeline.sections.isEmpty || !L.noteSteps.isEmpty
    let baseY = (vh * 0.82).rounded()
    let heroX = max(56, (vw * 0.3).rounded())
    let px = RunnerLevel.stepPx
    let cam = (step * px - heroX).rounded()
    s.baseY = baseY
    s.heroX = heroX
    s.camX = cam
    s.keyPC = L.keyPC
    s.seed = L.seed
    s.map = map

    // The scenery.
    let zb = L.zoneBlend(at: step)
    s.zoneFrom = zb.from
    s.zoneTo = zb.to
    s.zoneBlend = zb.t
    s.palette = RunnerPalette.blend(
      RunnerPalette.of(zb.from, keyPC: L.keyPC), RunnerPalette.of(zb.to, keyPC: L.keyPC), zb.t)
    s.push = L.boostPush(step: step)
    s.boost = L.boost(step: step)
    s.lava = L.lava(step: step)
    s.kick = L.kickPulse(step: step)
    let sh = L.shake(step: step)
    s.shakeX = sh.x.rounded()
    s.shakeY = sh.y.rounded()
    s.flash = 0
    if let d = L.timeline.last(.drop, atOrBefore: step) {
      let t = (step - Double(d.tick)) / 3
      if t >= 0 && t < 1 { s.flash = 0.7 * (1 - t) }
    }
    // lightning: a snare or clap in the last step and a half
    s.lightning = 0
    if zb.to == .storm || zb.to == .castle {
      var best = 0.0
      var at = 0
      for list in [L.snares, L.claps] {
        let i = RunnerLevel.upperBound(list, step) - 1
        if i >= 0 {
          let d = step - Double(list[i])
          if d < 2 && exp(-d * 1.6) > best {
            best = exp(-d * 1.6)
            at = list[i]
          }
        }
      }
      s.lightning = best
      s.lightningStep = at
    }

    // The ground: tiles across the window.
    let t0 = Int((cam / RunnerLevel.tilePx).rounded(.down)) - 1
    let t1 = Int(((cam + vw) / RunnerLevel.tilePx).rounded(.up)) + 1
    for i in t0...t1 {
      let lv = L.level(tile: i)
      let pit = i < 0 ? false : L.isPit(tile: i)
      s.columns.append(
        RunnerColumn(
          x: Double(i) * RunnerLevel.tilePx - cam, top: baseY - Double(lv) * RunnerLevel.levelPx,
          pit: pit, level: lv, tile: i))
    }

    // The hero.
    let ground = L.ground(step: step)
    let pose = L.pose(step: step)
    func figure(_ pose: RunnerPose, step st: Double, dxExtra: Double = 0) -> RunnerFigure {
      var f = RunnerFigure()
      f.x = heroX + pose.dx + dxExtra
      f.ground = baseY - L.ground(step: st)
      f.feet = f.ground - pose.lift
      f.mode = pose.mode
      f.frame = pose.frame
      f.phase = pose.phase
      f.visible = pose.mode != .hidden
      return f
    }
    s.hero = figure(pose, step: step)
    if (s.boost > 0.05 || pose.mode == .roll) && !light {
      for k in stride(from: 3, through: 1, by: -1) {
        let back = step - Double(k) * 0.45
        guard back >= 0 else { continue }
        let q = L.pose(step: back)
        s.trail.append(figure(q, step: back, dxExtra: -Double(k) * 0.45 * px))
      }
    }

    // The ghost: the other deck, a few steps behind, on its own beat.
    s.ghost = RunnerFigure()
    if let (gl, gs) = ghost {
      let gp = gl.pose(step: gs)
      var f = RunnerFigure()
      let behind = 5.0
      f.x = heroX - behind * px
      // he runs along OUR ground, a few steps back, bouncing to his own kicks
      f.ground = baseY - L.ground(step: step - behind)
      f.feet = f.ground - (gp.mode == .hidden ? 0 : gp.lift * 0.8)
      f.mode = gp.mode == .roll ? .roll : gp.mode == .swim ? .swim : (gp.lift > 1 ? .air : .run)
      f.frame = gp.frame
      f.phase = gp.phase
      f.visible = true
      f.tag = ghostDeck ?? "B"
      s.ghost = f
    }

    // The things the music put in the world.
    let sMin = Int(((cam - 48) / px).rounded(.down))
    let sMax = Int(((cam + vw + 48) / px).rounded(.up))
    placeSetPieces(&s, L, step: step, cam: cam, baseY: baseY, sMin: sMin, sMax: sMax)
    placeChords(&s, L, step: step, cam: cam, baseY: baseY, sMin: sMin, sMax: sMax)
    placeBugs(&s, L, step: step, cam: cam, baseY: baseY, sMin: sMin, sMax: sMax, light: light)
    placeBricks(&s, L, step: step, cam: cam, baseY: baseY, sMin: sMin, sMax: sMax, light: light)
    placeMelody(&s, L, step: step, cam: cam, baseY: baseY, sMin: sMin, sMax: sMax, light: light)
    placeCoins(&s, L, step: step, cam: cam, baseY: baseY, sMin: sMin, sMax: sMax, light: light)
    placeArp(&s, L, step: step, cam: cam, baseY: baseY, sMin: sMin, sMax: sMax)
    if !light { placeFireworks(&s, L, step: step, cam: cam, baseY: baseY) }
    _ = ground

    // HUD.
    var hud = RunnerHUD()
    hud.notes = L.notesPlayed(by: step)
    hud.coins = L.coinsCollected(by: step)
    hud.bar = Int((step / 16).rounded(.down)) + 1
    let k = L.timeline.sectionIndex(at: step)
    hud.world = (k ?? 0) + 1
    if let k {
      let sec = L.timeline.sections[k]
      hud.section = sec.name
      hud.stage = Int(max(0, step - Double(sec.startTick)) / 64) + 1
      hud.bannerAge = min(1, max(0, (step - Double(sec.startTick)) / 20))
      hud.score = hud.notes * 10 + k * 500
    } else {
      hud.score = hud.notes * 10
      hud.bannerAge = 1
    }
    let total = Double(max(1, L.totalSteps))
    hud.barsLeft = max(0, Int(((total - step) / 16).rounded(.up)))
    hud.progress = min(1, max(0, step / total))
    hud.bpm = Int(bpm.rounded())
    hud.deck = deck
    hud.playing = playing
    s.hud = hud
  }

  // MARK: placing

  private func hash(_ L: RunnerLevel, _ a: Int, _ b: Int) -> Double { unit(L.seed, a, b) }

  private func placeSetPieces(
    _ s: inout RunnerScene, _ L: RunnerLevel, step: Double, cam: Double, baseY: Double,
    sMin: Int, sMax: Int
  ) {
    let px = RunnerLevel.stepPx
    for p in L.setPieces where p.end >= sMin - 20 && p.start <= sMax + 10 {
      let g0 = L.ground(step: Double(p.start))
      switch p.kind {
      case .start:
        s.behind.append(
          RunnerSprite(.sign, x: 6 * px - cam - 8, y: baseY - g0 - 22, w: 20, h: 22))
      case .boost:
        let x = Double(p.start) * px - cam - 12
        s.behind.append(
          RunnerSprite(.dash, x: x, y: baseY - g0 - 3, w: 28, h: 3, t: step >= Double(p.start) ? 1 : 0))
      case .loop:
        let pts = L.loopPoints(p)
        for q in pts {
          s.loopPath.append(RunnerPoint(x: q.x - cam, y: baseY - g0 - q.y))
        }
      case .gate:
        let x = Double(p.start) * px - cam
        let d = step - Double(p.start)
        if d < 0 {
          s.behind.append(
            RunnerSprite(.gate, x: x - 12, y: baseY - g0 - 60, w: 24, h: 60, t: 0))
        } else if d < 14 && step < Double(p.end) + 6 {
          // the gate in pieces, flying
          let count = 14
          for i in 0..<count {
            let a = (hash(L, 70 + i, p.start) - 0.5) * Double.pi * 0.9
            let sp = 3.2 + hash(L, 90 + i, p.start) * 5
            let ox = (hash(L, 110 + i, p.start) - 0.5) * 22
            let oy = hash(L, 130 + i, p.start) * 56
            let tx = x + ox + sin(a) * sp * d * 1.8 + d * 6
            let ty = baseY - g0 - oy - cos(a) * sp * d * 1.4 + 0.5 * 2.2 * d * d
            s.behind.append(
              RunnerSprite(.chip, x: tx, y: ty, w: 6, h: 6, t: d / 14, n: 20 + i % 3))
          }
        }
      case .warp:
        let len = Double(p.length)
        for (j, f) in [0.33, 0.67].enumerated() {
          let wx = (Double(p.start) + f * len) * px - cam
          let g = L.ground(step: Double(p.start) + f * len)
          s.ahead.append(
            RunnerSprite(
              .pipe, x: wx - 12, y: baseY - g - RunnerLevel.pipeTop, w: 24,
              h: RunnerLevel.pipeTop + 4, t: 0, n: 1 + j))
        }
      case .goal:
        let len = Double(p.length)
        let fx = (Double(p.start) + 0.55 * len) * px - cam
        let g = L.ground(step: Double(p.start) + 0.55 * len)
        s.behind.append(
          RunnerSprite(.flag, x: fx - 2, y: baseY - g - 64, w: 14, h: 64, t: step >= Double(p.start) + 0.55 * len ? 1 : 0))
        let cx = (Double(p.start) + 0.92 * len) * px - cam
        s.behind.append(RunnerSprite(.castle, x: cx - 20, y: baseY - g - 36, w: 40, h: 36))
      }
    }
  }

  private func placeChords(
    _ s: inout RunnerScene, _ L: RunnerLevel, step: Double, cam: Double, baseY: Double,
    sMin: Int, sMax: Int
  ) {
    let px = RunnerLevel.stepPx
    let span = Double(L.chordHigh - L.chordLow)
    var i = RunnerLevel.lowerBound(L.chords, Double(sMin) - 16) { $0.step }
    while i < L.chords.count && L.chords[i].step <= sMax {
      let c = L.chords[i]
      i += 1
      let sc = Double(c.step)
      // the boss gate has the stage to itself
      if L.setPiece(at: sc, .gate) != nil || L.setPiece(at: sc + 3, .gate) != nil { continue }
      let g = L.ground(step: sc)
      let norm = Double(c.note - L.chordLow) / span
      let h = 16 + 8 * Double(Int(norm * 3.99))
      let sounding = step >= sc && step < sc + max(4, c.steps)
      s.behind.append(
        RunnerSprite(
          .pipe, x: sc * px - cam - 10, y: baseY - g - h, w: 20, h: h + 3,
          t: sounding ? 1 - min(1, (step - sc) / max(4, c.steps)) : 0, n: 0))
    }
  }

  private func placeBugs(
    _ s: inout RunnerScene, _ L: RunnerLevel, step: Double, cam: Double, baseY: Double,
    sMin: Int, sMax: Int, light: Bool
  ) {
    let px = RunnerLevel.stepPx
    var i = RunnerLevel.lowerBound(L.claps, Double(sMin) - 14) { $0 }
    while i < L.claps.count && L.claps[i] <= sMax {
      let c = L.claps[i]
      i += 1
      let sc = Double(c)
      let g = L.ground(step: sc)
      let d = step - sc
      let x = sc * px - cam - 6
      if d < 0 {
        // walking in, a little bounce
        let walk = Int(((sc - step) * 2).rounded(.down)) & 1
        s.behind.append(
          RunnerSprite(.bug, x: x, y: baseY - g - 10 - Double(walk), w: 12, h: 10, t: 0, n: walk))
      } else if d < 9 {
        s.behind.append(RunnerSprite(.bugFlat, x: x, y: baseY - g - 4, w: 12, h: 4, t: d / 9))
        s.ahead.append(
          RunnerSprite(.popup, x: x, y: baseY - g - 12 - d * 2.2, w: 12, h: 5, t: d / 9, n: 100))
        if !light && d < 3 {
          s.ahead.append(
            RunnerSprite(.puff, x: x - 2, y: baseY - g - 8, w: 16, h: 8, t: d / 3))
        }
      }
    }
  }

  private func placeBricks(
    _ s: inout RunnerScene, _ L: RunnerLevel, step: Double, cam: Double, baseY: Double,
    sMin: Int, sMax: Int, light: Bool
  ) {
    let px = RunnerLevel.stepPx
    var i = RunnerLevel.lowerBound(L.snares, Double(sMin) - 14) { $0 }
    while i < L.snares.count && L.snares[i] <= sMax {
      let sn = L.snares[i]
      i += 1
      let sc = Double(sn)
      let g = L.ground(step: sc)
      let d = step - sc
      let x = sc * px - cam - 8
      let y = baseY - g - 42
      if d < 0 {
        s.behind.append(RunnerSprite(.brick, x: x, y: y, w: 16, h: 16, t: 0))
      } else if d < 14 {
        // four chips: out and down
        let n = light ? 2 : 4
        for k in 0..<n {
          let vx = (Double(k) - Double(n - 1) / 2) * 3.4 + (hash(L, 140 + k, sn) - 0.5) * 2
          let vy = -3.2 - hash(L, 150 + k, sn) * 2
          s.behind.append(
            RunnerSprite(
              .chip, x: x + 5 + vx * d, y: y + 5 + vy * d + 0.5 * 0.9 * d * d, w: 6, h: 6,
              t: d / 14, n: k % 2))
        }
      }
    }
  }

  private func placeMelody(
    _ s: inout RunnerScene, _ L: RunnerLevel, step: Double, cam: Double, baseY: Double,
    sMin: Int, sMax: Int, light: Bool
  ) {
    let px = RunnerLevel.stepPx
    let span = Double(L.melodyHigh - L.melodyLow)
    var i = RunnerLevel.lowerBound(L.melody, Double(sMin) - 16) { $0.step }
    while i < L.melody.count && L.melody[i].step <= sMax {
      let n = L.melody[i]
      i += 1
      let sc = Double(n.step)
      let g = L.ground(step: sc)
      let norm = Double(n.note - L.melodyLow) / span
      let above = 46 + 6 * Double(Int(norm * 4.99))
      let d = step - sc
      let sounding = d >= 0 && d < n.steps
      if n.steps >= 4 {
        let w = min(96, n.steps * px)
        s.behind.append(
          RunnerSprite(
            .ledge, x: sc * px - cam - 4, y: baseY - g - above, w: w, h: 6,
            t: sounding ? 1 - d / n.steps : 0, n: d >= 0 ? 1 : 0))
      } else {
        let size: Double = n.steps >= 2 ? 16 : 8
        var y = baseY - g - above - (size - 8)
        let bump = d >= 0 && d < 3 ? sin(d / 3 * Double.pi) * 4 : 0
        y -= bump
        s.behind.append(
          RunnerSprite(
            d >= 0 ? .usedBlock : .qBlock, x: sc * px - cam - size / 2, y: y, w: size, h: size,
            t: d >= 0 && d < 3 ? 1 - d / 3 : 0, n: Int(n.velocity)))
      }
      // the hit: notes fly out of the block
      if !light && d >= 0 && d < 6 {
        let top = baseY - g - above
        for k in 0..<3 {
          let a = (Double(k) - 1) * 0.7 + (hash(L, 160 + k, n.step) - 0.5) * 0.5
          s.ahead.append(
            RunnerSprite(
              .spark, x: sc * px - cam + sin(a) * d * 3.2, y: top - 4 - cos(a) * d * 3.6 + 0.35 * d * d,
              w: 3, h: 3, t: d / 6, n: k))
        }
      }
    }
  }

  private func placeCoins(
    _ s: inout RunnerScene, _ L: RunnerLevel, step: Double, cam: Double, baseY: Double,
    sMin: Int, sMax: Int, light: Bool
  ) {
    let px = RunnerLevel.stepPx
    func onPath(_ st: Double) -> (x: Double, y: Double)? {
      let q = L.pose(step: st)
      if q.mode == .hidden { return nil }
      return (st * px - cam + q.dx, baseY - L.ground(step: st) - q.lift - 8)
    }
    var i = RunnerLevel.lowerBound(L.hats, Double(sMin) - 6) { $0.step }
    while i < L.hats.count && L.hats[i].step <= sMax {
      let hat = L.hats[i]
      i += 1
      let sc = Double(hat.step)
      let d = step - sc
      guard d < 4, let p = onPath(sc) else { continue }
      if d < 0 {
        let size = hat.open ? 10.0 : 8.0
        s.behind.append(
          RunnerSprite(
            hat.open ? .bigCoin : .coin, x: p.x - size / 2, y: p.y - size / 2, w: size - (hat.open ? 2 : 0),
            h: size, t: 0, n: Int(((sc - step) * 1.5).rounded(.down)) & 3 ))
      } else if !light {
        // collected: a sparkle that rises
        s.ahead.append(
          RunnerSprite(.spark, x: p.x - 1, y: p.y - 1 - d * 1.6, w: 3, h: 3, t: d / 4, n: 3))
      }
    }
    // stars (crash, stinger) and toms (gems), also on his path
    for (list, kind) in [(L.crashes, RunnerSpriteKind.star), (L.toms, .gem)] {
      var j = RunnerLevel.lowerBound(list, Double(sMin) - 6) { $0 }
      while j < list.count && list[j] <= sMax {
        let st = Double(list[j])
        j += 1
        let d = step - st
        guard d < 3, let p = onPath(st) else { continue }
        let lift = kind == .star ? 12.0 : 0
        if d < 0 {
          let size = kind == .star ? 11.0 : 6.0
          s.behind.append(
            RunnerSprite(kind, x: p.x - size / 2, y: p.y - size / 2 - lift, w: size, h: size, t: 0))
        } else if !light {
          s.ahead.append(
            RunnerSprite(.spark, x: p.x - 1, y: p.y - lift - d * 2, w: 3, h: 3, t: d / 3, n: kind == .star ? 0 : 4))
        }
      }
    }
  }

  private func placeArp(
    _ s: inout RunnerScene, _ L: RunnerLevel, step: Double, cam: Double, baseY: Double,
    sMin: Int, sMax: Int
  ) {
    let px = RunnerLevel.stepPx
    var i = RunnerLevel.lowerBound(L.arp, Double(sMin) - 4) { $0.step }
    while i < L.arp.count && L.arp[i].step <= sMax {
      let a = L.arp[i]
      i += 1
      let sc = Double(a.step)
      let d = step - sc
      guard d < 3 else { continue }
      let g = L.ground(step: sc)
      let y = baseY - g - 80 - Double(a.note % 4) * 3
      if d < 0 {
        s.behind.append(RunnerSprite(.gem, x: sc * px - cam - 2, y: y, w: 5, h: 5, t: 0, n: 1))
      } else {
        s.ahead.append(RunnerSprite(.spark, x: sc * px - cam - 1, y: y - d * 2, w: 3, h: 3, t: d / 3, n: 2))
      }
    }
  }

  private func placeFireworks(
    _ s: inout RunnerScene, _ L: RunnerLevel, step: Double, cam: Double, baseY: Double
  ) {
    guard let g = L.setPieces.first(where: { $0.kind == .goal }) else { return }
    let start = Double(g.start) + 0.6 * Double(g.length)
    guard step >= start, step < start + 30 else { return }
    let px = RunnerLevel.stepPx
    for fw in 0..<6 {
      let t0 = start + Double(fw) * 1.7
      let d = step - t0
      guard d >= 0, d < 6 else { continue }
      let cx = (Double(g.start) + 0.8 * Double(g.length)) * px - cam + (hash(L, 170 + fw, 1) - 0.5) * 70
      let cy = baseY - 80 - hash(L, 180 + fw, 1) * 30
      for k in 0..<10 {
        let a = Double(k) / 10 * 2 * Double.pi
        s.ahead.append(
          RunnerSprite(
            .spark, x: cx + cos(a) * d * 5, y: cy + sin(a) * d * 5 + 0.5 * 0.5 * d * d, w: 3, h: 3,
            t: d / 6, n: (fw + k) % 4))
      }
    }
  }
}
