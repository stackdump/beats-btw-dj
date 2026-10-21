import Foundation

// StageHighwayModel: the "Highway" solo visualizer, a note highway in the manner of Guitar Hero,
// Rock Band and Beat Saber. Each net deck's real upcoming notes (`HighwayChart`, read from the
// nets themselves) travel down a lane toward a strike line in perspective, and are struck as the
// deck's clock reaches them.
//
//   layout     one highway per net deck (A left, B right, side by side); a single net deck gets
//              the middle of the window. A deck that is quiet on the crossfader is dimmed, a deck
//              that is not playing says PAUSE. With no net deck: an attract screen.
//   lanes      six, left to right: snare, hats, bass, chord, arp, lead. The kick is a bar across
//              all of them. The tonal parts that carry a tune (chord, arp, lead) are gems that
//              rise above the floor with their pitch, on a stem to their shadow.
//   notes      from the chart, `lookahead` steps (two bars) ahead of the strike line; a struck note
//              flashes at the line, grows and fades, and its sustain tail burns down.
//   effects    kick = shockwave rings and a pulse of the whole highway; snare = a lightning bolt up
//              its lane; hats = sparkles; bass = its lane floor pulses (held for the sustain);
//              chord / arp / lead = a ring and shards at the gem's height. All of them are
//              functions of the age of the note in steps, so a pause freezes them.
//   combo      the notes in the run that has not been broken by a bar of nothing
//              (`HighwayChart.combo`), a multiplier every 32, and the STAR POWER meter: it fills
//              over a buildup (the control timeline's fuse), is lit in the drop that follows, and
//              fades after it. A loop (no sections) fills it from the combo and never lights it.
//   camera     a push in on a drop (hard), on any section start (soft) and slowly through a
//              buildup, a pull back through the drop gap, a small thump on every kick; a drop also
//              shakes the picture and washes it white for a moment. Pure functions of the step.
//
// Deterministic: everything is a function of (chart, timeline, the deck's step); jitter and the
// sparkles' flight come from hashes of the note, never from a random generator or the system
// clock. `ctx.now` is read for decorative blinking only (PAUSE). At visual level 2 and up the
// bursts shrink to the essentials.
//
// Allocation: the scene is written into one of two reused buffers (the view may still hold the
// other), as `StageDigModel` does; a chart is built once per track.

/// Where the highway puts things: a region of the window, the horizon, the strike line, and the
/// perspective that maps (lane, steps ahead) to the screen. Stage coordinates, y down.
public struct HighwayFrame: Equatable, Sendable {
  public var x: Double
  public var y: Double
  public var w: Double
  public var h: Double
  public var cx: Double
  public var horizonY: Double
  public var strikeY: Double
  /// Half the highway's width at the strike line.
  public var halfW: Double
  /// Perspective strength: scale at `z` steps ahead is `1 / (1 + k z)`.
  public var k: Double

  /// Steps ahead of the strike line that are drawn: two bars.
  public static let lookahead = 32.0
  /// Lanes, and the width of one in lane units (the highway spans -1...1).
  public static let laneCount = HighwayRole.lanes.count
  public static let laneHalf = 1.0 / Double(laneCount)

  public static func laneCenter(_ i: Int) -> Double {
    -1 + (2 * Double(i) + 1) / Double(laneCount)
  }

  public init(region: StageRect, push: Double, shake: (x: Double, y: Double) = (0, 0)) {
    let p = max(-0.3, min(1.4, push))
    x = region.x + shake.x
    y = region.y + shake.y
    w = region.w
    h = region.h
    cx = x + w / 2
    horizonY = y + h * 0.13
    strikeY = y + h * (0.76 + 0.025 * p)
    halfW = min(w * 0.35, h * 0.58) * (1 + 0.10 * p)
    k = 0.15 * (p > 0 ? 1 + 0.35 * p : 1 + 0.2 * p)
  }

  /// 1 on the strike line, falling toward the horizon; just past the line it grows to at most 1/0.1.
  public func scale(_ z: Double) -> Double { 1 / (1 + k * max(z, -0.9 / k)) }

  public func screenY(z: Double) -> Double { horizonY + (strikeY - horizonY) * scale(z) }

  /// `lane` in -1...1 (the highway's width).
  public func screenX(lane: Double, z: Double) -> Double { cx + lane * halfW * scale(z) }

  /// Pixels a lift of 1 raises a gem at the strike line.
  public var liftHeight: Double { h * 0.15 }
}

/// What a section looks like: the sky behind the highways and the sun.
public struct HighwayMood: Equatable, Sendable {
  public var top: ScopeColor
  public var bottom: ScopeColor
  public var grid: ScopeColor
  public var sunTop: ScopeColor
  public var sunBottom: ScopeColor
  /// 0...1.3: how big and bright the sun is.
  public var sun: Double

  public static func of(section name: String) -> HighwayMood {
    switch name {
    case "intro":
      return HighwayMood(
        top: rgb(6, 8, 30), bottom: rgb(20, 22, 84), grid: rgb(60, 200, 255),
        sunTop: rgb(255, 190, 90), sunBottom: rgb(255, 70, 150), sun: 0.55)
    case "buildup", "pre-chorus":
      return HighwayMood(
        top: rgb(28, 6, 48), bottom: rgb(104, 20, 110), grid: rgb(255, 80, 220),
        sunTop: rgb(255, 214, 90), sunBottom: rgb(255, 60, 140), sun: 0.85)
    case "drop", "chorus":
      return HighwayMood(
        top: rgb(44, 4, 24), bottom: rgb(170, 28, 74), grid: rgb(255, 120, 150),
        sunTop: rgb(255, 244, 150), sunBottom: rgb(255, 90, 70), sun: 1.25)
    case "breakdown", "bridge":
      return HighwayMood(
        top: rgb(4, 18, 34), bottom: rgb(8, 74, 96), grid: rgb(70, 240, 210),
        sunTop: rgb(160, 255, 240), sunBottom: rgb(70, 140, 255), sun: 0.5)
    case "outro":
      return HighwayMood(
        top: rgb(22, 8, 44), bottom: rgb(118, 54, 96), grid: rgb(255, 160, 200),
        sunTop: rgb(255, 170, 100), sunBottom: rgb(220, 70, 130), sun: 0.7)
    default:
      return HighwayMood(
        top: rgb(10, 6, 42), bottom: rgb(52, 16, 116), grid: rgb(170, 110, 255),
        sunTop: rgb(255, 200, 100), sunBottom: rgb(255, 60, 160), sun: 0.8)
    }
  }

  public static func blend(_ a: HighwayMood, _ b: HighwayMood, _ f: Double) -> HighwayMood {
    guard f > 0 else { return a }
    guard f < 1 else { return b }
    return HighwayMood(
      top: ScopeColor.lerp(a.top, b.top, f), bottom: ScopeColor.lerp(a.bottom, b.bottom, f),
      grid: ScopeColor.lerp(a.grid, b.grid, f), sunTop: ScopeColor.lerp(a.sunTop, b.sunTop, f),
      sunBottom: ScopeColor.lerp(a.sunBottom, b.sunBottom, f), sun: a.sun + (b.sun - a.sun) * f)
  }
}

/// One note on the highway, in lane / depth terms (the view projects it with the frame).
public struct StageHighwayItem: Equatable, Sendable {
  public var role: HighwayRole
  /// Lane index (-1 for the kick's bar).
  public var lane: Int
  /// Steps ahead of the strike line, 0 for a note that has been struck (it stays on the line).
  public var z: Double
  /// Steps since it was struck (0 while it is still to come).
  public var age: Double
  /// 0...1: how far above the floor a gem floats (its pitch within its part's range).
  public var lift: Double
  /// The far end of its sustain tail in steps ahead (= `z` for a note with none).
  public var tailEnd: Double
  /// 0...1: fades in from the horizon and out after the strike.
  public var alpha: Double
  /// 0...1: lit (about to be struck, or just struck).
  public var glow: Double
  /// 0...1.
  public var velocity: Double
  public var accent: Bool
}

/// A struck note's effect. `age` is 0...1 through the part's `burstSteps`.
public struct StageHighwayBurst: Equatable, Sendable {
  public var role: HighwayRole
  public var lane: Int
  public var age: Double
  public var lift: Double
  public var velocity: Double
  /// Hash of the note: where its sparkles fly and how its bolt bends.
  public var seed: UInt64
}

/// One highway: a deck's frame, notes, effects and counters.
public struct StageHighway: Equatable, Sendable {
  public var deck: String
  public var frame: HighwayFrame
  /// Near to far (the view paints them in reverse).
  public var items: [StageHighwayItem] = []
  public var bursts: [StageHighwayBurst] = []
  /// Per lane: 0...1 afterglow of its last note (a held bass note holds it).
  public var laneGlow: [Double] = Array(repeating: 0, count: HighwayFrame.laneCount)
  /// Steps ahead of the strike line of each beat line, near to far; `barLines[i]` is true when it
  /// is a bar line.
  public var beatZ: [Double] = []
  public var barLines: [Bool] = []
  /// 0...1: the kick's pulse through the whole highway.
  public var kickPulse = 0.0
  public var combo = 0
  /// 1...8.
  public var multiplier = 1
  /// 0...1: the star meter, and how much of it is lit (the drop).
  public var star = 0.0
  public var starActive = 0.0
  /// The camera: -0.3...1.4.
  public var push = 0.0
  public var section = ""
  /// 1-based bar of the song.
  public var bar = 1
  public var playing = true
  /// 0...1: how loud the deck is on the crossfader (dims a quiet one).
  public var presence = 1.0
  public var tempo = 120.0
  public var noteCount = 0
  /// The deck's step this frame shows.
  public var step = 0.0

  init(deck: String, frame: HighwayFrame) {
    self.deck = deck
    self.frame = frame
  }
}

public struct StageHighwayScene: Equatable, Sendable {
  public var width = 0.0
  public var height = 0.0
  /// The lead deck's step (what the sky's twinkle follows).
  public var step = 0.0
  /// The model's clock: only for decorative blinking.
  public var now = 0.0
  public var seed: UInt64 = 0
  public var mood = HighwayMood.of(section: "")
  /// 0...1: a white wash (a drop's impact).
  public var flash = 0.0
  /// The picture's shake, points.
  public var shake = (x: 0.0, y: 0.0)
  /// Quality level 0...3: the view draws less at 2 and up.
  public var level = 0
  /// Net decks follow, A first; empty = the attract screen.
  public var highways: [StageHighway] = []
  /// Why it is empty: no net deck, or the source has nothing yet.
  public var hasNet = false

  public init() {}

  public static func == (a: Self, b: Self) -> Bool {
    a.width == b.width && a.height == b.height && a.step == b.step && a.now == b.now
      && a.seed == b.seed && a.mood == b.mood && a.flash == b.flash && a.shake == b.shake
      && a.level == b.level && a.highways == b.highways && a.hasNet == b.hasNet
  }
}

/// What a deck contributes to a frame (the feed's numbers, or a test's).
public struct HighwayDeckInput {
  public var deck: String
  public var chart: HighwayChart
  public var timeline: StageControlTimeline
  public var step: Double
  public var tickSec: Double
  public var tempo: Double
  public var playing: Bool
  /// 0...1: the deck's share of the loudest deck's weight.
  public var presence: Double

  public init(
    deck: String, chart: HighwayChart, timeline: StageControlTimeline, step: Double,
    tickSec: Double = 0.125, tempo: Double = 120, playing: Bool = true, presence: Double = 1
  ) {
    self.deck = deck
    self.chart = chart
    self.timeline = timeline
    self.step = step
    self.tickSec = tickSec
    self.tempo = tempo
    self.playing = playing
    self.presence = presence
  }
}

@MainActor
public final class StageHighwayModel: StageLayerModel {
  /// A note is drawn this long after it is struck.
  public static let itemLife = 1.3
  /// Steps back from the strike line a frame looks, for sustain tails and bursts.
  public static let lookBehind = 16.0
  /// A multiplier step every this many combo.
  public static let comboPerMultiplier = 32

  private var scenes = [StageHighwayScene(), StageHighwayScene()]
  private var current = 0
  private var cache: [String: Built] = [:]

  struct Built {
    var serial: Int32
    var hasProject: Bool
    var chart: HighwayChart
    var timeline: StageControlTimeline
  }

  public init() {
    for i in scenes.indices { scenes[i].highways.reserveCapacity(2) }
  }

  /// The last frame's scene.
  public var scene: StageHighwayScene { scenes[current] }

  /// The chart and timeline held for a deck (tests).
  public func chart(deck: String) -> HighwayChart? { cache[deck]?.chart }

  public func reset() { cache.removeAll() }

  // MARK: per frame

  public func advance(_ ctx: StageContext) {
    guard ctx.visualizer == .highway else { return }
    guard let feed = ctx.feed else {
      compose(ctx, decks: [])
      return
    }
    var inputs: [HighwayDeckInput] = []
    let names = feed.deckWeights.keys.sorted()
    let loudest = max(1e-9, names.compactMap { feed.deckWeights[$0] }.max() ?? 1)
    var live = Set<String>()
    for name in names {
      guard let t = feed.deckTrack(name) else { continue }
      live.insert(name)
      var built = cache[name]
      if built == nil || built!.serial != t.serial || (!built!.hasProject && t.project != nil) {
        if let p = t.project {
          let timeline = StageControlTimeline.build(p)
          built = Built(
            serial: t.serial, hasProject: true, chart: HighwayChart.build(p, timeline: timeline),
            timeline: timeline)
        } else {
          built = Built(
            serial: t.serial, hasProject: false, chart: .empty, timeline: .empty)
        }
        cache[name] = built
      }
      guard let b = built, b.hasProject else { continue }
      let c = t.clock
      inputs.append(
        HighwayDeckInput(
          deck: name, chart: b.chart, timeline: b.timeline,
          step: max(0, Double(c.tick - 1) + c.tickPhase), tickSec: c.tickSec, tempo: c.tempo,
          playing: c.playing, presence: min(1, (feed.deckWeights[name] ?? 0) / loudest)))
    }
    for name in cache.keys where !live.contains(name) { cache[name] = nil }
    compose(ctx, decks: inputs)
  }

  /// One frame from explicit inputs (what `advance` does with the feed's; tests call it).
  public func compose(_ ctx: StageContext, decks: [HighwayDeckInput]) {
    current = 1 - current
    var s = scenes[current]
    scenes[current] = StageHighwayScene()  // drop the buffer's other reference
    fill(&s, ctx: ctx, decks: decks)
    scenes[current] = s
  }

  // MARK: composition

  private func fill(_ s: inout StageHighwayScene, ctx: StageContext, decks: [HighwayDeckInput]) {
    let w = ctx.width
    let h = ctx.height
    s.width = w
    s.height = h
    s.now = ctx.now
    s.level = ctx.vizLevel
    s.hasNet = !decks.isEmpty
    s.flash = 0
    s.shake = (0, 0)
    // reuse the highways' arrays: grow the list, keep each one's capacity
    while s.highways.count > decks.count { s.highways.removeLast() }

    guard !decks.isEmpty else {
      s.highways.removeAll(keepingCapacity: true)
      s.step = 0
      s.seed = 0
      s.mood = HighwayMood.of(section: "")
      return
    }

    // the lead deck sets the sky: the loudest, ties to the first
    let lead = decks.indices.max { decks[$0].presence < decks[$1].presence } ?? 0
    let leadDeck = decks[lead]
    s.step = leadDeck.step
    s.seed = leadDeck.timeline.seed ^ UInt64(leadDeck.chart.notes.count)

    // the picture's shake and wash follow the lead's drop
    if let d = leadDeck.timeline.last(.drop, atOrBefore: leadDeck.step) {
      let age = leadDeck.step - Double(d.tick)
      if age >= 0 && age < 12 {
        let amp = h * 0.012 * exp(-age / 2.2) * (ctx.vizLevel >= 2 ? 0.4 : 1)
        let n = Int((leadDeck.step * 3).rounded(.down))
        s.shake = (
          (unit(s.seed, 810, n) * 2 - 1) * amp, (unit(s.seed, 811, n) * 2 - 1) * amp
        )
        s.flash = 0.5 * exp(-age / 1.1) * (ctx.vizLevel >= 2 ? 0.5 : 1)
      }
    }
    s.mood = Self.mood(leadDeck.timeline, at: leadDeck.step)

    let regions = Self.regions(count: decks.count, width: w, height: h)
    for (i, d) in decks.enumerated() {
      if i >= s.highways.count {
        s.highways.append(StageHighway(deck: d.deck, frame: HighwayFrame(region: regions[i], push: 0)))
        s.highways[i].items.reserveCapacity(220)
        s.highways[i].bursts.reserveCapacity(48)
      }
      Self.compose(&s.highways[i], input: d, region: regions[i], shake: s.shake, level: ctx.vizLevel)
    }
  }

  /// Where each highway sits: one in the middle (not wider than the window is tall), two side by
  /// side.
  static func regions(count: Int, width w: Double, height h: Double) -> [StageRect] {
    if count <= 1 {
      let rw = min(w, h * 1.35)
      return [StageRect(x: (w - rw) / 2, y: 0, w: rw, h: h)]
    }
    return (0..<count).map { i in
      StageRect(x: w * Double(i) / Double(count), y: 0, w: w / Double(count), h: h)
    }
  }

  /// The sky of the section `step` is in, blended from the one before it over eight steps.
  static func mood(_ t: StageControlTimeline, at step: Double) -> HighwayMood {
    guard let k = t.sectionIndex(at: step) else { return HighwayMood.of(section: "") }
    let cur = HighwayMood.of(section: t.sections[k].name)
    guard k > 0 else { return cur }
    let into = step - Double(t.sections[k].startTick)
    guard into < 8 else { return cur }
    return HighwayMood.blend(
      HighwayMood.of(section: t.sections[k - 1].name), cur, smooth(into / 8))
  }

  /// The camera at `step`: pushes in on a drop and on every section start, creeps in through a
  /// buildup, pulls back through the drop gap; `kick` is the kick's pulse (a small thump).
  public static func push(_ t: StageControlTimeline, at step: Double, kick: Double) -> Double {
    var p = 0.0
    if let d = t.last(.drop, atOrBefore: step) {
      let age = step - Double(d.tick)
      if age >= 0 { p += 1.0 * exp(-age / 4) }
    }
    if let e = t.last(.section, atOrBefore: step) {
      let age = step - Double(e.tick)
      if age >= 0 { p += 0.45 * exp(-age / 5) }
    }
    if let f = t.fuse(at: step) { p += 0.35 * f.progress }
    if t.covering(.dropGap, at: step) != nil { p -= 0.25 }
    p += 0.06 * kick
    return max(-0.3, min(1.4, p))
  }

  /// STAR POWER at `step`: how lit it is (inside a drop: in over three steps, out over the last
  /// four) and the meter (the buildup's fuse, 1 while lit, else a little from the combo).
  public static func star(
    _ t: StageControlTimeline, at step: Double, combo: Int
  ) -> (meter: Double, active: Double) {
    var active = 0.0
    if let d = t.covering(.drop, at: step) {
      active = smooth((step - Double(d.tick)) / 3) * smooth((Double(d.end) - step) / 4)
    }
    let fuse = t.fuse(at: step)?.progress ?? 0
    let base = min(0.5, Double(combo) / 512)
    return (max(fuse, active, base), active)
  }

  private static func compose(
    _ hw: inout StageHighway, input d: HighwayDeckInput, region: StageRect,
    shake: (x: Double, y: Double), level: Int
  ) {
    let step = max(0, d.step)
    let chart = d.chart
    let t = d.timeline
    hw.deck = d.deck
    hw.items.removeAll(keepingCapacity: true)
    hw.bursts.removeAll(keepingCapacity: true)
    hw.beatZ.removeAll(keepingCapacity: true)
    hw.barLines.removeAll(keepingCapacity: true)
    for i in hw.laneGlow.indices { hw.laneGlow[i] = 0 }
    hw.step = step
    hw.playing = d.playing
    hw.presence = d.presence
    hw.tempo = d.tempo
    hw.noteCount = chart.notes.count

    let ahead = HighwayFrame.lookahead
    var kick = 0.0
    chart.visit(from: step - lookBehind, to: step + ahead) { n, abs, _ in
      let z = abs - step
      let age = max(0, -z)
      let role = n.role
      let lane = role.lane ?? -1
      let vel = Double(n.velocity) / 127
      let hold = max(0, n.length - age)
      // glows and the kick's pulse
      if z <= 0 {
        if role == .kick {
          kick = max(kick, exp(-age / 1.4))
        } else if lane >= 0 {
          let held = role == .bass || role.isLifted ? (n.length > 2 && hold > 0 ? 0.85 : 0) : 0
          hw.laneGlow[lane] = max(hw.laneGlow[lane], max(held, exp(-age / 1.8)))
        }
        if age < role.burstSteps && !(level >= 2 && role == .hat && n.pitch % 2 == 0) {
          hw.bursts.append(
            StageHighwayBurst(
              role: role, lane: lane, age: age / role.burstSteps,
              lift: role.isLifted ? chart.pitch01(n) : 0, velocity: vel,
              seed: stageHash(UInt64(truncatingIfNeeded: n.step), n.pitch, role.rawValue)))
        }
      }
      // the note itself: still to come, just struck, or its tail still burning
      let sustains = n.length >= 2 && (role == .bass || role.isLifted || role == .kick)
      let tail = sustains ? min(n.length, 16) : 0
      let burning = z <= 0 && tail - age > 0
      guard z > 0 || age < itemLife || burning else { return }
      var alpha = 1.0
      var glow = 0.0
      if z > 0 {
        alpha = min(1, (ahead - z) / 6)
        glow = max(0, 1 - z / 1.5) * 0.35
      } else {
        alpha = age < itemLife ? 1 - age / itemLife : 0
        glow = max(0, 1 - age / itemLife)
        if burning { alpha = max(alpha, 0.6); glow = max(glow, 0.55) }
      }
      guard alpha > 0.002 else { return }
      let zz = max(0, z)
      hw.items.append(
        StageHighwayItem(
          role: role, lane: lane, z: zz, age: age, lift: role.isLifted ? chart.pitch01(n) : 0,
          tailEnd: tail > 0 ? zz + max(0, tail - age) : zz, alpha: alpha, glow: glow,
          velocity: vel, accent: n.accent))
    }
    // near to far, as the view paints it in reverse
    hw.items.sort { $0.z < $1.z }
    hw.kickPulse = kick

    // the beat grid
    let first = (step / 4).rounded(.up) * 4
    var b = first
    while b - step <= ahead {
      hw.beatZ.append(b - step)
      hw.barLines.append(Int(b) % 16 == 0)
      b += 4
    }

    // counters, section, camera
    hw.combo = chart.combo(at: step)
    hw.multiplier = min(8, 1 + hw.combo / comboPerMultiplier)
    let st = star(t, at: step, combo: hw.combo)
    hw.star = st.meter
    hw.starActive = st.active
    hw.push = push(t, at: step, kick: kick)
    hw.section = t.sectionIndex(at: step).map { t.sections[$0].name } ?? ""
    hw.bar = Int((step / 16).rounded(.down)) + 1
    hw.frame = HighwayFrame(region: region, push: hw.push, shake: shake)
  }
}

/// The hash the view draws its flourishes from (a bolt's bend, a sparkle's flight): the same for
/// the same (seed, a, b), so a frame is a function of the scene alone.
public enum HighwayNoise {
  /// 0..<1.
  public static func value(_ seed: UInt64, _ a: Int, _ b: Int = 0) -> Double {
    unit(seed, a, b)
  }
}
