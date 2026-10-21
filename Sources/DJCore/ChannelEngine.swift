import Foundation

// Channels on the engine (Channels.swift has the definition and the rule; docs/CHANNELS.md the
// design). A tuned channel is auto-mix's rule: `beginRun` asks `ChannelPlan` instead of
// `AutoMix.plan`, `loadIncoming` plays a pool pick's saved composition, and a pick that is a cut
// skips the mix-in, the mix-out and the crossfade (`AutoMixPlan.cut`).
//
// Only the pokes are recorded: `.tune`, `.channelStep`, `.channelAdd`. Every pick, load, cut and
// tidy-up below is derived from the engine's state at a service tick, as auto-mix's are.
//
// State hygiene (docs/CHANNELS.md §2, "Lessons from live use"): a hand-off leaves both decks in a
// known state. When a hand-off ends the outgoing deck is tidied (`tidyOutgoing`), and before a
// track loads on the idle deck it is too (`tidyBeforeLoad`): the mix flags, role mutes, STEMS,
// macros, pitch, EQ, filter and the FX unit are back to rest, except any control the performer
// moved since that deck's last hand-off (`handsOn`), which the channel never writes.

extension DJEngine {
  // MARK: the pokes

  /// Tune to a channel, or (nil) away from it (`DeckAction.tune`). The first tune takes effect
  /// at once and turns auto-mix on with the channel as its rule; turning the dial from one
  /// channel to another waits for the next phrase boundary and pauses the channel's own moves
  /// for a phrase. Tuning away leaves auto-mix as it was before the tune.
  public func tune(_ channel: Channel?, pool: [ChannelPoolEntry] = []) {
    guard let channel else { return tuneAway() }
    let s = autoMix.settings
    if autoMix.channel.tuned == nil {
      autoMix.channel.autoMixWasOn = s.on
      takeChannel(ChannelTuning(channel, pool: pool), keepPlayed: false)
      if !s.on { setAutoMix(on: true, bars: s.bars, every: s.every) }
    } else if autoMix.channel.tuned?.id == channel.id {
      // the same station re-read (its definition or pool changed): at once, what played stays
      autoMix.channel.pending = nil
      takeChannel(ChannelTuning(channel, pool: pool), keepPlayed: true)
    } else {
      autoMix.channel.pending = ChannelTuning(channel, pool: pool)
      if s.on { pauseForDial() }
    }
  }

  private func tuneAway() {
    guard autoMix.channel.tuned != nil || autoMix.channel.pending != nil else { return }
    let was = autoMix.channel.autoMixWasOn
    autoMix.channel = ChannelState()
    autoMix.kept = nil
    autoMix.handoffBar = nil
    let s = autoMix.settings
    if !was && s.on { setAutoMix(on: false, bars: s.bars, every: s.every) }
  }

  private func takeChannel(_ t: ChannelTuning, keepPlayed: Bool) {
    autoMix.channel.tuned = t.channel
    autoMix.channel.pool = t.pool
    if !keepPlayed { autoMix.channel.played = [] }
    autoMix.kept = nil
    autoMix.handoffBar = nil  // worked out again with the new rule
  }

  /// The dial: the next (`delta` > 0) or previous channel the store lists, like a radio's
  /// (`DeckAction.channelStep`). With none tuned, forward starts at the first and back at the last.
  public func channelStep(_ delta: Int) {
    guard delta != 0, let all = channelCatalog?(), !all.isEmpty else { return }
    let current = autoMix.channel.pending?.channel.id ?? autoMix.channel.tuned?.id
    let ids = all.map(\.channel.id)
    let next: Int
    if let current, let i = ids.firstIndex(of: current) {
      next = ((i + delta.signum()) % ids.count + ids.count) % ids.count
    } else {
      next = delta > 0 ? 0 : ids.count - 1
    }
    let t = all[next]
    tune(t.channel, pool: t.pool)
  }

  /// File a saved composition in the tuned channel's pool (`DeckAction.channelAdd`).
  public func channelAdd(_ entry: ChannelPoolEntry) {
    guard autoMix.channel.tuned != nil,
      !autoMix.channel.pool.contains(where: { $0.id == entry.id })
    else { return }
    autoMix.channel.pool.append(entry)
  }

  /// The dial turned: the channel's own moves wait a phrase (like a wheel turn on a wandering deck).
  private func pauseForDial() {
    if autoMix.run != nil { noteAutoMixTouch(autoMix.playing, .steer) } else {
      autoMix.paused = true
      autoMix.quietBars = 0
      autoMix.handoffBar = nil
      autoMix.nowRequested = false
    }
  }

  /// A tune waiting for a phrase boundary takes over as the playing deck enters one (`bar` on its
  /// clock, `entering`: its first service tick); with nothing playing there is no boundary to
  /// wait for.
  func applyPendingTune(deck: Deck?, bar: Int?, entering: Bool) {
    guard let p = autoMix.channel.pending, autoMix.run == nil else { return }
    if let deck, let bar { guard entering, isAutoMixPhrase(deck, bar) else { return } }
    autoMix.channel.pending = nil
    takeChannel(p, keepPlayed: false)
  }

  // MARK: the draw

  /// Hand-off `n`'s pick under the tuned channel; nil when there is no channel or nothing can be
  /// drawn. A pool pick whose composition cannot be read is struck and the draw goes on (the
  /// generated fallback in the end).
  func channelPlan(out: Deck, inc: Deck) -> AutoMixPlan? {
    guard let ch = autoMix.channel.tuned else { return nil }
    // nil for a hand-built net: the walk has nothing to move from, the pick starts fresh
    let c = autoMixContext(out: out, inc: inc)
    let playingCID: String
    if let spec = out.seedTarget ?? out.currentSpec {
      playingCID = BeatsCID.shareCID(spec.payload)
    } else if let raw = out.currentRawNets {
      playingCID = BeatsCID.shareCID(raw)
    } else {
      playingCID = "none"
    }
    var played = Set(autoMix.channel.played)
    for _ in 0..<(autoMix.channel.pool.count + 1) {
      let input = ChannelPlan.Input(
        channel: ch, pool: autoMix.channel.pool, played: played, playingCID: playingCID,
        n: autoMix.handoffs, mixBPM: out.effectiveBPM, key: out.wanderKey, context: c)
      guard let plan = ChannelPlan.plan(input) else { return nil }
      guard let id = plan.composition else { return plan }
      if compositionPayload?(id) != nil { return plan }
      played.insert(id)  // unreadable: struck for this draw
    }
    return nil
  }

  /// `dj_state.channel`.
  public var channelJSON: JSONValue {
    let s = autoMix.channel
    guard let ch = s.tuned else {
      var o = JSONObject([("tuned", .null)])
      o["stations"] = .int(channelCatalog?().count ?? 0)
      return .object(o)
    }
    var o = JSONObject([
      ("tuned", .string(ch.id)), ("name", .string(ch.name)), ("summary", .string(ch.summary)),
      ("mixing", .bool(autoMix.settings.on)), ("bars", .int(autoMix.settings.bars)),
      ("phase", .string(autoMix.phase.rawValue)),
      (
        "pool",
        .object(
          JSONObject([
            ("set", .string(ch.poolSet)), ("depth", .int(s.pool.count)),
            ("unplayed", .int(s.unplayed.count)), ("played", .int(s.played.count)),
          ]))
      ),
    ])
    o["sources"] = ch.sources.json
    if let p = s.pending { o["pending"] = .string(p.channel.id) }
    if let next = autoMix.next {
      o["next"] = next.json
      o["ready"] = .bool(autoMix.run?.incomingReady ?? false)
    }
    if let last = autoMix.log.last { o["last"] = last.json }
    o["line"] = .string(channelStatus)
    return .object(o)
  }

  /// The strip's line: "B: trance · seed 512 · ready".
  public var channelStatus: String {
    guard let ch = autoMix.channel.tuned else { return "no channel tuned" }
    var line = ch.name
    if let p = autoMix.channel.pending { line += " → \(p.channel.name) at the next phrase" }
    if !autoMix.settings.on { return line + " · mixing off" }
    if let run = autoMix.run {
      let what =
        run.plan.spec.map { "\($0.genre) · seed \(Wander.seedText($0.seed))" } ?? run.plan.detail
      let ready = run.incomingReady ? "ready" : "composing"
      return line + " · \(run.inc): \(what)\(run.plan.cut ? " · cut" : "") · \(ready)"
    }
    return line + " · " + autoMixStatus
  }

  /// How a pool track meets the playing one under `ch`: "blend", "cut", "no" (tempo outside the
  /// window or out of reach) or "key". For `dj_channel queue`.
  public func channelFit(_ e: ChannelPoolEntry, under ch: Channel) -> String {
    let playing = autoMix.playing.flatMap { self[$0] }
    let mix = playing?.effectiveBPM
    guard ChannelPlan.keyFits(e.key, playing: ChannelPlan.keyLabel(playing?.wanderKey), ch) else {
      return "key"
    }
    switch ChannelPlan.tempoFit(e.tempo, mix: mix, ch) {
    case .blend: return "blend"
    case .cut: return "cut"
    case .no: return "no"
    }
  }

  // MARK: hygiene

  /// The performer moved `control` ("A.pitch"): the channel leaves it alone until the deck's next
  /// tidy-up.
  func noteHandsOn(_ control: String) { handsOn.insert(control) }

  /// A hand-off ended: the outgoing deck (stopped) back to rest.
  func tidyOutgoing(_ d: Deck) {
    guard autoMix.channel.tuned != nil else { return }
    resetForHandoff(d)
    handsOn = handsOn.filter { !$0.hasPrefix("\(d.name).") }
  }

  /// Before a track loads on the idle deck: nothing the last track left is carried in.
  func tidyBeforeLoad(_ d: Deck) {
    guard autoMix.channel.tuned != nil else { return }
    resetForHandoff(d)
  }

  /// Rest: the mix flags and the tail's bookkeeping off, role mutes and STEMS undone (a role the
  /// performer disabled stays disabled), macros released, pitch 0, EQ and filter flat, the FX
  /// unit neutral. A control in `handsOn` is the performer's and is left as it is.
  private func resetForHandoff(_ d: Deck) {
    d.autoMixingOut = false
    d.mixInEndTick = nil
    d.stemsMuted = [:]
    if d.mode == .net {
      for r in d.roles where !d.disabledRoles.contains(r) && !d.isRoleOn(r) { d.setRole(r, on: true) }
      if d.wave.isMacroActive { d.panic() }
    }
    func mine(_ p: String) -> Bool { !handsOn.contains("\(d.name).\(p)") }
    if mine("pitch") {
      if d.pitch != 0 { d.pitch = 0 }
      if d.netNudge != 0 {
        d.netNudge = 0
        d.applyNetTempo()
      }
    }
    if mine("eqLow") && d.eqLow != 0.5 { d.eqLow = 0.5 }
    if mine("eqMid") && d.eqMid != 0.5 { d.eqMid = 0.5 }
    if mine("eqHigh") && d.eqHigh != 0.5 { d.eqHigh = 0.5 }
    if mine("filter") && d.filter != 0.5 { d.filter = 0.5 }
    if mine("fx") && !d.fxUnit.isNeutral { d.resetFx() }
  }
}
