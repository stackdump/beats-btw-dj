import CryptoKit
import Foundation

// A performance as data: the decks' starting contents, the mixer's starting state and the
// stream of inputs (controller messages and UI actions), each stamped with the engine
// frame it arrived on. Canonical JSON → CID, the way a beats track is content-addressed
// (share/codec.js: canonicalizeJSON → sha256 → CIDv1 dag-json), so a set can be named,
// compared and re-rendered by anyone holding the same samples.

public enum SessionError: Error, Equatable {
  /// A session starts with every deck stopped at its beginning.
  case notAtRest(deck: String)
  /// The deck holds something a session can't name (a hand-built net, not a `TrackSpec`).
  case unrecordable(deck: String)
  case badSchema
  case cidMismatch
  case missingSample(id: String)
}

/// Content id of decoded audio: sha256 over the rate and both channels' float bits.
extension SampleBuffer {
  public var contentID: String {
    var h = SHA256()
    var rate = sampleRate.bitPattern
    withUnsafeBytes(of: &rate) { h.update(bufferPointer: $0) }
    h.update(bufferPointer: UnsafeRawBufferPointer(start: left, count: length * 4))
    if right != left {
      h.update(bufferPointer: UnsafeRawBufferPointer(start: right, count: length * 4))
    }
    return h.finalize().map { String(format: "%02x", $0) }.joined()
  }
}

/// What a deck holds. Raw-`nets` payloads are equal when their canonical JSON is (a session
/// read back from its canonical text has them in sorted key order).
public enum DeckSourceDescriptor: Equatable, Sendable {
  case none
  /// Audio, by content id. The built-in demo loop is `demo-loop`. The grid is recorded so
  /// a replay doesn't depend on re-running the tempo analysis.
  case sample(id: String, title: String, grid: BeatGrid?)
  case net(TrackSpec)
  /// A raw-`nets` beats share: the envelope payload as given (its CID is `shareCID` of it).
  /// It plays `Share.rawNetsProject()` — the nets verbatim, arranged and overridden as the
  /// browser does — so a session names the share, not the project.
  case rawNets(payload: JSONValue)

  public static let demoID = "demo-loop"

  /// The seed a raw-`nets` deck picks its sampled instruments with: the envelope's `seed`
  /// when it has a number there, else 0 (the composed path uses the spec's seed).
  static func voicingSeed(rawNets payload: JSONValue) -> Double {
    if case .number(let s)? = payload["seed"] { return s }
    return 0
  }

  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.none, .none): return true
    case (.sample(let i, let t, let g), .sample(let j, let u, let h)):
      return i == j && t == u && g == h
    case (.net(let x), .net(let y)): return x == y
    case (.rawNets(let p), .rawNets(let q)): return p == q || p.canonicalJS == q.canonicalJS
    default: return false
    }
  }
}

/// Per-deck knobs at the start of a session.
public struct DeckParams: Equatable, Sendable {
  public var volume = 0.8
  public var gain = 0.5
  public var filter = 0.5
  public var eqLow = 0.5
  public var eqMid = 0.5
  public var eqHigh = 0.5
  public var pitch = 0.0
  public var quantize = "off"
  public var autoAdvance = false
  public var reverbWet = 0.0
  public var reverbSize = 0.5
  public var reverbTone = 0.5
  /// Sample loads auto-levelled (`Deck.autoGain`). Off by default, as `Deck`'s: a session from
  /// before level matching (no key) replays its samples at their own level, as it was played.
  public var autoGain = false
  /// Roles disabled on the deck (`Deck.disabledRoles`), sorted.
  public var disabledRoles: [String] = []
  /// The deck's walk as the session starts (`Deck.wander`: on, pace, step, locks and what they
  /// hold), so a replay draws the same moves; no log.
  public var wander = WanderState()
  /// The FX unit on the deck's chain (`Deck.fxUnit`); written only when it is not neutral.
  public var fxUnit = FxUnitSettings()
  public init() {}
}

/// Every input a performer (or a UI) can give a deck. Controller hardware arrives as MIDI
/// bytes; these are the other ways in.
public enum DeckAction: Equatable, Sendable {
  case play(deck: String, on: Bool)
  case cue(deck: String)
  case hotCue(deck: String, slot: Int)
  case clearCue(deck: String, slot: Int)
  case loop(deck: String, op: String)  // in | out | halve | double
  /// name: volume | filter | gain | eqLow | eqMid | eqHigh | pitch | mute | reverbWet |
  /// reverbSize | reverbTone | autoGain (0 / 1: sample loads auto-levelled, `Deck.autoGain`)
  case param(deck: String, name: String, value: Double)
  case crossfader(Double)
  case master(Double)
  case load(deck: String, source: DeckSourceDescriptor)
  case queueNext(deck: String, spec: TrackSpec)
  case nextTrack(deck: String)
  case autoAdvance(deck: String, on: Bool)
  case section(deck: String, index: Int)
  case role(deck: String, role: String, on: Bool)
  /// Disable a role on a deck — through new tracks too — or enable it (`Deck.setRoleDisabled`).
  case roleDisable(deck: String, role: String, on: Bool)
  case macro(deck: String, id: String)
  case panic(deck: String)
  case stinger(deck: String, n: Int)
  case sync(deck: String, align: String)  // beat | bar | tempo
  case quantize(deck: String, mode: String)  // off | beat | bar
  case follow(deck: String, leader: String?)
  /// The tempo analysis (or a tap) put a beat grid on a sample deck.
  case grid(deck: String, bpm: Double, offset: Double)
  /// LOOP record held (`on`) or let go on a deck (`DJEngine.loopRecord`). `bars` (on the
  /// press): a tap records exactly that many bars; nil, or a hold, records to the release.
  case loopRecord(deck: String, on: Bool, bars: Int? = nil)
  /// Take the last `bars` whole bars a deck has already played (`DJEngine.grabLastBars`).
  case grabBars(deck: String, bars: Int)
  /// Put a LOOP-record clip on a deck or the loop channel ("L") (`DJEngine.playClip`).
  case clip(deck: String, id: String)
  /// Start (`on`) or stop a clip looping under the mixer, at the next downbeat.
  case clipLoop(id: String, on: Bool)
  /// A clip's level under the mixer, 0…1.
  case clipGain(id: String, value: Double)
  /// Crop a clip to its beats `from..<to` (`DJEngine.cropClip`).
  case clipCrop(id: String, from: Int, to: Int)
  /// Render a net clip's bars again with `voices` (MIDI channel → beats instrument) over the
  /// instruments it was taken with; the result takes its place, as a crop does
  /// (`DJEngine.retuneClip`, `ClipRetune`).
  case clipRetune(id: String, voices: [Int: String])
  /// Join clips into a sequence (`DJEngine.makeSequence`), or rewrite the one `replacing` names.
  case clipSequence(steps: [SequenceStep], replacing: String?)
  /// Take a clip off the row; it can be put back (`DJEngine.removeClip`).
  case clipRemove(id: String)
  /// Put a removed clip back on the row, at `at` or where it was (`DJEngine.restoreClip`).
  case clipRestore(id: String, at: Int?)
  /// A removed clip deleted for good: it can no longer be restored (`forgetRemovedClip`).
  case clipForget(id: String)
  /// Rename a clip (`DJEngine.renameClip`).
  case clipRename(id: String, title: String)
  /// Give a clip a colour from `LoopClip.palette`, or none (`DJEngine.setClipColor`).
  case clipColor(id: String, color: String?)
  /// What loops start and stop on, in beats: 1 | 4 (a bar) | 8 | 16 | 32
  /// (`DJEngine.setLoopQuantum`).
  case loopQuantize(beats: Int)
  /// Whose tempo the loops follow: "louder" (the louder deck) or "source" (each loop's own).
  case loopFollow(mode: String)
  /// Save the loops playing now as scene `name` (overwriting one of that name).
  case sceneSave(name: String)
  /// Launch a scene: its clips in, every other loop out, on the next launch boundary. Recorded
  /// with the scene's `clips`, so a replay needs no saved scenes; nil launches the saved one.
  case sceneLaunch(name: String, clips: [SceneClip]?)
  case sceneRename(name: String, to: String)
  case sceneDelete(name: String)
  /// Mute a clip under the mixer: it plays on silent, in phase (`DJEngine.setClipMute`).
  case clipMute(id: String, on: Bool)
  /// Solo a clip: while any is soloed only soloed clips are heard (`DJEngine.setClipSolo`).
  case clipSolo(id: String, on: Bool)
  /// Key lock for one clip: at another tempo it keeps its pitch (`DJEngine.setClipKeyLock`).
  case clipKeyLock(id: String, on: Bool)
  /// The row's key lock, for clips without their own setting.
  case loopKeyLock(on: Bool)
  /// How loops come in and go out: off | 10ms | beat | bar (`LoopFade`).
  case loopFade(mode: String)
  /// One clip's own launch boundary in beats (`DJEngine.launchQuanta`); nil follows the row's
  /// (`DJEngine.setClipQuantum`).
  case clipQuantize(id: String, beats: Int?)
  /// One clip's own fade (a `LoopFade` raw value); nil follows the row's
  /// (`DJEngine.setClipFade`).
  case clipFade(id: String, mode: String?)
  /// Whose tempo one clip follows (a `LoopFollow` raw value: "louder" | "source"); nil follows
  /// the row's (`DJEngine.setClipFollow`).
  case clipFollow(id: String, mode: String?)
  /// How many bars a quick tap of a controller's LOOP button records (1…64), or nil for none
  /// (a tap records to the next downbeat) (`DJEngine.setTapTakeBars`).
  case tapBars(bars: Int?)
  /// Shape the voice of a net deck's channel (the sound panel): `params` on the instrument's own
  /// voice, live, no reload; empty = the instrument's own (`Deck.setVoiceTweak`). Session-only:
  /// it lasts for the song on the deck, never in a share or favorite.
  case voiceTweak(deck: String, channel: Int, params: VoiceTweak)
  /// A sampled channel plays its synth voice (`on`) or the sample again (`Deck.setSynthVoice`).
  case voiceSynth(deck: String, channel: Int, on: Bool)
  /// Move a clip on the row to just before `before` (to the end if nil) (`DJEngine.moveClip`).
  case clipMove(id: String, before: String?)
  /// Lock an action (right-click ▸ Disable) or unlock it: a controller binding with this key does
  /// nothing while locked (`DJEngine.lockedActions`, `SurfaceProfile.Binding.lockKey`). A poke,
  /// because it changes what recorded MIDI does on replay.
  case lock(key: String, on: Bool)
  /// Wander on or off on a net deck: one move per phrase, drawn from the deck's configuration
  /// (`Deck.setWander`). The moves are derived, so a replay walks the same path.
  case wander(deck: String, on: Bool)
  /// Bars per wander move: 4 | 8 | 16 | 32 (`Deck.setWanderPace`).
  case wanderPace(deck: String, bars: Int)
  /// Lock a dimension the walk must not change, or free it (`Deck.setWanderLock`): genre |
  /// tempo | key | structure | instruments | arrangement | fx | palette | keep:<role>.
  case wanderLock(deck: String, dimension: String, on: Bool)
  /// Play a net deck's drums on a sampled kit (`DrumKit.id`) or, nil, beats' synth kit
  /// (`Deck.setKit`): the same song, swapped at the next bar; a `tracks` override, so it stars
  /// and shares.
  case setKit(deck: String, kit: String?)
  /// Play a net deck's track from a sound palette (`SoundPalette`, recorded with its asset
  /// version: `minecraft@32`) or, nil, none (`Deck.setPalette`): every role's category from the
  /// palette, picked instruments and kits keeping theirs; the same song, at the next bar.
  case setPalette(deck: String, palette: String?)
  /// A clip's after effects under the mixer (drive, distortion, tone, mix, trim, auto-level),
  /// the whole value at once; `LoopFX()` is off (`DJEngine.setClipFx`). Non-destructive: the
  /// clip's audio stays dry.
  case clipFx(id: String, fx: LoopFX)
  /// Link the loops' master FX to the decks' (`DJEngine.setLoopFxLink`): a master macro fired
  /// on a net deck fires on the loop channel too, and a deck's panic releases it.
  case loopFxLink(on: Bool)
  /// Play one role of a net deck's track with a palette option (`SoundPalette` grammar:
  /// `gm:4`, `synth:pwm-lead`, `cat:keys.epiano`, `inst:piano`, a kit id for `kit`…) or, nil,
  /// the palette's own pick again — also dropping an instrument or kit picked for it
  /// (`Deck.setRoleVoice`): the same song at the next bar; carried into every new track.
  case setRoleVoice(deck: String, role: String, voice: String?)
  /// Outside audio (a stock loop) onto the row, looping from the next launch boundary
  /// (`DJEngine.importClip`): `beats` long at `bpm`, named by its content id like a sample load
  /// (performed with the buffer, replayed through the sample resolver). `provenance` is
  /// `LoopProvenance.stock` for a stock loop, which a publish refuses (`Session.importedClips`).
  case clipImport(id: String, title: String, bpm: Double, beats: Int, provenance: JSONValue?)
  /// Mix a net deck out (`Deck.mixOut`): at the next bar it jumps to the outro (or plays on
  /// where it is) and plays drums-forward for `bars` bars, then stops on a bar line. One
  /// action: the relocation it makes is not recorded apart.
  case mixOut(deck: String, bars: Int)
  /// Bring a net deck in drums-forward (`Deck.mixIn`): its melodic lanes rest from the next bar
  /// for `bars` bars, then come back on a bar line.
  case mixIn(deck: String, bars: Int)
  /// Back to the start: the sample's first frame, or tick 0 of the net (`Deck.rewind`).
  case rewind(deck: String)
  /// Aim the deck-less controls (keys, joystick, seed, wander) at A, B or the loop channel "L"
  /// (`DJEngine.focus`), as a controller's deck-select button does.
  case focus(deck: String)
  /// A net deck's STEMS group muted (`on`) or back (`Deck.toggleStem`, only when it changes):
  /// "music" (all but the drums) or "mic" (the lead).
  case stemMute(deck: String, stem: String, on: Bool)
  /// A master FX slider moved by hand, `value` 0…1 of its travel (`MasterFxKey.sliderValue`,
  /// what a controller's fader sends), on the deck's chain: a net's, a sample deck's bus or the
  /// loops' ("L").
  case masterFx(deck: String, key: String, value: Double)
  /// One control of the FX unit on the deck's chain ("A", "B" or the loops' "L"): `param` an
  /// `FxParam` id, `value` in its travel (`FxParam.range`). Live: smoothed over ~30 ms on the
  /// audio thread, not quantised (FxUnit.swift).
  case fx(deck: String, param: String, value: Double)
  /// Every FX unit control back to neutral and its kill off; `onBeat`: on the deck's next beat.
  case fxReset(deck: String, onBeat: Bool)
  /// The FX unit bypassed (`on`), its knobs kept, or back; `onBeat`: on the next beat.
  case fxKill(deck: String, on: Bool, onBeat: Bool)
  /// Auto-mix on or off with its settings, the whole value at once (`DJEngine.setAutoMix`):
  /// `bars` the hand-off length (4 | 8 | 16 | 32), `every` how many 8-bar phrases a track plays
  /// before the next hand-off (0 = a song to its outro, a loop 8; 4 | 8 | 16). Hand-offs are
  /// derived (AutoMix.swift).
  case autoMix(on: Bool, bars: Int, every: Int)
  /// Hand off at the next phrase boundary at least 4 bars away (`DJEngine.autoMixNow`).
  case autoMixNow
  /// Recorded by the engine, live only (as `.grid` is when an analysis lands): hand-off
  /// `handoff`'s incoming track was not composed by its mix-out point, so it moves a phrase
  /// later. A replay (inline composes) never defers by itself; it applies this.
  case autoMixDefer(handoff: Int)
  /// Tune to a channel, with the pool as it stands, or (nil) away (`DJEngine.tune`). The whole
  /// value, so a replay needs neither the channel's file nor its set. The first tune turns
  /// auto-mix on with the channel as its rule; a change of channel takes over at the next phrase
  /// boundary. Picks and hand-offs are derived (Channels.swift).
  case tune(channel: Channel?, pool: [ChannelPoolEntry])
  /// The dial: the next (`delta` > 0) or previous channel the app's store lists
  /// (`DJEngine.channelStep`), tuned as `tune` is.
  case channelStep(delta: Int)
  /// File a saved composition in the tuned channel's pool (`DJEngine.channelAdd`).
  case channelAdd(entry: ChannelPoolEntry)
}

public enum SessionEventKind: Equatable, Sendable {
  case midi(port: String, bytes: [UInt8])
  case action(DeckAction)
}

public struct SessionEvent: Equatable, Sendable {
  /// Engine frame (samples rendered since the session began) at which it was applied.
  public var frame: Int
  public var kind: SessionEventKind
  public init(frame: Int, kind: SessionEventKind) {
    self.frame = frame
    self.kind = kind
  }
}

public struct Session: Equatable, Sendable {
  public static let schema = "dj-vevr-se/session/v1"
  public var sampleRate: Double
  /// Length of the performance in frames.
  public var frames: Int
  public var decks: [String: DeckSourceDescriptor]
  public var params: [String: DeckParams]
  public var crossfader: Double
  public var master: Double
  /// The loop channel's trim knob at the start (`Deck.gain` of "L"). Sessions from before it
  /// was recorded played L at unity (`legacyLoopGain`), which is what they decode to; written
  /// only when it differs, so their canonical text and CID stay the same.
  public var loopGain: Double
  /// Auto-mix at the start (settings and hand-off counter; AutoMix.swift). Written only when
  /// not the default, so older sessions keep their text and CID. A session starts with its
  /// decks at rest, so no hand-off is ever in flight at its start.
  public var autoMix: AutoMixState
  public var events: [SessionEvent]

  /// L's trim before `DJEngine.loopChannelGain`: unity.
  public static let legacyLoopGain = 0.5

  public init(
    sampleRate: Double, frames: Int, decks: [String: DeckSourceDescriptor],
    params: [String: DeckParams], crossfader: Double, master: Double, events: [SessionEvent],
    loopGain: Double = Session.legacyLoopGain, autoMix: AutoMixState = AutoMixState()
  ) {
    self.autoMix = autoMix
    self.sampleRate = sampleRate
    self.frames = frames
    self.decks = decks
    self.params = params
    self.crossfader = crossfader
    self.master = master
    self.loopGain = loopGain
    self.events = events
  }

  public var duration: TimeInterval { Double(frames) / sampleRate }
}

// MARK: - JSON

extension TrackSpec {
  /// A beats share-envelope payload for this spec (so a deck's source is a normal share),
  /// written where `shareFromPayload` reads it: the compose overrides in `extra` under
  /// `traits` (an array `macroCurve` at the top level, as beats writes it), `layers` under
  /// their envelope names. Keys `overrides` sets itself (seed, cohesion, a set structure) are
  /// left out of `traits`, so beats composes with the same params the deck does. A spec
  /// without extras writes exactly what it always did.
  public var payload: JSONValue {
    var o = JSONObject()
    o["genre"] = .string(genre)
    o["seed"] = .number(seed)
    if let structure, !structure.isEmpty { o["structure"] = .string(structure) }
    o["cohesion"] = .string(cohesion)
    var traits = JSONObject()
    for (k, v) in extra.entries where k != "seed" && k != "cohesion" {
      if k == "structure", o[k] != nil { continue }
      if k == "macroCurve", v.array != nil { o[k] = v } else { traits[k] = v }
    }
    if !traits.entries.isEmpty { o["traits"] = .object(traits) }
    for (k, v) in layers.entries where o[k] == nil { o[k] = v }
    return .object(o)
  }

  /// Envelope fields named in `layerKeys` come back as `layers`; `traits` (an object) is
  /// spread into `extra`; every other non-core field is a compose override, as before (no
  /// compose param uses a layer name). Payloads written before traits moved under `traits`
  /// (sessions recorded with top-level traits) therefore read back unchanged.
  init?(payload p: JSONValue) {
    guard let genre = p["genre"]?.string, let seed = p["seed"]?.double else { return nil }
    var extra = JSONObject()
    var layers = JSONObject()
    for (k, v) in p.object?.entries ?? []
    where !["genre", "seed", "structure", "cohesion"].contains(k) {
      if k == "traits", case .object(let traits) = v {
        for (tk, tv) in traits.entries { extra[tk] = tv }
      } else if Self.layerKeys.contains(k) {
        layers[k] = v
      } else {
        extra[k] = v
      }
    }
    self.init(
      genre: genre, seed: seed, structure: p["structure"]?.string,
      cohesion: p["cohesion"]?.string ?? "v2", extra: extra, layers: layers)
  }

  /// `partSeeds` as the session writes it, beside the share (never inside it): nil when
  /// there are none, so a spec without them writes exactly what it always did.
  var partSeedsJSON: JSONValue? {
    guard !partSeeds.isEmpty else { return nil }
    return .object(JSONObject(partSeeds.keys.sorted().map { ($0, .number(partSeeds[$0]!)) }))
  }

  /// This spec with the part seeds `v` holds (a session's `partSeeds` object; nil adds none).
  func withPartSeeds(_ v: JSONValue?) -> TrackSpec {
    var s = self
    for (k, x) in v?.object?.entries ?? [] {
      if let seed = x.double { s.partSeeds[k] = seed }
    }
    return s
  }
}

extension DeckSourceDescriptor {
  var json: JSONValue {
    switch self {
    case .none: return .object(JSONObject([("kind", .string("none"))]))
    case .net(let spec):
      var o = JSONObject([
        ("kind", .string("net")), ("share", spec.payload),
        ("cid", .string(BeatsCID.shareCID(spec.payload))),
      ])
      if let seeds = spec.partSeedsJSON { o["partSeeds"] = seeds }
      return .object(o)
    case .rawNets(let payload):
      return .object(
        JSONObject([
          ("kind", .string("rawNets")), ("share", payload),
          ("cid", .string(BeatsCID.shareCID(payload))),
        ]))
    case .sample(let id, let title, let grid):
      var o = JSONObject([
        ("kind", .string("sample")), ("id", .string(id)), ("title", .string(title)),
      ])
      if let grid {
        o["grid"] = .object(
          JSONObject([("bpm", .number(grid.bpm)), ("offset", .number(grid.offset))]))
      }
      return .object(o)
    }
  }

  init?(json v: JSONValue) {
    switch v["kind"]?.string {
    case "none": self = .none
    case "net":
      guard let p = v["share"], let spec = TrackSpec(payload: p) else { return nil }
      self = .net(spec.withPartSeeds(v["partSeeds"]))
    case "rawNets":
      guard let p = v["share"], Share(payload: p).nets != nil else { return nil }
      self = .rawNets(payload: p)
    case "sample":
      guard let id = v["id"]?.string else { return nil }
      var grid: BeatGrid?
      if let g = v["grid"], let bpm = g["bpm"]?.double {
        grid = BeatGrid(bpm: bpm, offset: g["offset"]?.double ?? 0, confidence: 1)
      }
      self = .sample(id: id, title: v["title"]?.string ?? "", grid: grid)
    default: return nil
    }
  }
}

extension DeckParams {
  var json: JSONValue {
    var o = JSONObject([
      ("volume", .number(volume)), ("gain", .number(gain)), ("filter", .number(filter)),
      ("eqLow", .number(eqLow)), ("eqMid", .number(eqMid)), ("eqHigh", .number(eqHigh)),
      ("pitch", .number(pitch)), ("quantize", .string(quantize)),
      ("autoAdvance", .bool(autoAdvance)),
    ])
    // only when touched, so sets from before the reverb keep their canonical text and CID
    if !disabledRoles.isEmpty { o["disabledRoles"] = .array(disabledRoles.map { .string($0) }) }
    if wander != WanderState() { o["wander"] = wander.json }
    if autoGain { o["autoGain"] = .bool(true) }
    if fxUnit != FxUnitSettings() { o["fxUnit"] = fxUnit.json }
    if reverbWet != 0 || reverbSize != 0.5 || reverbTone != 0.5 {
      o["reverbWet"] = .number(reverbWet)
      o["reverbSize"] = .number(reverbSize)
      o["reverbTone"] = .number(reverbTone)
    }
    return .object(o)
  }

  init(json v: JSONValue) {
    self.init()
    volume = v["volume"]?.double ?? volume
    gain = v["gain"]?.double ?? gain
    filter = v["filter"]?.double ?? filter
    eqLow = v["eqLow"]?.double ?? eqLow
    eqMid = v["eqMid"]?.double ?? eqMid
    eqHigh = v["eqHigh"]?.double ?? eqHigh
    pitch = v["pitch"]?.double ?? pitch
    quantize = v["quantize"]?.string ?? quantize
    autoAdvance = v["autoAdvance"]?.bool ?? autoAdvance
    reverbWet = v["reverbWet"]?.double ?? reverbWet
    reverbSize = v["reverbSize"]?.double ?? reverbSize
    reverbTone = v["reverbTone"]?.double ?? reverbTone
    autoGain = v["autoGain"]?.bool ?? autoGain
    disabledRoles = v["disabledRoles"]?.array?.compactMap(\.string) ?? []
    if let w = v["wander"] { wander = WanderState(json: w) }
    if let f = v["fxUnit"] { fxUnit = FxUnitSettings(json: f) }
  }
}

extension DeckAction {
  public var json: JSONValue {
    func o(_ op: String, _ rest: [(String, JSONValue)]) -> JSONValue {
      .object(JSONObject([("op", .string(op))] + rest))
    }
    func d(_ s: String) -> (String, JSONValue) { ("deck", .string(s)) }
    switch self {
    case .play(let deck, let on): return o("play", [d(deck), ("on", .bool(on))])
    case .cue(let deck): return o("cue", [d(deck)])
    case .hotCue(let deck, let slot): return o("hotCue", [d(deck), ("slot", .int(slot))])
    case .clearCue(let deck, let slot): return o("clearCue", [d(deck), ("slot", .int(slot))])
    case .loop(let deck, let op): return o("loop", [d(deck), ("loop", .string(op))])
    case .param(let deck, let name, let value):
      return o("param", [d(deck), ("name", .string(name)), ("value", .number(value))])
    case .crossfader(let v): return o("crossfader", [("value", .number(v))])
    case .master(let v): return o("master", [("value", .number(v))])
    case .load(let deck, let source): return o("load", [d(deck), ("source", source.json)])
    case .queueNext(let deck, let spec):
      var fields: [(String, JSONValue)] = [d(deck), ("share", spec.payload)]
      if let seeds = spec.partSeedsJSON { fields.append(("partSeeds", seeds)) }
      return o("queueNext", fields)
    case .nextTrack(let deck): return o("nextTrack", [d(deck)])
    case .autoAdvance(let deck, let on): return o("autoAdvance", [d(deck), ("on", .bool(on))])
    case .section(let deck, let i): return o("section", [d(deck), ("index", .int(i))])
    case .role(let deck, let role, let on):
      return o("role", [d(deck), ("role", .string(role)), ("on", .bool(on))])
    case .roleDisable(let deck, let role, let on):
      return o("roleDisable", [d(deck), ("role", .string(role)), ("on", .bool(on))])
    case .macro(let deck, let id): return o("macro", [d(deck), ("macro", .string(id))])
    case .panic(let deck): return o("panic", [d(deck)])
    case .stinger(let deck, let n): return o("stinger", [d(deck), ("n", .int(n))])
    case .sync(let deck, let align): return o("sync", [d(deck), ("align", .string(align))])
    case .quantize(let deck, let mode): return o("quantize", [d(deck), ("mode", .string(mode))])
    case .follow(let deck, let leader):
      return o("follow", [d(deck), ("leader", leader.map { .string($0) } ?? .null)])
    case .grid(let deck, let bpm, let offset):
      return o("grid", [d(deck), ("bpm", .number(bpm)), ("offset", .number(offset))])
    case .loopRecord(let deck, let on, let bars):
      // `bars` only when set: a hold-only take encodes as it always has
      return o(
        "loopRecord", [d(deck), ("on", .bool(on))] + (bars.map { [("bars", .int($0))] } ?? []))
    case .grabBars(let deck, let bars): return o("grabBars", [d(deck), ("bars", .int(bars))])
    case .clip(let deck, let id): return o("clip", [d(deck), ("id", .string(id))])
    case .clipLoop(let id, let on): return o("clipLoop", [("id", .string(id)), ("on", .bool(on))])
    case .clipGain(let id, let v):
      return o("clipGain", [("id", .string(id)), ("value", .number(v))])
    case .clipCrop(let id, let from, let to):
      return o("clipCrop", [("id", .string(id)), ("from", .int(from)), ("to", .int(to))])
    case .clipRetune(let id, let voices):
      return o("clipRetune", [("id", .string(id)), ("voices", Self.voicesJSON(voices))])
    case .clipSequence(let steps, let replacing):
      return o(
        "clipSequence",
        [
          ("steps", steps.json),
          ("replacing", replacing.map { .string($0) } ?? .null),
        ])
    case .clipRemove(let id): return o("clipRemove", [("id", .string(id))])
    case .clipRestore(let id, let at):
      return o("clipRestore", [("id", .string(id)), ("at", at.map { .int($0) } ?? .null)])
    case .clipForget(let id): return o("clipForget", [("id", .string(id))])
    case .clipRename(let id, let title):
      return o("clipRename", [("id", .string(id)), ("title", .string(title))])
    case .clipColor(let id, let color):
      return o("clipColor", [("id", .string(id)), ("color", color.map { .string($0) } ?? .null)])
    case .loopQuantize(let beats): return o("loopQuantize", [("beats", .int(beats))])
    case .loopFollow(let mode): return o("loopFollow", [("mode", .string(mode))])
    case .sceneSave(let name): return o("sceneSave", [("name", .string(name))])
    case .sceneLaunch(let name, let clips):
      return o("sceneLaunch", [("name", .string(name)), ("clips", clips?.json ?? .null)])
    case .sceneRename(let name, let to):
      return o("sceneRename", [("name", .string(name)), ("to", .string(to))])
    case .sceneDelete(let name): return o("sceneDelete", [("name", .string(name))])
    case .clipMute(let id, let on): return o("clipMute", [("id", .string(id)), ("on", .bool(on))])
    case .clipSolo(let id, let on): return o("clipSolo", [("id", .string(id)), ("on", .bool(on))])
    case .clipKeyLock(let id, let on):
      return o("clipKeyLock", [("id", .string(id)), ("on", .bool(on))])
    case .loopKeyLock(let on): return o("loopKeyLock", [("on", .bool(on))])
    case .loopFade(let mode): return o("loopFade", [("fade", .string(mode))])
    case .clipQuantize(let id, let beats):
      return o("clipQuantize", [("id", .string(id)), ("beats", beats.map { .int($0) } ?? .null)])
    case .clipFade(let id, let mode):
      return o("clipFade", [("id", .string(id)), ("fade", mode.map { .string($0) } ?? .null)])
    case .clipFollow(let id, let mode):
      return o("clipFollow", [("id", .string(id)), ("mode", mode.map { .string($0) } ?? .null)])
    case .tapBars(let bars): return o("tapBars", [("bars", bars.map { .int($0) } ?? .null)])
    case .voiceTweak(let deck, let channel, let params):
      return o("voiceTweak", [d(deck), ("channel", .int(channel)), ("params", params.json)])
    case .voiceSynth(let deck, let channel, let on):
      return o("voiceSynth", [d(deck), ("channel", .int(channel)), ("on", .bool(on))])
    case .clipMove(let id, let before):
      return o("clipMove", [("id", .string(id)), ("before", before.map { .string($0) } ?? .null)])
    case .lock(let key, let on): return o("lock", [("key", .string(key)), ("on", .bool(on))])
    case .wander(let deck, let on): return o("wander", [d(deck), ("on", .bool(on))])
    case .wanderPace(let deck, let bars): return o("wanderPace", [d(deck), ("bars", .int(bars))])
    case .wanderLock(let deck, let dimension, let on):
      return o("wanderLock", [d(deck), ("dimension", .string(dimension)), ("on", .bool(on))])
    case .setKit(let deck, let kit):
      return o("setKit", [d(deck), ("kit", kit.map { .string($0) } ?? .null)])
    case .setPalette(let deck, let palette):
      return o("setPalette", [d(deck), ("palette", palette.map { .string($0) } ?? .null)])
    case .clipFx(let id, let fx): return o("clipFx", [("id", .string(id)), ("fx", fx.json)])
    case .loopFxLink(let on): return o("loopFxLink", [("on", .bool(on))])
    case .setRoleVoice(let deck, let role, let voice):
      return o(
        "setRoleVoice",
        [d(deck), ("role", .string(role)), ("voice", voice.map { .string($0) } ?? .null)])
    case .clipImport(let id, let title, let bpm, let beats, let provenance):
      return o(
        "clipImport",
        [
          ("id", .string(id)), ("title", .string(title)), ("bpm", .number(bpm)),
          ("beats", .int(beats)), ("provenance", provenance ?? .null),
        ])
    case .mixOut(let deck, let bars): return o("mixOut", [d(deck), ("bars", .int(bars))])
    case .mixIn(let deck, let bars): return o("mixIn", [d(deck), ("bars", .int(bars))])
    case .rewind(let deck): return o("rewind", [d(deck)])
    case .focus(let deck): return o("focus", [d(deck)])
    case .stemMute(let deck, let stem, let on):
      return o("stemMute", [d(deck), ("stem", .string(stem)), ("on", .bool(on))])
    case .masterFx(let deck, let key, let value):
      return o("masterFx", [d(deck), ("key", .string(key)), ("value", .number(value))])
    case .fx(let deck, let param, let value):
      return o("fx", [d(deck), ("param", .string(param)), ("value", .number(value))])
    case .fxReset(let deck, let onBeat):
      return o("fxReset", [d(deck)] + (onBeat ? [("onBeat", .bool(true))] : []))
    case .fxKill(let deck, let on, let onBeat):
      return o("fxKill", [d(deck), ("on", .bool(on))] + (onBeat ? [("onBeat", .bool(true))] : []))
    case .autoMix(let on, let bars, let every):
      return o("autoMix", [("on", .bool(on)), ("bars", .int(bars)), ("every", .int(every))])
    case .autoMixNow: return o("autoMixNow", [])
    case .autoMixDefer(let n): return o("autoMixDefer", [("handoff", .int(n))])
    case .tune(let channel, let pool):
      return o(
        "tune",
        [("channel", channel?.json ?? .null)]
          + (pool.isEmpty ? [] : [("pool", .array(pool.map(\.json)))]))
    case .channelStep(let delta): return o("channelStep", [("delta", .int(delta))])
    case .channelAdd(let entry): return o("channelAdd", [("entry", entry.json)])
    }
  }

  /// How many bars a mix-in rests when nobody says: 4.
  public static let defaultMixInBars = 4

  /// Every `op` `init(json:)` decodes, in its order. dj_perform documents each one
  /// (`ControlTests.everyPerformOpIsDocumented`): a new case goes here and in its description.
  public static let jsonOps: [String] = [
    "play", "cue", "hotCue", "clearCue", "loop", "param", "crossfader", "master", "load",
    "queueNext", "nextTrack", "autoAdvance", "section", "role", "roleDisable", "macro", "panic",
    "stinger", "sync", "quantize", "follow", "grid", "loopRecord", "grabBars", "clip", "clipLoop",
    "clipGain", "clipSequence", "clipCrop", "clipRemove", "clipRestore", "clipForget",
    "clipRename", "clipColor", "loopQuantize", "loopFollow", "sceneSave", "sceneLaunch",
    "sceneRename", "sceneDelete", "clipMute", "clipSolo", "clipKeyLock", "loopKeyLock",
    "loopFade", "clipQuantize", "clipFade", "clipFollow", "tapBars", "voiceTweak", "voiceSynth",
    "clipMove",
    "lock", "wander", "wanderPace", "wanderLock", "setKit", "setPalette", "clipFx", "loopFxLink",
    "setRoleVoice", "clipImport", "mixOut", "mixIn", "rewind", "focus", "stemMute", "masterFx",
    "clipRetune", "fx", "fxReset", "fxKill", "autoMix", "autoMixNow", "autoMixDefer",
    "tune", "channelStep", "channelAdd",
  ]

  /// Instruments by MIDI channel as JSON: `{"3": "saw"}`, channels in order.
  public static func voicesJSON(_ voices: [Int: String]) -> JSONValue {
    .object(
      JSONObject(voices.sorted { $0.key < $1.key }.map { ("\($0.key)", .string($0.value)) }))
  }

  /// `voicesJSON` read back; entries that aren't a channel and an instrument are left out.
  public static func voices(json v: JSONValue?) -> [Int: String] {
    var out: [Int: String] = [:]
    for (k, i) in v?.object?.entries ?? [] {
      if let ch = Int(k), let name = i.string, !name.isEmpty { out[ch] = name }
    }
    return out
  }

  public init?(json v: JSONValue) {
    guard let op = v["op"]?.string else { return nil }
    let deck = v["deck"]?.string ?? ""
    switch op {
    case "play": self = .play(deck: deck, on: v["on"]?.bool ?? false)
    case "cue": self = .cue(deck: deck)
    case "hotCue": self = .hotCue(deck: deck, slot: v["slot"]?.int ?? 0)
    case "clearCue": self = .clearCue(deck: deck, slot: v["slot"]?.int ?? 0)
    case "loop": self = .loop(deck: deck, op: v["loop"]?.string ?? "")
    case "param":
      self = .param(deck: deck, name: v["name"]?.string ?? "", value: v["value"]?.double ?? 0)
    case "crossfader": self = .crossfader(v["value"]?.double ?? 0.5)
    case "master": self = .master(v["value"]?.double ?? 0.8)
    case "load":
      guard let s = v["source"].flatMap(DeckSourceDescriptor.init(json:)) else { return nil }
      self = .load(deck: deck, source: s)
    case "queueNext":
      guard let s = v["share"].flatMap(TrackSpec.init(payload:)) else { return nil }
      self = .queueNext(deck: deck, spec: s.withPartSeeds(v["partSeeds"]))
    case "nextTrack": self = .nextTrack(deck: deck)
    case "autoAdvance": self = .autoAdvance(deck: deck, on: v["on"]?.bool ?? false)
    case "section": self = .section(deck: deck, index: v["index"]?.int ?? 0)
    case "role": self = .role(deck: deck, role: v["role"]?.string ?? "", on: v["on"]?.bool ?? true)
    case "roleDisable":
      self = .roleDisable(deck: deck, role: v["role"]?.string ?? "", on: v["on"]?.bool ?? true)
    case "macro": self = .macro(deck: deck, id: v["macro"]?.string ?? "")
    case "panic": self = .panic(deck: deck)
    case "stinger": self = .stinger(deck: deck, n: v["n"]?.int ?? 0)
    case "sync": self = .sync(deck: deck, align: v["align"]?.string ?? "beat")
    case "quantize": self = .quantize(deck: deck, mode: v["mode"]?.string ?? "off")
    case "follow": self = .follow(deck: deck, leader: v["leader"]?.string)
    case "grid":
      self = .grid(deck: deck, bpm: v["bpm"]?.double ?? 120, offset: v["offset"]?.double ?? 0)
    case "loopRecord":
      self = .loopRecord(deck: deck, on: v["on"]?.bool ?? false, bars: v["bars"]?.int)
    case "grabBars": self = .grabBars(deck: deck, bars: v["bars"]?.int ?? 1)
    case "clip": self = .clip(deck: deck, id: v["id"]?.string ?? "")
    case "clipLoop": self = .clipLoop(id: v["id"]?.string ?? "", on: v["on"]?.bool ?? false)
    case "clipGain": self = .clipGain(id: v["id"]?.string ?? "", value: v["value"]?.double ?? 1)
    case "clipSequence":
      self = .clipSequence(
        steps: [SequenceStep](json: v["steps"]), replacing: v["replacing"]?.string)
    case "clipCrop":
      self = .clipCrop(id: v["id"]?.string ?? "", from: v["from"]?.int ?? 0, to: v["to"]?.int ?? 0)
    case "clipRetune":
      self = .clipRetune(id: v["id"]?.string ?? "", voices: Self.voices(json: v["voices"]))
    case "clipRemove": self = .clipRemove(id: v["id"]?.string ?? "")
    case "clipRestore": self = .clipRestore(id: v["id"]?.string ?? "", at: v["at"]?.int)
    case "clipForget": self = .clipForget(id: v["id"]?.string ?? "")
    case "clipRename":
      self = .clipRename(id: v["id"]?.string ?? "", title: v["title"]?.string ?? "")
    case "clipColor": self = .clipColor(id: v["id"]?.string ?? "", color: v["color"]?.string)
    case "loopQuantize": self = .loopQuantize(beats: v["beats"]?.int ?? DJEngine.defaultLoopQuantum)
    case "loopFollow": self = .loopFollow(mode: v["mode"]?.string ?? LoopFollow.louder.rawValue)
    case "sceneSave": self = .sceneSave(name: v["name"]?.string ?? "")
    case "sceneLaunch":
      self = .sceneLaunch(
        name: v["name"]?.string ?? "",
        clips: v["clips"]?.array.map { [SceneClip](json: .array($0)) })
    case "sceneRename":
      self = .sceneRename(name: v["name"]?.string ?? "", to: v["to"]?.string ?? "")
    case "sceneDelete": self = .sceneDelete(name: v["name"]?.string ?? "")
    case "clipMute": self = .clipMute(id: v["id"]?.string ?? "", on: v["on"]?.bool ?? false)
    case "clipSolo": self = .clipSolo(id: v["id"]?.string ?? "", on: v["on"]?.bool ?? false)
    case "clipKeyLock": self = .clipKeyLock(id: v["id"]?.string ?? "", on: v["on"]?.bool ?? false)
    case "loopKeyLock": self = .loopKeyLock(on: v["on"]?.bool ?? false)
    case "loopFade": self = .loopFade(mode: v["fade"]?.string ?? LoopFade.declick.rawValue)
    case "clipQuantize": self = .clipQuantize(id: v["id"]?.string ?? "", beats: v["beats"]?.int)
    case "clipFade": self = .clipFade(id: v["id"]?.string ?? "", mode: v["fade"]?.string)
    case "clipFollow": self = .clipFollow(id: v["id"]?.string ?? "", mode: v["mode"]?.string)
    case "tapBars": self = .tapBars(bars: v["bars"]?.int)
    case "voiceTweak":
      guard let ch = v["channel"]?.int else { return nil }
      self = .voiceTweak(deck: deck, channel: ch, params: VoiceTweak(json: v["params"]))
    case "voiceSynth":
      guard let ch = v["channel"]?.int else { return nil }
      self = .voiceSynth(deck: deck, channel: ch, on: v["on"]?.bool ?? false)
    case "clipMove":
      guard let id = v["id"]?.string else { return nil }
      self = .clipMove(id: id, before: v["before"]?.string)
    case "lock":
      guard let key = v["key"]?.string else { return nil }
      self = .lock(key: key, on: v["on"]?.bool ?? true)
    case "wander": self = .wander(deck: deck, on: v["on"]?.bool ?? false)
    case "wanderPace":
      guard let bars = v["bars"]?.int else { return nil }
      self = .wanderPace(deck: deck, bars: bars)
    case "wanderLock":
      guard let dim = v["dimension"]?.string else { return nil }
      self = .wanderLock(deck: deck, dimension: dim, on: v["on"]?.bool ?? true)
    case "setKit": self = .setKit(deck: deck, kit: v["kit"]?.string)
    case "setPalette": self = .setPalette(deck: deck, palette: v["palette"]?.string)
    case "clipFx":
      guard let id = v["id"]?.string else { return nil }
      self = .clipFx(id: id, fx: LoopFX(json: v["fx"]))
    case "loopFxLink": self = .loopFxLink(on: v["on"]?.bool ?? false)
    case "setRoleVoice":
      guard let role = v["role"]?.string, !role.isEmpty else { return nil }
      self = .setRoleVoice(deck: deck, role: role, voice: v["voice"]?.string)
    case "clipImport":
      guard let id = v["id"]?.string else { return nil }
      let provenance = v["provenance"].flatMap { $0 == .null ? nil : $0 }
      self = .clipImport(
        id: id, title: v["title"]?.string ?? "", bpm: v["bpm"]?.double ?? 0,
        beats: v["beats"]?.int ?? 0, provenance: provenance)
    case "mixOut": self = .mixOut(deck: deck, bars: v["bars"]?.int ?? MixOutTail.defaultBars)
    case "mixIn": self = .mixIn(deck: deck, bars: v["bars"]?.int ?? Self.defaultMixInBars)
    case "rewind": self = .rewind(deck: deck)
    case "focus": self = .focus(deck: deck)
    case "stemMute":
      self = .stemMute(deck: deck, stem: v["stem"]?.string ?? "music", on: v["on"]?.bool ?? true)
    case "masterFx":
      guard let key = v["key"]?.string else { return nil }
      self = .masterFx(deck: deck, key: key, value: v["value"]?.double ?? 0)
    case "fx":
      guard let param = v["param"]?.string, let value = v["value"]?.double else { return nil }
      self = .fx(deck: deck, param: param, value: value)
    case "fxReset": self = .fxReset(deck: deck, onBeat: v["onBeat"]?.bool ?? false)
    case "fxKill":
      self = .fxKill(deck: deck, on: v["on"]?.bool ?? true, onBeat: v["onBeat"]?.bool ?? false)
    case "autoMix":
      // clamped to what the engine offers (`AutoMixSettings`)
      let s = AutoMixSettings(
        on: v["on"]?.bool ?? false, bars: v["bars"]?.int ?? AutoMixSettings.defaultBars,
        every: v["every"]?.int ?? 0)
      self = .autoMix(on: s.on, bars: s.bars, every: s.every)
    case "autoMixNow": self = .autoMixNow
    case "autoMixDefer":
      guard let n = v["handoff"]?.int else { return nil }
      self = .autoMixDefer(handoff: n)
    case "tune":
      // an object is the whole channel; anything else (nil, a name the app has not resolved) tunes away
      let channel = v["channel"].flatMap { $0.object != nil ? Channel(json: $0) : nil }
      self = .tune(
        channel: channel, pool: v["pool"]?.array?.compactMap { ChannelPoolEntry(json: $0) } ?? [])
    case "channelStep":
      let d = v["delta"]?.int ?? 1
      self = .channelStep(delta: d == 0 ? 1 : d)
    case "channelAdd":
      guard let e = ChannelPoolEntry(json: v["entry"]) else { return nil }
      self = .channelAdd(entry: e)
    default: return nil
    }
  }
}

extension SessionEvent {
  var json: JSONValue {
    switch kind {
    case .midi(let port, let bytes):
      return .object(
        JSONObject([
          ("f", .int(frame)), ("k", .string("midi")), ("p", .string(port)),
          ("b", .array(bytes.map { .int(Int($0)) })),
        ]))
    case .action(let a):
      return .object(JSONObject([("f", .int(frame)), ("k", .string("act")), ("a", a.json)]))
    }
  }

  init?(json v: JSONValue) {
    guard let f = v["f"]?.int else { return nil }
    switch v["k"]?.string {
    case "midi":
      guard let p = v["p"]?.string, let b = v["b"]?.ints else { return nil }
      self.init(frame: f, kind: .midi(port: p, bytes: b.map { UInt8(clamping: $0) }))
    case "act":
      guard let a = v["a"].flatMap(DeckAction.init(json:)) else { return nil }
      self.init(frame: f, kind: .action(a))
    default: return nil
    }
  }
}

extension Session {
  /// The envelope as JSON. Key order is irrelevant: the canonical form sorts keys.
  public var json: JSONValue {
    var decksObj = JSONObject()
    for name in decks.keys.sorted() {
      decksObj[name] = .object(
        JSONObject([
          ("source", decks[name]!.json), ("params", (params[name] ?? DeckParams()).json),
        ]))
    }
    var mixer = JSONObject([("crossfader", .number(crossfader)), ("master", .number(master))])
    if loopGain != Self.legacyLoopGain { mixer["loopGain"] = .number(loopGain) }
    if !autoMix.isSessionDefault { mixer["autoMix"] = autoMix.sessionJSON }
    return .object(
      JSONObject([
        ("schema", .string(Self.schema)), ("sampleRate", .number(sampleRate)),
        ("frames", .int(frames)), ("decks", .object(decksObj)), ("mixer", .object(mixer)),
        ("events", .array(events.map(\.json))),
      ]))
  }

  /// `canonicalizeJSON` of the envelope — the bytes the CID hashes.
  public var canonical: String { json.canonicalJS }

  /// CIDv1 (dag-json, sha2-256, base58btc), the same function beats names a share with.
  public var cid: String { BeatsCID.shareCID(canonical: canonical) }

  public init(json v: JSONValue) throws {
    guard v["schema"]?.string == Self.schema, let sr = v["sampleRate"]?.double,
      let frames = v["frames"]?.int, let decksObj = v["decks"]?.object
    else { throw SessionError.badSchema }
    var decks: [String: DeckSourceDescriptor] = [:]
    var params: [String: DeckParams] = [:]
    for (name, d) in decksObj.entries {
      guard let s = d["source"].flatMap(DeckSourceDescriptor.init(json:)) else {
        throw SessionError.badSchema
      }
      decks[name] = s
      params[name] = d["params"].map(DeckParams.init(json:)) ?? DeckParams()
    }
    var events: [SessionEvent] = []
    for e in v["events"]?.array ?? [] {
      guard let ev = SessionEvent(json: e) else { throw SessionError.badSchema }
      events.append(ev)
    }
    self.init(
      sampleRate: sr, frames: frames, decks: decks, params: params,
      crossfader: v["mixer"]?["crossfader"]?.double ?? 0.5,
      master: v["mixer"]?["master"]?.double ?? 0.8, events: events,
      loopGain: v["mixer"]?["loopGain"]?.double ?? Self.legacyLoopGain,
      autoMix: AutoMixState(start: v["mixer"]?["autoMix"]))
  }

  /// Parse envelope text; with `cid`, the content must hash to it.
  public static func decode(_ text: String, cid: String? = nil) throws -> Session {
    let v = try JSONValue.parse(text)
    if let cid, BeatsCID.shareCID(v) != cid { throw SessionError.cidMismatch }
    return try Session(json: v)
  }
}

extension [SequenceStep] {
  var json: JSONValue {
    .array(
      map {
        .object(JSONObject([("clip", .string($0.clipID)), ("repeats", .int($0.repeats))]))
      })
  }

  init(json v: JSONValue?) {
    self = (v?.array ?? []).compactMap { e in
      e["clip"]?.string.map { SequenceStep(clipID: $0, repeats: e["repeats"]?.int ?? 1) }
    }
  }
}
