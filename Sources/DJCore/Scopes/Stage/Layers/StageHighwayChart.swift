import Foundation

// StageHighwayChart: the note chart of the "Highway" visualizer (a Guitar Hero / Rock Band style
// note highway). A raw track is a Petri net per part, so every note it will ever play is knowable
// from the nets alone; the chart is that list, built once per track, off the frame path.
//
//   build      `NoteLog.capture(project)` plays the nets tick by tick with no audio and returns
//              every audible note (a tick is a sixteenth, 1-based; the song step is `tick - 1`,
//              the numbering the control timeline and the feed's clock use). Each note is sorted
//              into a ROLE (kick, snare, hat, bass, harmony, arp, melody) from its channel, its
//              GM drum note or its mixer group. dj's rests (`dropGap`, `kickOut`, `bandStop`: the
//              timeline's spans) are taken out, because the runner does not play them.
//   combo      a run of notes with no gap: the count resets when `gapSteps` (a bar) pass with
//              nothing played. Each note stores the count it brings the run to; `combo(at:)`
//              reads it for a step. A visualization, not a game: nothing can be missed.
//   loops      a track without a structure (a loop) repeats every `period` steps (its bars, 4 by
//              default); the chart unrolls over any number of cycles (`visit`). A song does not
//              repeat: its notes end with it.
//
// Pure: a function of (project, timeline). No clock, no randomness.

/// What a note is, for the highway: a lane (or the kick's bar across all of them).
public enum HighwayRole: Int, CaseIterable, Sendable {
  case kick, snare, hat, bass, harmony, arp, melody

  /// The six lanes, left to right: the drums, then the tonal parts from low to high. The kick has
  /// no lane: its notes are a bar across the whole highway.
  public static let lanes: [HighwayRole] = [.snare, .hat, .bass, .harmony, .arp, .melody]

  /// Index into `lanes`; nil for the kick.
  public var lane: Int? { Self.lanes.firstIndex(of: self) }

  /// Parts whose notes rise above the floor with their pitch (gems on stems).
  public var isLifted: Bool { self == .harmony || self == .arp || self == .melody }

  public var title: String {
    switch self {
    case .kick: "KICK"
    case .snare: "SNARE"
    case .hat: "HATS"
    case .bass: "BASS"
    case .harmony: "CHORD"
    case .arp: "ARP"
    case .melody: "LEAD"
    }
  }

  /// The neon of the part.
  public var color: ScopeColor {
    switch self {
    case .kick: rgb(255, 64, 88)
    case .snare: rgb(60, 236, 255)
    case .hat: rgb(255, 228, 72)
    case .bass: rgb(168, 104, 255)
    case .harmony: rgb(64, 255, 156)
    case .arp: rgb(84, 156, 255)
    case .melody: rgb(255, 80, 214)
    }
  }

  /// How long its burst lasts, in steps.
  public var burstSteps: Double {
    switch self {
    case .kick: 4
    case .snare: 3
    case .hat: 2.2
    case .bass: 3.5
    case .harmony: 3
    case .arp: 2.2
    case .melody: 3.5
    }
  }
}

/// One note of the chart.
public struct HighwayNote: Equatable, Sendable {
  /// The song step it sounds on (from 0).
  public var step: Int
  public var role: HighwayRole
  /// MIDI note (a drum's GM key).
  public var pitch: Int
  public var velocity: Int
  /// Sixteenths it is held.
  public var length: Double
  /// A crash, a stinger or a hard hit: drawn bigger.
  public var accent: Bool
  /// The combo after this note (1 for the first of a run).
  public var run: Int

  public init(
    step: Int, role: HighwayRole, pitch: Int, velocity: Int = 100, length: Double = 1,
    accent: Bool = false, run: Int = 0
  ) {
    self.step = step
    self.role = role
    self.pitch = pitch
    self.velocity = velocity
    self.length = length
    self.accent = accent
    self.run = run
  }
}

public struct HighwayChart: Equatable, Sendable {
  /// Sorted by step, then role, then pitch; one entry per (step, role, pitch).
  public let notes: [HighwayNote]
  /// Steps a looping chart repeats over (the song's length for a song).
  public let period: Int
  public let loops: Bool
  /// Per role (`HighwayRole.rawValue`): the lowest and highest pitch played (60...60 for none).
  public let pitchLow: [Int]
  public let pitchHigh: [Int]
  /// A loop whose gaps, wrap included, never reach `gapSteps`: its combo runs on across cycles.
  public let continuous: Bool

  /// A bar of nothing breaks the run.
  public static let gapSteps = 16

  public static let empty = HighwayChart(
    notes: [], period: 64, loops: true, pitchLow: Array(repeating: 60, count: 7),
    pitchHigh: Array(repeating: 60, count: 7), continuous: false)

  init(
    notes: [HighwayNote], period: Int, loops: Bool, pitchLow: [Int], pitchHigh: [Int],
    continuous: Bool
  ) {
    self.notes = notes
    self.period = max(1, period)
    self.loops = loops
    self.pitchLow = pitchLow
    self.pitchHigh = pitchHigh
    self.continuous = continuous
  }

  // MARK: building

  /// The chart of `project` (the PLAYED project: a deck's `netProject`), with the rests of its
  /// control `timeline` taken out. Plays the nets once: call it when the track changes.
  public static func build(_ project: Project, timeline: StageControlTimeline) -> HighwayChart {
    let loops = timeline.totalSteps == 0
    let length = loops ? max(16, NoteLog.length(project)) : timeline.totalSteps
    return build(
      events: NoteLog.capture(project, ticks: length), timeline: timeline, period: length,
      loops: loops)
  }

  /// The chart of a list of note events (tests build these by hand).
  public static func build(
    events: [NoteEvent], timeline: StageControlTimeline = .empty, period: Int, loops: Bool
  ) -> HighwayChart {
    var raw: [HighwayNote] = []
    raw.reserveCapacity(events.count)
    for e in events {
      let step = e.tick - 1
      guard step >= 0, !(loops && step >= period) else { continue }
      let role = role(of: e)
      if rested(role, at: step, timeline) { continue }
      let accent = e.velocity >= 122 || (e.isDrum && (e.note == 49 || e.note == 57))
        || e.group == "stinger"
      raw.append(
        HighwayNote(
          step: step, role: role, pitch: e.note, velocity: e.velocity,
          length: max(1, e.steps.isFinite ? e.steps : 1), accent: accent))
    }
    raw.sort {
      if $0.step != $1.step { return $0.step < $1.step }
      if $0.role != $1.role { return $0.role.rawValue < $1.role.rawValue }
      return $0.pitch < $1.pitch
    }
    // one note per (step, role, pitch); the longer, harder one wins
    var notes: [HighwayNote] = []
    notes.reserveCapacity(raw.count)
    for n in raw {
      if let last = notes.last, last.step == n.step, last.role == n.role, last.pitch == n.pitch {
        notes[notes.count - 1].length = max(last.length, n.length)
        notes[notes.count - 1].velocity = max(last.velocity, n.velocity)
        notes[notes.count - 1].accent = last.accent || n.accent
        continue
      }
      notes.append(n)
    }
    // runs
    var run = 0
    var prev: Int?
    for i in notes.indices {
      if let p = prev, notes[i].step - p > gapSteps { run = 0 }
      run += 1
      notes[i].run = run
      prev = notes[i].step
    }
    var lo = Array(repeating: Int.max, count: HighwayRole.allCases.count)
    var hi = Array(repeating: Int.min, count: HighwayRole.allCases.count)
    for n in notes {
      lo[n.role.rawValue] = min(lo[n.role.rawValue], n.pitch)
      hi[n.role.rawValue] = max(hi[n.role.rawValue], n.pitch)
    }
    for i in lo.indices where lo[i] > hi[i] {
      lo[i] = 60
      hi[i] = 60
    }
    var continuous = false
    if loops, let first = notes.first, let last = notes.last {
      continuous = first.step + period - last.step <= gapSteps
      for i in 1..<max(1, notes.count) where notes[i].step - notes[i - 1].step > gapSteps {
        continuous = false
      }
    }
    return HighwayChart(
      notes: notes, period: period, loops: loops, pitchLow: lo, pitchHigh: hi,
      continuous: continuous)
  }

  /// Which part plays a note: a drum by its GM key, a tonal part by its mixer group (else its net
  /// id), else by register.
  public static func role(of e: NoteEvent) -> HighwayRole {
    if e.isDrum {
      switch drumKind(e.note) {
      case "kick": return .kick
      case "snare", "clap": return .snare
      default: return .hat
      }
    }
    let g = e.group.lowercased()
    let n = e.net.lowercased()
    func has(_ words: [String]) -> Bool { words.contains { g.contains($0) || n.contains($0) } }
    if has(["bass"]) { return .bass }
    if has(["arp"]) { return .arp }
    if has(["stinger", "hit"]) { return .arp }
    if has(["melody", "lead", "vocal", "solo"]) { return .melody }
    if has(["harmony", "chord", "pad", "texture", "string"]) { return .harmony }
    return e.note < 48 ? .bass : .melody
  }

  /// The runner does not play a note inside a rest span of the timeline: the drop gap takes the
  /// rhythm section, the kick-out the kick, the band stop everything but the lead.
  static func rested(_ role: HighwayRole, at step: Int, _ t: StageControlTimeline) -> Bool {
    guard !t.events.isEmpty else { return false }
    let s = Double(step)
    if t.covering(.dropGap, at: s) != nil, role != .harmony, role != .arp, role != .melody {
      return true
    }
    if role == .kick, t.covering(.kickOut, at: s) != nil { return true }
    if role != .melody, t.covering(.bandStop, at: s) != nil { return true }
    return false
  }

  // MARK: queries

  /// The normalised pitch of a note within its part's range, 0...1.
  public func pitch01(_ n: HighwayNote) -> Double {
    let lo = pitchLow[n.role.rawValue]
    let hi = pitchHigh[n.role.rawValue]
    return hi > lo ? Double(n.pitch - lo) / Double(hi - lo) : 0.5
  }

  /// Notes whose step lies in `from <= step < to`, by index (binary search).
  func indices(from: Int, to: Int) -> Range<Int> {
    guard to > from, !notes.isEmpty else { return 0..<0 }
    return lowerBound(from)..<lowerBound(to)
  }

  private func lowerBound(_ step: Int) -> Int {
    var lo = 0
    var hi = notes.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if notes[mid].step < step { lo = mid + 1 } else { hi = mid }
    }
    return lo
  }

  /// Every note sounding at an (absolute) step in `lo ... hi`, in order of step, a looping chart
  /// unrolled over its cycles. `body(note, absoluteStep, cycle)`.
  public func visit(
    from lo: Double, to hi: Double, _ body: (HighwayNote, Double, Int) -> Void
  ) {
    guard !notes.isEmpty, hi >= lo else { return }
    if !loops {
      let a = max(0, Int(lo.rounded(.up)))
      let b = Int(hi.rounded(.down)) + 1
      for i in indices(from: a, to: b) { body(notes[i], Double(notes[i].step), 0) }
      return
    }
    let p = Double(period)
    var cycle = max(0, Int((lo / p).rounded(.down)))
    while Double(cycle) * p <= hi {
      let base = cycle * period
      let a = max(0, Int(lo.rounded(.up)) - base)
      let b = Int(hi.rounded(.down)) - base + 1
      for i in indices(from: a, to: min(b, period)) {
        body(notes[i], Double(base + notes[i].step), cycle)
      }
      cycle += 1
    }
  }

  /// The combo at `step`: the notes in the run that has not been broken by a gap. 0 before the
  /// first note, and again once a bar passes with nothing played.
  public func combo(at step: Double) -> Int {
    guard !notes.isEmpty, step >= 0 else { return 0 }
    let p = Double(period)
    let cycle = loops ? Int((step / p).rounded(.down)) : 0
    let local = step - Double(cycle) * p
    // last note at or before `local`
    var lo = 0
    var hi = notes.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if Double(notes[mid].step) <= local { lo = mid + 1 } else { hi = mid }
    }
    let carry = loops && continuous ? cycle * notes.count : 0
    guard lo > 0 else { return carry }
    let n = notes[lo - 1]
    if local - Double(n.step) > Double(Self.gapSteps), !(loops && continuous) { return 0 }
    return carry + n.run
  }

  /// Notes in the last `steps` before `step` (how busy it is): a density for the camera and the
  /// star glow.
  public func density(at step: Double, steps: Int = 16) -> Int {
    var n = 0
    visit(from: step - Double(steps), to: step) { _, abs, _ in if abs < step { n += 1 } }
    return n
  }
}
