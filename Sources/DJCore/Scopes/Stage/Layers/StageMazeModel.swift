import Foundation

// StageMazeModel: the "Maze" solo visualizer, the playing deck's Petri net as a Pac-Man maze.
// The model is the picture's logic as values (the layer in DJViews only paints a `MazeScene`);
// `StageMazeLayoutTests` / `StageMazeModelTests` hold it.
//
//   corridors   every ring net of the LEAD deck is one closed corridor (`MazeLayout`: a ring of
//               N places folds into a serpentine of 2, 4, 6… rows, so 16 to 1024 steps all fit).
//               Rings stack by register: stinger and arp high, melody, harmony, bass, and the drum
//               kit under them with the kick lowest.
//   hero        the ring's one token is Pac-Man. It sits on step `s = tick - 1 + phase` of the
//               lead clock (what `NetSnapshot` calls the token, made continuous), one node per
//               sixteenth, mouth shut on the step and open between, so it chomps on the grid.
//   pellets     every place is a pellet; a place whose transition carries a MIDI note is a big
//               coloured one (a power pellet from velocity 110; a stinger's is a fruit). Nodes the
//               hero has passed this lap are eaten; the lap rolls over and the maze refills, so
//               the whole state is a function of (net, step), also on a seek or a replay.
//   score       the pellets eaten since the track began: 10 for a place, 10 x velocity for a note,
//               popped up at the node for a few steps. Only unmuted rings score. HIGH SCORE is the
//               best finished track of this run; STREAK counts steps in a row that ate a note.
//   walls       a muted ring is walled off: its corridor floods blue, its pellets are gone.
//   ghosts      the other deck's tokens: one ghost per ring it shares a role with, at the same
//               fraction round the corridor (in phase with the hero = on top of it). A Wander move
//               (`StageWanderDeck.step` going up) sends a ghost on a sprint round a corridor for
//               two bars, its colour from the move kind, with the move in the ticker.
//   power       a macro running on the lead deck, or the first two bars of a drop, is power-pellet
//               mode: every ghost turns blue and flees, flickering white for the last steps.
//   states      READY! at the start of a track, GAME OVER when the deck stops or the song ends,
//               INSERT COIN with no ring net on the deck. Lives are the net decks.
//
// Deterministic: positions and eaten pellets come from the step, the sprints from the move's
// step and the track's seed; only the 1UP blink and the ghosts' easing use `now` / `dt`.
// No audio-thread access; nothing here allocates on the render path.

/// What a ring does in the mix, which decides its row, its colour and its fate when the maze is
/// too small for all of them.
public enum MazeRole: String, CaseIterable, Sendable {
  case stinger, arp, melody, other, harmony, bass, hat, perc, snare, kick

  /// Velocity from which a note's pellet is a power pellet.
  public static let powerVelocity = 110

  /// Top to bottom on the screen.
  public var rank: Int {
    switch self {
    case .stinger: 0
    case .arp: 1
    case .melody: 2
    case .other: 3
    case .harmony: 4
    case .bass: 5
    case .hat: 6
    case .perc: 7
    case .snare: 8
    case .kick: 9
    }
  }

  /// Lower stays when rings have to be left out.
  public var importance: Int {
    switch self {
    case .kick: 0
    case .bass: 1
    case .melody: 2
    case .harmony: 3
    case .snare: 4
    case .hat: 5
    case .arp: 6
    case .perc: 7
    case .other: 8
    case .stinger: 9
    }
  }

  public var color: ScopeColor {
    switch self {
    case .kick: ScopeColor(r8: 255, g8: 70, b8: 70)
    case .snare: ScopeColor(r8: 255, g8: 160, b8: 50)
    case .hat: ScopeColor(r8: 70, g8: 230, b8: 255)
    case .perc: ScopeColor(r8: 255, g8: 130, b8: 210)
    case .bass: ScopeColor(r8: 165, g8: 120, b8: 255)
    case .harmony: ScopeColor(r8: 90, g8: 255, b8: 140)
    case .melody: ScopeColor(r8: 255, g8: 244, b8: 130)
    case .arp: ScopeColor(r8: 90, g8: 255, b8: 225)
    case .stinger: ScopeColor(r8: 255, g8: 90, b8: 90)
    case .other: ScopeColor(r8: 200, g8: 200, b8: 255)
    }
  }

  /// A role from what a net says about itself. `channel` 10...15 is percussion, as in
  /// `ScopeLane`.
  public static func of(netId: String, riffGroup: String, instrument: String, channel: Int)
    -> MazeRole
  {
    let key = (riffGroup.isEmpty ? netId : riffGroup).lowercased()
    let inst = instrument.lowercased()
    func has(_ words: String...) -> Bool { words.contains { key.contains($0) } }
    if key.hasPrefix("hit") { return .stinger }
    if has("kick", "bd") { return .kick }
    if has("snare", "clap", "rim") { return .snare }
    if has("hat", "hh", "cym", "ride", "shaker") { return .hat }
    if has("perc", "tom", "drum", "conga", "bongo") || (10...15).contains(channel) { return .perc }
    if has("bass") || inst.contains("bass") { return .bass }
    if has("arp") { return .arp }
    if has("melod", "lead", "vocal", "solo") { return .melody }
    if has("harm", "chord", "pad", "stab", "key", "organ") { return .harmony }
    if has("stinger", "fx", "sweep", "riser") { return .stinger }
    return .other
  }
}

/// One ring net as the maze reads it (made from the panels and the project by the model, or by a
/// test).
public struct MazeRingInput: Equatable, Sendable {
  public var id: String
  public var deck: String
  public var netId: String
  public var role: MazeRole
  public var size: Int
  /// Per node: the velocity of the note its transition plays, 0 for a place with none.
  public var velocities: [Int]
  /// The place that holds the token.
  public var token: Int
  public var muted: Bool

  public init(
    id: String, deck: String, netId: String, role: MazeRole, size: Int, velocities: [Int],
    token: Int, muted: Bool = false
  ) {
    self.id = id
    self.deck = deck
    self.netId = netId
    self.role = role
    self.size = size
    self.velocities = velocities
    self.token = token
    self.muted = muted
  }
}

extension MazeRingInput {
  /// The ring nets of a project, one per logical track (the first variant of each riff group),
  /// the way the stage's panels pick them (`expandVariants` off). Control nets and anything that
  /// is not a composer ring are left out. A token sits on place 0, nothing is muted.
  public static func rings(of project: Project, deck: String = "A") -> [MazeRingInput] {
    var seen = Set<String>()
    var out: [MazeRingInput] = []
    for (id, nb) in project.nets.pairs {
      guard nb.role != "control", let shape = RingShape(nb) else { continue }
      let key = nb.riffGroup.isEmpty ? id : nb.riffGroup
      guard seen.insert(key).inserted else { continue }
      out.append(
        MazeRingInput(
          id: "\(deck)/\(id)", deck: deck, netId: id,
          role: MazeRole.of(
            netId: id, riffGroup: nb.riffGroup, instrument: nb.track.instrument,
            channel: nb.track.channel),
          size: shape.size, velocities: shape.velocities, token: 0))
    }
    return out
  }
}

/// Everything one frame of the maze reads.
public struct MazeInput: Sendable {
  public var rings: [MazeRingInput]
  public var leadDeck: String
  /// Song step of the lead deck, continuous: `tick - 1 + tickPhase`, at least 0.
  public var step: Double
  public var transport: ScopeTransport
  /// A macro is running on the lead deck.
  public var macro: Bool
  public var timeline: StageControlTimeline
  /// Which song (`ScopeFeed.trackSerial`): a change starts a new game.
  public var trackSerial: Int32
  public var wander: [StageWanderDeck]
  /// Net decks that have a panel (the lives).
  public var decks: Int

  public init(
    rings: [MazeRingInput] = [], leadDeck: String = "", step: Double = 0,
    transport: ScopeTransport = .playing, macro: Bool = false,
    timeline: StageControlTimeline = .empty, trackSerial: Int32 = 0,
    wander: [StageWanderDeck] = [], decks: Int = 1
  ) {
    self.rings = rings
    self.leadDeck = leadDeck
    self.step = max(0, step)
    self.transport = transport
    self.macro = macro
    self.timeline = timeline
    self.trackSerial = trackSerial
    self.wander = wander
    self.decks = decks
  }
}

// MARK: scene

public struct MazeText: Equatable, Sendable {
  public enum Align: Sendable { case left, center, right }
  public var text: String
  /// The anchor: left, centre or right edge by `align`, top edge.
  public var x: Double
  public var y: Double
  /// Side of one font cell, points.
  public var pixel: Double
  public var color: ScopeColor
  public var align: Align
  /// A black plate behind it (a banner).
  public var plate: Bool

  public var width: Double { Double(MazeFont.width(text)) * pixel }
  public var height: Double { Double(MazeFont.glyphHeight) * pixel }
  /// The left edge.
  public var left: Double {
    switch align {
    case .left: x
    case .center: x - width / 2
    case .right: x - width
    }
  }
}

public struct MazePopup: Equatable, Sendable {
  public var node: Int
  public var points: Int
  /// 0 at the bite to 1 as it goes.
  public var age: Double
  public var note: Bool
}

public struct MazeRingScene: Equatable, Sendable {
  /// Index into `MazeScene.layout.corridors`.
  public var corridor: Int
  public var role: MazeRole
  public var muted: Bool
  public var velocities: [Int]
  /// The hero's place along the corridor in nodes, 0..<size.
  public var pos: Double
  /// Nodes `0...eaten` are eaten this lap (-1: none).
  public var eaten: Int
  /// 0 shut (on the step) to 1 wide open (between steps).
  public var mouth: Double
  public var hero: StagePoint
  public var heading: Double
  public var popups: [MazePopup]
  /// 0...1 brightness the walls take after a note was eaten.
  public var glow: Double
  /// 0...1 flash of a lap just completed (long rings only).
  public var lapFlash: Double
}

public enum MazeGhostMode: Sendable { case chase, scared, eyes }

public struct MazeGhost: Equatable, Sendable {
  public var point: StagePoint
  public var heading: Double
  public var color: ScopeColor
  public var mode: MazeGhostMode
  /// Scared and about to turn back (white flicker).
  public var flicker: Bool
  /// The ring it runs on.
  public var corridor: Int

  public init(
    point: StagePoint, heading: Double, color: ScopeColor, mode: MazeGhostMode, flicker: Bool,
    corridor: Int
  ) {
    self.point = point
    self.heading = heading
    self.color = color
    self.mode = mode
    self.flicker = flicker
    self.corridor = corridor
  }

  /// Ghost colours: Blinky, Pinky, Inky, Clyde.
  public static let palette: [ScopeColor] = [
    ScopeColor(r8: 255, g8: 0, b8: 0), ScopeColor(r8: 255, g8: 184, b8: 255),
    ScopeColor(r8: 0, g8: 255, b8: 255), ScopeColor(r8: 255, g8: 184, b8: 82),
  ]
}

public enum MazeBanner: Equatable, Sendable {
  case none, ready, gameOver, insertCoin
}

public struct MazeScene: Equatable, Sendable {
  public var width = 0.0
  public var height = 0.0
  /// Points per design unit (1 at 1100 x 760).
  public var unit = 1.0
  /// Side of a font cell.
  public var pixel = 3.0
  /// The framed playfield.
  public var field = StageRect(x: 0, y: 0, w: 0, h: 0)
  public var layout = MazeLayout.empty
  public var rings: [MazeRingScene] = []
  public var ghosts: [MazeGhost] = []
  public var power = false
  public var banner = MazeBanner.none
  public var texts: [MazeText] = []
  /// Pac-Man icons in the footer: the net decks.
  public var lives = 0
  /// Fruit icons for the sections gone by (`MazeFruit` indices, oldest first).
  public var fruits: [Int] = []
  /// The step shown.
  public var step = 0.0
  /// Blink phase for the energizers (every two steps).
  public var blink = false
  /// The 1UP label is lit.
  public var oneUp = true
  public var score = 0
  public var highScore = 0
  public var streak = 0

  public init() {}
}

public enum MazeFruit {
  /// Level fruits, cherry first.
  public static let names = ["cherry", "strawberry", "orange", "apple", "melon", "galaxian", "bell", "key"]
}

// MARK: model

@MainActor
public final class StageMazeModel: StageLayerModel {
  /// Steps a note's score stays up.
  public static let popupSteps = 5.0
  /// Steps a Wander sprint lasts: two bars.
  public static let sprintSteps = 32.0
  /// Steps a drop keeps the ghosts blue.
  public static let powerSteps = 32.0
  /// Steps a track shows READY! for.
  public static let readySteps = 20.0

  public private(set) var scene = MazeScene()
  static var ghostColors: [ScopeColor] { MazeGhost.palette }

  // game state
  private var serial: Int32?
  private var score = 0
  private var highScore = 0
  private var streak = 0
  private var bestStreak = 0
  private var lastScored = -1
  private var ringsKey: [MazeRingSpec] = []
  private var layout = MazeLayout.empty
  private var layoutArea = StageRect(x: -1, y: -1, w: 0, h: 0)
  private var layoutUnit = 0.0
  // other deck's ghosts, eased
  private var ghostPos: [String: Double] = [:]
  // wander
  private var wanderSeen: [String: Int] = [:]
  private var sprints: [Sprint] = []
  private var epochSeen = -1
  // from the feed
  private var timeline = StageControlTimeline.empty
  private var builtSerial: Int32?
  private var builtHasProject = false
  private var shapes: [String: RingShape] = [:]
  private var shapesSerial: Int32?
  private var scenes = [MazeScene(), MazeScene()]
  private var current = 0

  struct Sprint: Equatable {
    var deck: String
    var kind: WanderMoveKind
    var born: Double
    var detail: String
    var seed: UInt64
  }

  public init() {}

  public func reset() {
    ghostPos = [:]
    sprints = []
    wanderSeen = [:]
  }

  // MARK: per frame

  public func advance(_ ctx: StageContext) {
    guard ctx.visualizer == .maze else { return }
    if epochSeen != ctx.epoch {
      if epochSeen >= 0 { sprints = [] }
      epochSeen = ctx.epoch
    }
    advance(ctx, input: input(from: ctx))
  }

  /// One frame from explicit inputs (tests, and `advance(_:)`).
  public func advance(_ ctx: StageContext, input: MazeInput) {
    compose(
      width: ctx.width, height: ctx.height, input: input, now: ctx.now, dt: ctx.dt,
      level: ctx.vizLevel)
  }

  /// One frame without a context.
  public func advance(
    width: Double, height: Double, input: MazeInput, now: Double = 0, dt: Double = 1,
    level: Int = 0
  ) {
    compose(width: width, height: height, input: input, now: now, dt: dt, level: level)
  }

  // MARK: reading the stage

  func input(from ctx: StageContext) -> MazeInput {
    guard let feed = ctx.feed else { return MazeInput(decks: 0) }
    let hasProject = feed.leadProject != nil
    if builtSerial != feed.trackSerial || builtHasProject != hasProject {
      builtSerial = feed.trackSerial
      builtHasProject = hasProject
      timeline = feed.leadProject.map { StageControlTimeline.build($0) } ?? .empty
    }
    if shapesSerial != feed.trackSerial {
      shapesSerial = feed.trackSerial
      shapes = [:]
    }
    let lead = feed.leadDeck ?? ctx.panels.first?.deck ?? ""
    var rings: [MazeRingInput] = []
    var decks = Set<String>()
    for p in ctx.panels {
      guard let project = feed.project(deck: p.deck), let nb = project.nets[p.netId] else {
        continue
      }
      let key = "\(p.deck)/\(p.netId)"
      let shape: RingShape
      if let known = shapes[key] {
        shape = known
      } else if let made = RingShape(nb) {
        shapes[key] = made
        shape = made
      } else {
        continue
      }
      decks.insert(p.deck)
      var token = 0
      if let k = p.tokens.firstIndex(where: { $0 > 0.5 }), k < p.shape.placeIds.count {
        let id = p.shape.placeIds[k]
        token = Int(id.dropFirst()) ?? k
      }
      rings.append(
        MazeRingInput(
          id: key, deck: p.deck, netId: p.netId,
          role: MazeRole.of(
            netId: p.netId, riffGroup: p.riffGroup, instrument: nb.track.instrument,
            channel: nb.track.channel),
          size: shape.size, velocities: shape.velocities, token: token % max(1, shape.size),
          muted: p.muted))
    }
    let c = feed.clock
    return MazeInput(
      rings: rings, leadDeck: lead, step: max(0, Double(c.tick - 1) + c.tickPhase),
      transport: c.transport, macro: ctx.macroRunning, timeline: timeline,
      trackSerial: feed.trackSerial, wander: ctx.wander, decks: max(decks.count, rings.isEmpty ? 0 : 1))
  }

  // MARK: composition

  private func compose(
    width w: Double, height h: Double, input: MazeInput, now: Double, dt: Double, level: Int
  ) {
    current = 1 - current
    var s = scenes[current]
    scenes[current] = MazeScene()
    defer { scenes[current] = s; scene = s }

    let unit = min(2.2, max(0.45, min(w / 1100, h / 760)))
    let px = max(2, (3 * unit).rounded())
    let step = input.step

    // a new song is a new game
    if serial != input.trackSerial {
      if serial != nil { highScore = max(highScore, score) }
      serial = input.trackSerial
      score = 0
      streak = 0
      bestStreak = 0
      lastScored = step <= 1 ? -1 : Int(step.rounded(.down))
      ghostPos = [:]
      sprints = []
      wanderSeen = [:]
    }

    s.width = w
    s.height = h
    s.unit = unit
    s.pixel = px
    s.step = step
    s.blink = Int(step / 2) % 2 == 0
    s.oneUp = Int(now * 2) % 2 == 0

    // the frame
    let headerH = 33 * px
    let footerH = 12 * px
    let field = StageRect(x: 3 * px, y: headerH, w: w - 6 * px, h: max(0, h - headerH - footerH))
    s.field = field

    // lead rings -> corridors
    // (the four Hit stingers are one-shots the performer fires: one corridor of fruit stands
    // for them, not four)
    var haveStinger = false
    let leadRings = input.rings.filter { r in
      guard r.deck == input.leadDeck, r.size >= 2 else { return false }
      if r.role == .stinger {
        if haveStinger { return false }
        haveStinger = true
      }
      return true
    }
    let specs = leadRings.map {
      MazeRingSpec(id: $0.id, size: $0.size, rank: $0.role.rank, importance: $0.role.importance)
    }
    let area = StageRect(
      x: field.x + 4 * unit, y: field.y + 4 * unit, w: field.w - 8 * unit, h: field.h - 8 * unit)
    if specs != ringsKey || area != layoutArea || unit != layoutUnit {
      ringsKey = specs
      layoutArea = area
      layoutUnit = unit
      layout = MazeLayout.solve(rings: specs, area: area, unit: unit)
    }
    s.layout = layout

    // scoring (steps passed since the last frame)
    let playing = input.transport == .playing || input.transport == .scrubbing
    let newest = Int(step.rounded(.down))
    if newest < lastScored || newest - lastScored > 64 {
      lastScored = newest
    } else if playing && newest > lastScored {
      for t in (lastScored + 1)...newest { eat(step: t, in: leadRings) }
      lastScored = newest
    }
    s.score = score
    s.highScore = max(highScore, score)
    s.streak = streak

    // rings
    let frac = step - step.rounded(.down)
    let mouth = sin(Double.pi * frac)
    s.rings.removeAll(keepingCapacity: true)
    for (ci, src) in layout.source.enumerated() {
      let r = leadRings[src]
      let n = Double(r.size)
      var pos = step.truncatingRemainder(dividingBy: n)
      if pos < 0 { pos += n }
      let whole = Int(pos.rounded(.down))
      let corridor = layout.corridors[ci]
      let (pt, heading) = corridor.at(node: pos)
      var popups: [MazePopup] = []
      var glow = 0.0
      if !r.muted {
        for j in 0...Int(Self.popupSteps) {
          let age = (pos - Double(whole)) + Double(j)
          if age >= Self.popupSteps { break }
          guard Int(step.rounded(.down)) - j >= 0 else { break }
          let k = (((whole - j) % r.size) + r.size) % r.size
          guard k < r.velocities.count else { continue }
          let v = r.velocities[k]
          // a lap's first nodes are eaten before the previous lap's last: both are shown
          if v > 0 {
            popups.append(
              MazePopup(node: k, points: 10 * v, age: age / Self.popupSteps, note: true))
            glow = max(glow, 1 - age / 3)
          }
        }
      }
      let lap = r.size >= 32 && step >= n && pos < 6 ? 1 - pos / 6 : 0
      s.rings.append(
        MazeRingScene(
          corridor: ci, role: r.role, muted: r.muted, velocities: r.velocities, pos: pos,
          eaten: whole, mouth: mouth, hero: pt, heading: heading, popups: popups,
          glow: max(0, glow), lapFlash: lap))
    }

    // power pellet mode
    var left: Double?
    if let d = input.timeline.covering(.drop, at: step) {
      let into = step - Double(d.tick)
      if into < Self.powerSteps { left = Self.powerSteps - into }
    }
    let power = input.macro || left != nil
    let flicker = !input.macro && (left ?? 99) < 8 && Int(step * 2) % 2 == 0
    s.power = power

    // ghosts: the other deck's tokens
    s.ghosts.removeAll(keepingCapacity: true)
    var alive = Set<String>()
    var used = Set<String>()
    var count = 0
    let others = input.rings.filter { $0.deck != input.leadDeck && $0.size >= 2 }
    for ci in layout.corridors.indices where count < 4 {
      let lead = leadRings[layout.source[ci]]
      guard
        let o = others.first(where: { $0.role == lead.role && !used.contains($0.id) })
      else { continue }
      used.insert(o.id)
      let key = "\(o.id)"
      alive.insert(key)
      let target = Double(o.token)
      var p = ghostPos[key] ?? target
      var d = target - p
      let on = Double(o.size)
      d -= on * (d / on).rounded()
      p += d * (1 - exp(-max(0, dt) * 14))
      if p < 0 { p += on } else if p >= on { p -= on }
      ghostPos[key] = p
      let corridor = layout.corridors[ci]
      let node = p / on * Double(lead.size)
      let (pt, heading) = corridor.at(node: node)
      s.ghosts.append(
        MazeGhost(
          point: pt, heading: power ? heading + Double.pi : heading,
          color: Self.ghostColors[count % 4], mode: power ? .scared : .chase,
          flicker: power && flicker, corridor: ci))
      count += 1
    }
    for k in ghostPos.keys where !alive.contains(k) { ghostPos[k] = nil }

    // ghosts: wander sprints
    track(wander: input.wander, step: step, seed: input.timeline.seed)
    sprints.removeAll { step < $0.born || step - $0.born > Self.sprintSteps }
    for (i, sp) in sprints.enumerated() where !layout.corridors.isEmpty {
      let ci = Int(sp.seed % UInt64(layout.corridors.count))
      let size = Double(layout.corridors[ci].size)
      let age = step - sp.born
      let start = Double(sp.seed >> 8 % UInt64(layout.corridors[ci].size))
      let (pt, heading) = layout.corridors[ci].at(node: start + age * max(1.5, size / 24))
      s.ghosts.append(
        MazeGhost(
          point: pt, heading: heading, color: Self.sprintColor(sp.kind, i),
          mode: age > Self.sprintSteps - 4 ? .eyes : (power ? .scared : .chase),
          flicker: power && flicker, corridor: ci))
    }

    // lives, fruit
    s.lives = input.decks
    if let idx = input.timeline.sectionIndex(at: step), !input.timeline.sections.isEmpty {
      let from = max(0, idx - 6)
      s.fruits = Array(from...idx).map { $0 % MazeFruit.names.count }
    }

    // state
    let unstarted = step < 1 && input.transport != .playing
    if leadRings.isEmpty {
      s.banner = .insertCoin
    } else if input.transport == .playing && step < Self.readySteps {
      s.banner = .ready
    } else if unstarted {
      s.banner = .ready
    } else if input.transport == .stopped || input.transport == .ended {
      s.banner = .gameOver
    } else {
      s.banner = .none
    }

    s.texts = hud(s, input: input, px: px)
  }

  // MARK: scoring

  private func eat(step t: Int, in rings: [MazeRingInput]) {
    var noted = false
    for r in rings where !r.muted && r.size > 0 {
      let k = t % r.size
      let v = k < r.velocities.count ? r.velocities[k] : 0
      if v > 0 {
        score += 10 * v
        noted = true
      } else {
        score += 10
      }
    }
    if noted {
      streak += 1
      bestStreak = max(bestStreak, streak)
    } else {
      streak = 0
    }
  }

  // MARK: wander

  private func track(wander: [StageWanderDeck], step: Double, seed: UInt64) {
    for d in wander {
      guard d.on else {
        wanderSeen[d.deck] = nil
        continue
      }
      if let seen = wanderSeen[d.deck], d.step > seen, let move = d.moves.last {
        sprints.append(
          Sprint(
            deck: d.deck, kind: move.kind, born: step, detail: move.detail,
            seed: stageHash(seed, d.step, Int(step.rounded(.down)))))
        if sprints.count > 6 { sprints.removeFirst() }
      }
      wanderSeen[d.deck] = d.step
    }
  }

  static func sprintColor(_ kind: WanderMoveKind, _ i: Int) -> ScopeColor {
    switch kind {
    case .role, .stem: ghostColors[0]
    case .macro, .fx, .stinger: ghostColors[1]
    case .seed, .instrument: ghostColors[2]
    case .structure, .genre, .palette: ghostColors[3]
    }
  }

  // MARK: HUD

  private func hud(_ s: MazeScene, input: MazeInput, px: Double) -> [MazeText] {
    let white = ScopeColor(r8: 255, g8: 255, b8: 255)
    let yellow = ScopeColor(r8: 255, g8: 230, b8: 0)
    let red = ScopeColor(r8: 255, g8: 40, b8: 40)
    let cyan = ScopeColor(r8: 0, g8: 255, b8: 255)
    let w = s.width
    var out: [MazeText] = []
    func add(_ t: String, _ x: Double, _ y: Double, _ c: ScopeColor, _ a: MazeText.Align = .left,
      plate: Bool = false, pixel: Double? = nil)
    {
      out.append(
        MazeText(
          text: MazeFont.sanitize(t), x: x, y: y, pixel: pixel ?? px, color: c, align: a,
          plate: plate))
    }
    let top = 3 * px
    let line2 = top + 10 * px
    let left = 4 * px
    if s.oneUp { add("1UP", left + 14 * px, top, white, .left) }
    add(String(s.score), left + 48 * px, line2, white, .right)
    add("HIGH SCORE", w / 2, top, white, .center)
    add(String(s.highScore), w / 2 + 5 * px, line2, white, .center)
    let bar = Int(s.step / 16) + 1
    add("BAR \(bar)", w - left, top, white, .right)
    if let idx = input.timeline.sectionIndex(at: s.step) {
      add(input.timeline.sections[idx].name, w - left, line2, cyan, .right)
    }

    // the ticker, under the header (the footer's middle is the stage's own stats line's)
    let fy = top + 20 * px
    let maxChars = max(8, Int((w * 0.5) / (6 * px)))
    var ticker = "STREAK \(s.streak)"
    if let sp = sprints.last, s.step - sp.born < 48 {
      ticker = "\(sp.deck): \(sp.detail)"
    }
    var t = MazeFont.sanitize(ticker)
    if t.count > maxChars { t = String(t.prefix(maxChars)) }
    out.append(
      MazeText(
        text: t, x: w / 2, y: fy, pixel: px, color: s.power ? cyan : yellow, align: .center,
        plate: false))

    switch s.banner {
    case .ready:
      let cy = s.field.y + s.field.h / 2
      add("PLAYER ONE", w / 2, cy - 10 * px, cyan, .center, plate: true)
      add("READY!", w / 2, cy + 2 * px, yellow, .center, plate: true)
    case .gameOver:
      add("GAME OVER", w / 2, s.field.y + s.field.h / 2 - 3.5 * px, red, .center, plate: true)
    case .insertCoin:
      let cy = s.field.y + s.field.h / 2
      if Int(s.step) % 2 == 0 || s.oneUp {
        add("INSERT COIN", w / 2, cy - 5 * px, yellow, .center, plate: true, pixel: px * 1.5)
      }
      add("LOAD A NET DECK", w / 2, cy + 8 * px, white, .center)
    case .none:
      break
    }
    return out
  }
}
