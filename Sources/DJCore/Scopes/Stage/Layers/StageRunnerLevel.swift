import Foundation

// StageRunnerLevel: the "Runner" visualizer's level, a deterministic function of a song.
//
// A side-scrolling platformer in which the MUSIC IS THE LEVEL. The hero runs at the song's own
// pace: one song step (a sixteenth) is `stepPx` = 8 virtual pixels of world, so the hero stands
// exactly where a note sounds at the moment it sounds, and everything he meets is a note:
//
//   bass line      the ground. Each 2-step tile is as high as its bass note sits above the key's
//                  root (root low, fifth high, `bassLevel`), held through rests, slope-limited so
//                  it is always a staircase the hero can climb
//   melody         floating blocks and ledges at the height of their pitch: a note of 4 steps or
//                  more is a ledge as long as the note, a shorter one a block (? block until the
//                  hero passes it, then a used one)
//   harmony        a pipe on the ground for each chord, as tall as the chord is low
//   arp            sparkles in the high sky
//   hi-hat         a coin on the hero's own path (an open hat is a big red coin)
//   kick           the hero bounces: every kick a hop of `hopLength` steps (`hop`)
//   snare          a brick over his head that shatters as he passes
//   clap           a bug to stomp, squashed as he passes
//   crash          a star
//   drum fill      the hero rolls into a ball
//   drop gap       a pit, jumped in one arc that lands exactly on the drop
//
// and the arrangement is the scenery (`StageControlTimeline`): each section picks a zone (the
// buildup a storm with rising lava, the breakdown the deep, the bridge the sky, the drop the
// castle) and a set piece (`RunnerSetPiece`): a loop-de-loop, a boss gate, a warp pipe, a speed
// boost with a screen shake on every drop, the goal flag at the end.
//
// Everything here is a pure function of (notes, timeline, seed): no clock, no randomness at run
// time (variety is a hash of the song's seed). The model (`StageRunnerModel`) turns it into
// pixels for one frame; tests ask it questions directly. DJCore only: no SwiftUI.

/// What the scenery is, by section.
public enum RunnerZone: Int, CaseIterable, Sendable {
  case dawn, meadow, sky, underwater, storm, castle, dusk

  public static func of(section name: String) -> RunnerZone {
    switch name {
    case "intro": .dawn
    case "buildup", "pre-chorus": .storm
    case "drop": .castle
    case "breakdown": .underwater
    case "bridge", "solo": .sky
    case "outro": .dusk
    default: .meadow
    }
  }
}

/// A section's big moment.
public struct RunnerSetPiece: Equatable, Sendable {
  public enum Kind: Int, CaseIterable, Sendable {
    /// The first section: the start sign.
    case start
    /// Sonic's loop-de-loop: the hero runs round a ring.
    case loop
    /// A warp pipe at the section boundary: in at the end of one, out at the start of the next.
    case warp
    /// A boss gate the hero smashes through on the section's first step.
    case gate
    /// A dash panel at a drop: speed lines, parallax whoosh, screen shake.
    case boost
    /// The goal flag at the end of the song.
    case goal
  }

  public var kind: Kind
  /// First step it acts on.
  public var start: Int
  public var length: Int
  /// The section it belongs to.
  public var section: Int

  public init(kind: Kind, start: Int, length: Int, section: Int) {
    self.kind = kind
    self.start = start
    self.length = length
    self.section = section
  }

  public var end: Int { start + length }
}

/// One note of a part, in song steps.
public struct RunnerNote: Equatable, Sendable {
  public var step: Int
  /// Length in steps (at least 1).
  public var steps: Double
  public var note: Int
  public var velocity: Int

  public init(step: Int, steps: Double, note: Int, velocity: Int = 100) {
    self.step = step
    self.steps = steps
    self.note = note
    self.velocity = velocity
  }
}

/// A hat hit.
public struct RunnerHat: Equatable, Sendable {
  public var step: Int
  public var open: Bool
}

/// Where the hero is relative to his running line at a step.
public struct RunnerPose: Equatable, Sendable {
  public enum Mode: Int, Sendable {
    case run, air, squash, climb, roll, swim, hidden, win
  }

  /// World pixels ahead of (positive) or behind the step's own x.
  public var dx = 0.0
  /// Pixels above the ground under him (negative: sunk into a pipe).
  public var lift = 0.0
  public var mode = Mode.run
  /// The run cycle's frame (0..<4).
  public var frame = 0
  /// 0...1 through a roll, a jump arc or the win, for the sprite.
  public var phase = 0.0

  public init() {}
}

public struct RunnerLevel: Equatable, Sendable {
  // MARK: geometry (virtual pixels)

  /// World pixels per song step.
  public static let stepPx = 8.0
  /// A ground tile is two steps wide.
  public static let tileSteps = 2
  public static let tilePx = 16.0
  /// Pixels per ground level (0...`maxLevel`).
  public static let levelPx = 8.0
  public static let maxLevel = 4
  /// A kick bounces the hero over this many steps, this many pixels high.
  public static let hopSteps = 4.0
  public static let hopPx = 11.0
  /// The pit jump: height, and how many steps before the pit it starts.
  public static let pitJumpPx = 30.0
  public static let pitLead = 2
  /// The loop-de-loop: steps, ring radius.
  public static let loopSteps = 16
  public static let loopRadius = 22.0
  /// A warp pipe's height above the ground.
  public static let pipeTop = 22.0

  // MARK: the song

  public let seed: UInt64
  public let tempo: Double
  /// Pitch class of the key (the project's root, else the bass line's commonest note).
  public let keyPC: Int
  public let timeline: StageControlTimeline
  /// Steps the level spans.
  public let totalSteps: Int

  public let kicks: [Int]
  public let snares: [Int]
  public let claps: [Int]
  public let hats: [RunnerHat]
  public let crashes: [Int]
  public let toms: [Int]
  public let bass: [RunnerNote]
  public let melody: [RunnerNote]
  /// One per chord: a harmony onset, its lowest note.
  public let chords: [RunnerNote]
  public let arp: [RunnerNote]
  /// Every step a note sounds on, sorted (for the score).
  public let noteSteps: [Int]
  /// The melody's lowest and highest note (a flat 12 span when it has none).
  public let melodyLow: Int
  public let melodyHigh: Int
  public let chordLow: Int
  public let chordHigh: Int

  /// Ground level per 2-step tile.
  public let levels: [Int]
  /// Pits as `[start, end)` steps.
  public let pits: [Range<Int>]
  public let setPieces: [RunnerSetPiece]
  /// `fill` events' spans, `[start, end)`.
  public let fills: [Range<Int>]

  public static let empty = RunnerLevel(
    notes: [], timeline: .empty, tempo: 120, keyRoot: nil, seed: 0)

  // MARK: building

  /// The level of a project as a deck plays it.
  public init(project p: Project, timeline: StageControlTimeline? = nil) {
    let t = timeline ?? StageControlTimeline.build(p)
    self.init(
      notes: NoteLog.capture(p), timeline: t, tempo: p.tempo > 0 ? p.tempo : 120,
      keyRoot: p.rootNote, seed: t.seed, loopSteps: t.sections.isEmpty ? NoteLog.length(p) : 0)
  }

  /// `loopSteps` > 0: the song is a loop of that many steps (no structure): it is repeated, so
  /// the hero has a level to run for a few minutes.
  public init(
    notes raw: [NoteEvent], timeline t: StageControlTimeline, tempo: Double, keyRoot: Int?,
    seed: UInt64, loopSteps: Int = 0
  ) {
    self.seed = seed
    self.tempo = tempo
    timeline = t

    var notes = raw
    var total = t.totalSteps
    if loopSteps > 0 && !raw.isEmpty {
      // a looping net: play it round a few dozen times, capped
      let copies = max(1, min(32, 4096 / loopSteps))
      notes = []
      notes.reserveCapacity(raw.count * copies)
      for c in 0..<copies {
        for e in raw {
          var x = e
          x.tick += c * loopSteps
          notes.append(x)
        }
      }
      total = copies * loopSteps
    }
    if total == 0 { total = (notes.map(\.tick).max() ?? 0) + 16 }
    totalSteps = total

    var kicks: [Int] = []
    var snares: [Int] = []
    var claps: [Int] = []
    var hats: [RunnerHat] = []
    var crashes: [Int] = []
    var toms: [Int] = []
    var bass: [RunnerNote] = []
    var melody: [RunnerNote] = []
    var chords: [RunnerNote] = []
    var arp: [RunnerNote] = []
    var steps: [Int] = []
    steps.reserveCapacity(notes.count)
    let ordered = notes.sorted { $0.tick != $1.tick ? $0.tick < $1.tick : $0.note < $1.note }
    for e in ordered {
      let step = e.tick - 1
      guard step >= 0 else { continue }
      steps.append(step)
      let rn = RunnerNote(step: step, steps: max(1, e.steps), note: e.note, velocity: e.velocity)
      if e.isDrum {
        switch e.note {
        case 35, 36: kicks.append(step)
        case 37, 38, 40: snares.append(step)
        case 39: claps.append(step)
        case 42, 44: hats.append(RunnerHat(step: step, open: false))
        case 46: hats.append(RunnerHat(step: step, open: true))
        case 49, 51, 52, 55, 57: crashes.append(step)
        default: toms.append(step)
        }
        continue
      }
      let g = e.group.lowercased()
      if g.contains("bass") {
        bass.append(rn)
      } else if g.contains("arp") {
        arp.append(rn)
      } else if g.contains("melody") || g.contains("lead") {
        melody.append(rn)
      } else if g.contains("stinger") {
        crashes.append(step)
      } else {
        // harmony, pads, anything else: one entry per chord, the lowest note of the tick
        if let last = chords.last, last.step == step {
          if rn.note < last.note { chords[chords.count - 1] = rn }
        } else {
          chords.append(rn)
        }
      }
    }
    // a pipe per chord, not per arpeggiated note: at least a beat between them
    var spaced: [RunnerNote] = []
    for c in chords where spaced.last.map({ c.step - $0.step >= 4 }) ?? true { spaced.append(c) }
    self.kicks = kicks
    self.snares = snares
    self.claps = claps
    self.hats = hats
    self.crashes = crashes
    self.toms = toms
    self.bass = bass
    self.melody = melody
    self.chords = spaced
    self.arp = arp
    noteSteps = steps
    melodyLow = melody.map(\.note).min() ?? 60
    melodyHigh = max(melody.map(\.note).max() ?? 72, melodyLow + 12)
    chordLow = spaced.map(\.note).min() ?? 48
    chordHigh = max(spaced.map(\.note).max() ?? 60, chordLow + 12)

    // The key.
    if let r = keyRoot {
      keyPC = ((r % 12) + 12) % 12
    } else {
      var count = [Int](repeating: 0, count: 12)
      for b in bass { count[b.note % 12] += 1 }
      keyPC = count.enumerated().max { $0.element < $1.element }?.offset ?? 0
    }

    // Fills and pits.
    var fills: [Range<Int>] = []
    for i in 0..<t.count(.fill) {
      let e = t.event(.fill, i)
      fills.append(e.tick..<max(e.tick + 1, e.end))
    }
    self.fills = fills
    var pits: [Range<Int>] = []
    for i in 0..<t.count(.dropGap) {
      let e = t.event(.dropGap, i)
      pits.append(e.tick..<e.end)
    }
    self.pits = pits

    // Set pieces, by section.
    var pieces: [RunnerSetPiece] = []
    var previousPick: RunnerSetPiece.Kind?
    let sections = t.sections
    for (k, s) in sections.enumerated() {
      if k == 0 {
        pieces.append(RunnerSetPiece(kind: .start, start: 0, length: 12, section: 0))
        continue
      }
      let payoff = t.events(from: s.startTick, to: s.startTick + 1).contains {
        $0.kind == .drop
      }
      if payoff {
        pieces.append(RunnerSetPiece(kind: .boost, start: s.startTick, length: 32, section: k))
        previousPick = .boost
        continue
      }
      switch s.name {
      case "breakdown", "bridge", "solo":
        pieces.append(
          RunnerSetPiece(kind: .warp, start: s.startTick - 6, length: 12, section: k))
        previousPick = .warp
      case "buildup", "pre-chorus", "outro":
        break
      default:
        guard s.steps >= 32 else { break }
        let pick: RunnerSetPiece.Kind =
          unit(seed, 31, k) < 0.5 ? .loop : .gate
        let kind = pick == previousPick ? (pick == .loop ? .gate : .loop) : pick
        pieces.append(
          RunnerSetPiece(
            kind: kind, start: s.startTick, length: kind == .loop ? Self.loopSteps : 10, section: k))
        previousPick = kind
      }
    }
    if !sections.isEmpty {
      pieces.append(
        RunnerSetPiece(kind: .goal, start: max(0, total - 20), length: 20, section: sections.count - 1))
    }
    setPieces = pieces.sorted { $0.start < $1.start }

    // The ground: the bass line, held through rests, a staircase.
    let tiles = total / Self.tileSteps + 48
    var levels = [Int](repeating: 0, count: tiles)
    if notes.isEmpty {
      // nothing playing: flat ground
    } else if bass.isEmpty {
      // no bass at all: gentle seeded hills
      for i in 0..<tiles {
        let a = unit(seed, 41, i / 6)
        let b = unit(seed, 41, i / 6 + 1)
        let f = Double(i % 6) / 6
        levels[i] = Int(((a + (b - a) * smooth(f)) * 2.6).rounded(.down))
      }
    } else {
      var next = 0
      var cur = 0
      var quiet = 0
      var prev = 0
      for i in 0..<tiles {
        let a = i * Self.tileSteps
        var heard = false
        while next < bass.count && bass[next].step < a + Self.tileSteps {
          if bass[next].step >= a {
            cur = Self.bassLevel(note: bass[next].note, keyPC: keyPC)
            heard = true
          }
          next += 1
        }
        if heard { quiet = 0 } else { quiet += Self.tileSteps }
        if quiet > 16 && cur > 0 { cur -= 1 }
        let want = min(Self.maxLevel, max(0, cur))
        prev = min(prev + 1, max(prev - 1, want))
        levels[i] = prev
      }
    }
    // Flat where the hero needs it: a loop, a pit and the tiles beside it, the goal, the start.
    func flatten(_ r: Range<Int>) {
      let a = max(0, r.lowerBound / Self.tileSteps - 1)
      let b = min(tiles - 1, r.upperBound / Self.tileSteps + 1)
      guard a <= b else { return }
      let h = levels[a]
      for i in a...b { levels[i] = h }
      // keep it a staircase on both sides of the flat stretch
      var i = b + 1
      while i < tiles {
        let want = min(levels[i - 1] + 1, max(levels[i - 1] - 1, levels[i]))
        if want == levels[i] { break }
        levels[i] = want
        i += 1
      }
      i = a - 1
      while i >= 0 {
        let want = min(levels[i + 1] + 1, max(levels[i + 1] - 1, levels[i]))
        if want == levels[i] { break }
        levels[i] = want
        i -= 1
      }
    }
    for p in pieces where [.loop, .gate, .boost, .goal, .start].contains(p.kind) {
      flatten(p.start..<p.end)
    }
    for r in pits { flatten(r) }
    self.levels = levels
  }

  /// The ground level a bass note makes: the root at the bottom, the fifth at the top.
  public static func bassLevel(note: Int, keyPC: Int) -> Int {
    let semis = (((note - keyPC) % 12) + 12) % 12
    return [0, 1, 1, 1, 2, 2, 3, 4, 3, 3, 2, 2][semis]
  }

  // MARK: ground

  public func level(tile i: Int) -> Int {
    levels.isEmpty ? 0 : levels[min(max(0, i), levels.count - 1)]
  }

  /// Is there floor under this step (false inside a pit)?
  public func isPit(step: Double) -> Bool {
    for r in pits where step >= Double(r.lowerBound) && step < Double(r.upperBound) { return true }
    return false
  }

  public func isPit(tile i: Int) -> Bool {
    let a = Double(i * Self.tileSteps)
    let b = a + Double(Self.tileSteps)
    for r in pits where Double(r.lowerBound) < b && Double(r.upperBound) > a { return true }
    return false
  }

  /// The raw ground height (pixels) under the hero's feet at `step`: the highest tile under his
  /// footprint (a staircase is climbed when his front foot meets it).
  public func footing(step: Double) -> Double {
    let x = step * Self.stepPx
    var h = 0.0
    for dx in [-4.0, 0, 4.0] {
      let tile = Int(((x + dx) / Self.tilePx).rounded(.down))
      if isPit(tile: tile) { continue }
      h = max(h, Double(level(tile: tile)) * Self.levelPx)
    }
    return h
  }

  /// The ground height under him, eased over the last step and a half so a staircase is a quick
  /// climb and a drop a quick fall, never a teleport. Inside a pit it is the ledge he left.
  public func ground(step: Double) -> Double {
    var sum = 0.0
    for k in 0..<4 {
      var s = step - Double(k) * 0.4
      if isPit(step: s) {
        // hold the lip: the last footing before the pit (the gap is at most a few steps)
        var r = s
        while isPit(step: r) && r > 0 { r -= 0.5 }
        s = r
      }
      sum += footing(step: max(0, s))
    }
    return sum / 4
  }

  // MARK: queries

  /// The last kick at or before `step`, and the next one after it.
  public func kickSurround(step: Double) -> (last: Int?, next: Int?) {
    let i = Self.upperBound(kicks, step)
    return (i > 0 ? kicks[i - 1] : nil, i < kicks.count ? kicks[i] : nil)
  }

  /// 0...1 through the hop the kick at or before `step` started; nil when none is running.
  public func hopPhase(step: Double) -> Double? {
    guard let last = kickSurround(step: step).last else { return nil }
    let t = (step - Double(last)) / Self.hopSteps
    return t >= 0 && t < 1 ? t : nil
  }

  /// 1 on a kick, decaying: the beat's pulse (the ground thumps, the hills bounce).
  public func kickPulse(step: Double) -> Double {
    guard let last = kickSurround(step: step).last else { return 0 }
    return exp(-(step - Double(last)) * 0.9)
  }

  public func zone(at step: Double) -> RunnerZone {
    guard let k = timeline.sectionIndex(at: step) else { return .meadow }
    return RunnerZone.of(section: timeline.sections[k].name)
  }

  /// The zone before this section's, with how far the change has run (0 just at the start,
  /// 1 after `blendSteps`): the scenery crossfades.
  public func zoneBlend(at step: Double) -> (from: RunnerZone, to: RunnerZone, t: Double) {
    guard let k = timeline.sectionIndex(at: step) else { return (.meadow, .meadow, 1) }
    let s = timeline.sections[k]
    let to = RunnerZone.of(section: s.name)
    let from = k > 0 ? RunnerZone.of(section: timeline.sections[k - 1].name) : to
    return (from, to, smooth((step - Double(s.startTick)) / Self.blendSteps))
  }

  public static let blendSteps = 8.0

  /// The set piece running at `step` (the earliest if two overlap).
  public func setPiece(at step: Double, _ kind: RunnerSetPiece.Kind? = nil) -> RunnerSetPiece? {
    for p in setPieces where kind == nil || p.kind == kind {
      if step >= Double(p.start) && step < Double(p.end) { return p }
    }
    return nil
  }

  /// Notes sounded by the end of `step`.
  public func notesPlayed(by step: Double) -> Int {
    Self.upperBound(noteSteps, step)
  }

  public func coinsCollected(by step: Double) -> Int {
    var lo = 0
    var hi = hats.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if Double(hats[mid].step) <= step { lo = mid + 1 } else { hi = mid }
    }
    return lo
  }

  /// The loud moments of the music in a window: how much of the kit hit in `[step - 1, step]`.
  public func hitCount(_ steps: [Int], from: Double, to: Double) -> Int {
    Self.upperBound(steps, to) - Self.upperBound(steps, from - 1e-9)
  }

  // MARK: the hero

  /// Where the hero is at `step` (relative to his running line).
  public func pose(step: Double) -> RunnerPose {
    var p = RunnerPose()
    let cycle = Int((step * 2).rounded(.down))
    p.frame = ((cycle % 4) + 4) % 4
    let z = zoneBlend(at: step)

    // the big moments first
    if let w = setPiece(at: step, .warp) {
      // up onto the first pipe, down into it; out of the second, down to the ground
      let t = (step - Double(w.start)) / Double(w.length)
      p.mode = .air
      switch t {
      case ..<0.12: p.mode = .run
      case ..<0.30: p.lift = Self.pipeTop * 1.15 * smooth((t - 0.12) / 0.18)
      case ..<0.36: p.lift = Self.pipeTop * 1.15 - (Self.pipeTop * 1.15 - 6) * smooth((t - 0.30) / 0.06)
      case ..<0.64:
        p.mode = .hidden
        p.lift = 6
      case ..<0.72: p.lift = 6 + (Self.pipeTop * 1.15 - 6) * smooth((t - 0.64) / 0.08)
      case ..<0.88: p.lift = Self.pipeTop * 1.15 * (1 - smooth((t - 0.72) / 0.16))
      default: p.mode = .run
      }
      p.phase = t
      return p
    }
    if let l = setPiece(at: step, .loop) {
      let t = (step - Double(l.start)) / Double(l.length)
      let a = 2 * Double.pi * t
      let r = Self.loopRadius
      p.dx = r * sin(a)  // `loopPoints` draws this same path
      p.lift = r * (1 - cos(a))
      p.mode = .roll
      p.phase = t
      return p
    }
    if let g = setPiece(at: step, .goal) {
      let t = (step - Double(g.start)) / Double(g.length)
      if t > 0.55 {
        p.mode = .win
        p.phase = (t - 0.55) / 0.45
        p.lift = 6 * abs(sin(p.phase * 9))
        return p
      }
    }
    // the pit jump: one arc, from `pitLead` steps before the lip to the far edge
    for r in pits {
      let a = Double(r.lowerBound - Self.pitLead)
      let b = Double(r.upperBound)
      if step >= a && step < b {
        let t = (step - a) / (b - a)
        p.lift = Self.pitJumpPx * 4 * t * (1 - t)
        p.mode = .air
        p.phase = t
        return p
      }
    }
    for r in fills where step >= Double(r.lowerBound) && step < Double(r.upperBound) {
      p.mode = .roll
      p.phase = (step - Double(r.lowerBound)) / Double(max(1, r.count))
      p.lift = 5 * sin(p.phase * Double.pi)
      return p
    }
    // the deep: he swims, bobbing slowly, up from the floor as the water arrives
    if z.to == .underwater || z.from == .underwater {
      let water = z.to == .underwater ? z.t : 1 - z.t
      p.lift = water * (13 + 3 * sin(step * 0.55))
      p.mode = .swim
      p.phase = water
      if water > 0.5 { return p }
    }
    // a kick is a bounce
    if let t = hopPhase(step: step) {
      p.lift += Self.hopPx * 4 * t * (1 - t)
      p.mode = t < 0.12 || t > 0.88 ? .squash : .air
      p.phase = t
    } else if ground(step: step) - ground(step: step - 1) > 1.5 {
      p.mode = .climb
    }
    return p
  }

  /// The loop-de-loop's track, as world points `(x, height above the ground)` along its path
  /// for a set piece: what the hero runs round.
  public func loopPoints(_ p: RunnerSetPiece, count: Int = 48) -> [(x: Double, y: Double)] {
    (0...count).map { i in
      let t = Double(i) / Double(count)
      let q = pose(at: p, t: t)
      return (x: Double(p.start) * Self.stepPx + t * Double(p.length) * Self.stepPx + q.dx, y: q.lift)
    }
  }

  private func pose(at p: RunnerSetPiece, t: Double) -> (dx: Double, lift: Double) {
    let a = 2 * Double.pi * t
    return (Self.loopRadius * sin(a), Self.loopRadius * (1 - cos(a)))
  }

  // MARK: scenery numbers

  /// The world pushed along by the boosts so far: the far scenery's extra scroll, in world pixels.
  public func boostPush(step: Double) -> Double {
    var push = 0.0
    for p in setPieces where p.kind == .boost && Double(p.start) <= step {
      push += 120 * (1 - exp(-(step - Double(p.start)) / 9))
    }
    return push
  }

  /// 0...1: how hard the boost is running (a dash panel hit, easing out over its length).
  public func boost(step: Double) -> Double {
    for p in setPieces where p.kind == .boost {
      let t = (step - Double(p.start)) / Double(p.length)
      if t >= 0 && t < 1 { return pow(1 - t, 1.5) }
    }
    return 0
  }

  /// The screen shake in pixels `(x, y)`: a hit on every drop and gate, a thump on every kick.
  public func shake(step: Double) -> (x: Double, y: Double) {
    var amp = 0.0
    for p in setPieces where p.kind == .boost || p.kind == .gate {
      let d = step - Double(p.start)
      if d >= 0 && d < 24 { amp += (p.kind == .boost ? 3.2 : 2.2) * exp(-d / 5) }
    }
    if let s = timeline.sectionIndex(at: step) {
      let d = step - Double(timeline.sections[s].startTick)
      if s > 0 && d >= 0 && d < 6 { amp += 1.2 * exp(-d / 2) }
    }
    let tick = Int((step * 3).rounded(.down))
    let jx = unit(seed, 61, tick) - 0.5
    let jy = unit(seed, 62, tick) - 0.5
    return (jx * 2 * amp, jy * 2 * amp + kickPulse(step: step) * 0.9)
  }

  /// Lava in a buildup: 0...1, rising over the buildup (`StageControlTimeline.fuse`), drained
  /// by the drop.
  public func lava(step: Double) -> Double {
    if let f = timeline.fuse(at: step) { return f.progress }
    if let d = timeline.last(.drop, atOrBefore: step) {
      let t = (step - Double(d.tick)) / 6
      if t >= 0 && t < 1 { return 1 - smooth(t) }
    }
    return 0
  }

  // MARK: helpers

  /// The index of the first element greater than `x` (elements sorted ascending).
  static func upperBound(_ a: [Int], _ x: Double) -> Int {
    var lo = 0
    var hi = a.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if Double(a[mid]) <= x { lo = mid + 1 } else { hi = mid }
    }
    return lo
  }

  /// The first index of `a` whose `step` is at least `x`.
  static func lowerBound<T>(_ a: [T], _ x: Double, step: (T) -> Int) -> Int {
    var lo = 0
    var hi = a.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if Double(step(a[mid])) < x { lo = mid + 1 } else { hi = mid }
    }
    return lo
  }

  public static func == (a: RunnerLevel, b: RunnerLevel) -> Bool {
    a.seed == b.seed && a.totalSteps == b.totalSteps && a.noteSteps == b.noteSteps
      && a.levels == b.levels && a.timeline == b.timeline && a.tempo == b.tempo
  }
}

// MARK: - the key and the zones' colours

/// A zone's palette. The key tints the hills (`keyHue`).
public struct RunnerPalette: Equatable, Sendable {
  public var skyTop: ScopeColor
  public var skyBottom: ScopeColor
  public var far: ScopeColor
  public var mid: ScopeColor
  public var near: ScopeColor
  public var grass: ScopeColor
  public var grassDark: ScopeColor
  public var dirt: ScopeColor
  public var dirtDark: ScopeColor
  /// The pit's and the lava's colours.
  public var abyss: ScopeColor

  public static func of(_ zone: RunnerZone, keyPC: Int = 0) -> RunnerPalette {
    var p: RunnerPalette
    switch zone {
    case .dawn:
      p = RunnerPalette(
        skyTop: rgb(120, 130, 220), skyBottom: rgb(255, 190, 150), far: rgb(150, 130, 190),
        mid: rgb(110, 150, 140), near: rgb(70, 140, 90), grass: rgb(110, 210, 80),
        grassDark: rgb(56, 150, 56), dirt: rgb(204, 126, 66), dirtDark: rgb(150, 86, 46),
        abyss: rgb(30, 20, 50))
    case .meadow:
      p = RunnerPalette(
        skyTop: rgb(70, 140, 250), skyBottom: rgb(178, 226, 255), far: rgb(120, 170, 200),
        mid: rgb(80, 166, 110), near: rgb(52, 136, 72), grass: rgb(92, 204, 64),
        grassDark: rgb(46, 144, 48), dirt: rgb(200, 122, 62), dirtDark: rgb(148, 82, 44),
        abyss: rgb(24, 18, 44))
    case .sky:
      p = RunnerPalette(
        skyTop: rgb(50, 110, 232), skyBottom: rgb(176, 226, 255), far: rgb(176, 208, 250),
        mid: rgb(206, 226, 255), near: rgb(232, 242, 255), grass: rgb(255, 255, 255),
        grassDark: rgb(212, 226, 250), dirt: rgb(190, 210, 244), dirtDark: rgb(150, 178, 232),
        abyss: rgb(70, 120, 220))
    case .underwater:
      p = RunnerPalette(
        skyTop: rgb(6, 38, 108), skyBottom: rgb(30, 128, 184), far: rgb(18, 78, 140),
        mid: rgb(14, 98, 150), near: rgb(12, 116, 136), grass: rgb(240, 214, 130),
        grassDark: rgb(206, 168, 96), dirt: rgb(190, 146, 84), dirtDark: rgb(140, 104, 64),
        abyss: rgb(4, 24, 80))
    case .storm:
      p = RunnerPalette(
        skyTop: rgb(26, 22, 52), skyBottom: rgb(122, 72, 108), far: rgb(54, 42, 84),
        mid: rgb(42, 34, 72), near: rgb(34, 30, 60), grass: rgb(70, 118, 66),
        grassDark: rgb(38, 78, 52), dirt: rgb(110, 62, 60), dirtDark: rgb(76, 42, 46),
        abyss: rgb(255, 96, 24))
    case .castle:
      p = RunnerPalette(
        skyTop: rgb(18, 6, 30), skyBottom: rgb(130, 22, 44), far: rgb(70, 18, 58),
        mid: rgb(50, 14, 50), near: rgb(34, 10, 38), grass: rgb(196, 70, 80),
        grassDark: rgb(128, 40, 64), dirt: rgb(100, 90, 126), dirtDark: rgb(66, 58, 90),
        abyss: rgb(255, 120, 20))
    case .dusk:
      p = RunnerPalette(
        skyTop: rgb(72, 50, 148), skyBottom: rgb(255, 150, 90), far: rgb(142, 76, 128),
        mid: rgb(108, 62, 112), near: rgb(76, 52, 96), grass: rgb(122, 176, 76),
        grassDark: rgb(76, 122, 62), dirt: rgb(172, 108, 84), dirtDark: rgb(120, 76, 72),
        abyss: rgb(30, 18, 54))
    }
    // the key tints the hills: a hue per pitch class
    let tint = ScopeColor.hsla(Double(keyPC % 12) * 30, 55, 48)
    p.far = ScopeColor.lerp(p.far, tint, 0.22)
    p.mid = ScopeColor.lerp(p.mid, tint, 0.2)
    p.near = ScopeColor.lerp(p.near, tint, 0.14)
    return p
  }

  /// The crossfade of two palettes.
  public static func blend(_ a: RunnerPalette, _ b: RunnerPalette, _ t: Double) -> RunnerPalette {
    if t <= 0 { return a }
    if t >= 1 { return b }
    func m(_ x: ScopeColor, _ y: ScopeColor) -> ScopeColor { ScopeColor.lerp(x, y, t) }
    return RunnerPalette(
      skyTop: m(a.skyTop, b.skyTop), skyBottom: m(a.skyBottom, b.skyBottom), far: m(a.far, b.far),
      mid: m(a.mid, b.mid), near: m(a.near, b.near), grass: m(a.grass, b.grass),
      grassDark: m(a.grassDark, b.grassDark), dirt: m(a.dirt, b.dirt),
      dirtDark: m(a.dirtDark, b.dirtDark), abyss: m(a.abyss, b.abyss))
  }
}

/// The deterministic noise and colour helpers the view needs (the module's own are internal).
public enum RunnerNoise {
  /// 0..<1 from (seed, a, b): SplitMix64, the world's only source of variety.
  public static func hash(_ seed: UInt64, _ a: Int, _ b: Int) -> Double { unit(seed, a, b) }
}

extension ScopeColor {
  /// RGB multiplied by `f` (clamped), alpha kept.
  public func shaded(_ f: Double) -> ScopeColor { scaled(f) }

  /// Straight blend of two colours.
  public static func mix(_ a: ScopeColor, _ b: ScopeColor, _ f: Double) -> ScopeColor {
    lerp(a, b, f)
  }
}

/// The hills behind the track, by world x: a pure function the painter and the tests share.
public enum RunnerBackdrop {
  /// Height in pixels of `layer` (0 far, 1 mid, 2 near) at a world x already scrolled by the layer.
  public static func hill(layer: Int, x: Double, seed: UInt64) -> Double {
    func noise(_ x: Double, _ octave: Int) -> Double {
      let i = Int(x.rounded(.down))
      let f = x - Double(i)
      let a = unit(seed, 300 + layer * 10 + octave, i)
      let b = unit(seed, 300 + layer * 10 + octave, i + 1)
      return a + (b - a) * (f * f * (3 - 2 * f))
    }
    switch layer {
    case 0: return 26 + 46 * (0.65 * noise(x / 96, 0) + 0.35 * noise(x / 31, 1))
    case 1: return 12 + 30 * (0.6 * noise(x / 54, 0) + 0.4 * noise(x / 19, 1))
    default: return 4 + 16 * (0.55 * noise(x / 30, 0) + 0.45 * noise(x / 11, 1))
    }
  }

  /// How fast a layer scrolls against the track.
  public static let scroll = [0.12, 0.3, 0.55]
}
