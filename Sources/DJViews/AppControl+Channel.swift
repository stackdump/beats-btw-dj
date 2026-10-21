import DJCore
import Foundation

/// `dj_channel`, and the app's side of a tuned channel (Channels.swift): the store the dial walks,
/// the pools (a channel's composed and library tracks are a `DJSet` of saved compositions), and
/// the poke `dj_perform tune {channel: id}` resolves to. Nothing here picks a track: that is the
/// engine's rule, derived from the pokes this file only makes.
extension AppModel {
  /// A channel's pool as the plan reads it: the saved compositions in its set, in the set's order.
  func channelPool(_ ch: Channel) -> [ChannelPoolEntry] {
    guard let set = try? setStore.load(ch.poolSet) else { return [] }
    let saved = Dictionary(
      compositionStore.list().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    return set.items.compactMap { saved[$0.composition].map(ChannelPoolEntry.init) }
  }

  func channelTuning(_ ch: Channel) -> ChannelTuning {
    ChannelTuning(ch, pool: channelPool(ch))
  }

  /// What the engine reads from the app's stores: the dial's list, and a pool pick's payload.
  func installChannelHooks(_ dj: DJEngine) {
    dj.channelCatalog = { [weak self] in
      guard let self else { return [] }
      return self.channelStore.list().map(self.channelTuning)
    }
    dj.compositionPayload = { [weak self] id in
      try? self?.compositionStore.envelope(matching: id).envelope
    }
  }

  /// `dj_perform tune {channel: id}`: the whole channel and its pool go into the recorded poke.
  func tuneFromControl(_ v: JSONValue?) throws {
    guard let dj = engine else { return }
    guard let q = v?.string, !q.isEmpty else {
      dj.perform(.tune(channel: nil, pool: []))
      return
    }
    let ch = try findChannel(q)
    dj.perform(.tune(channel: ch, pool: channelPool(ch)))
  }

  func findChannel(_ q: String) throws -> Channel {
    do { return try channelStore.find(q) } catch let e as ChannelStore.StoreError {
      throw ControlRequestError.bad(e.description)
    }
  }

  /// Pool tracks filed in the tuned channel's set by other tools (`dj_compose load false set …`)
  /// join the engine's pool by the same poke `dj_channel add` makes, a couple of times a minute.
  func serviceChannelPool() {
    let now = uptime()
    guard now - channelPoolCheckedAt >= 4, let dj = engine, let ch = dj.autoMix.channel.tuned
    else { return }
    channelPoolCheckedAt = now
    guard let set = try? setStore.load(ch.poolSet) else { return }
    let have = Set(dj.autoMix.channel.pool.map(\.id))
    let fresh = set.items.map(\.composition).filter { !have.contains($0) }
    guard !fresh.isEmpty else { return }
    let saved = Dictionary(
      compositionStore.list().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    for id in fresh { if let e = saved[id] { dj.perform(.channelAdd(entry: ChannelPoolEntry(e))) } }
  }

  // MARK: dj_channel

  func controlChannel(_ p: JSONValue) throws -> JSONValue {
    guard let dj = engine else { throw ControlRequestError.bad("the audio engine did not start") }
    let action = p["action"]?.string ?? "list"
    func channel() throws -> Channel {
      if let q = p["id"]?.string, !q.isEmpty { return try findChannel(q) }
      if let t = dj.autoMix.channel.tuned { return t }
      throw ControlRequestError.bad("which channel? pass `id` (dj_channel list), or tune one")
    }
    let tunedID = dj.autoMix.channel.tuned?.id
    switch action {
    case "list":
      let all = channelStore.list()
      return .object(
        JSONObject([
          ("directory", .string(channelStore.directory.path)),
          ("tuned", tunedID.map { .string($0) } ?? .null),
          (
            "channels",
            .array(
              all.map { c in
                var o = (c.json.object ?? JSONObject())
                o["summary"] = .string(c.summary)
                o["tuned"] = .bool(c.id == tunedID)
                o["poolDepth"] = .int(channelPool(c).count)
                return .object(o)
              })
          ),
        ]))

    case "show":
      let c = try channel()
      let pool = c.id == tunedID ? dj.autoMix.channel.pool : channelPool(c)
      let played = Set(c.id == tunedID ? dj.autoMix.channel.played : [])
      return .object(
        JSONObject([
          ("channel", c.json), ("summary", .string(c.summary)),
          ("problems", .array(c.problems().map { .string($0) })),
          ("tuned", .bool(c.id == tunedID)),
          (
            "pool",
            .array(
              pool.map { e in
                var o = e.json.object ?? JSONObject()
                if c.id == tunedID { o["played"] = .bool(played.contains(e.id)) }
                return .object(o)
              })
          ),
        ]))

    case "save":
      guard let def = p["definition"] ?? p["channel"], let c = Channel(json: def) else {
        throw ControlRequestError.bad(
          "save needs `definition`: an object with at least a name or id, and genres …")
      }
      let url: URL
      do { url = try channelStore.save(c) } catch let e as ChannelStore.StoreError {
        throw ControlRequestError.bad(e.description)
      }
      // the tuned channel re-read at once (what played stays)
      if c.id == tunedID { dj.perform(.tune(channel: c, pool: channelPool(c))) }
      return .object(
        JSONObject([
          ("saved", .string(url.path)), ("channel", c.json),
          ("poolSet", .string(c.poolSet)),
        ]))

    case "delete":
      let c = try channel()
      if c.id == tunedID { dj.perform(.tune(channel: nil, pool: [])) }
      do { try channelStore.delete(c.id) } catch let e as ChannelStore.StoreError {
        throw ControlRequestError.bad(e.description)
      }
      return .object(JSONObject([("deleted", .string(c.id))]))

    case "tune":
      if p["off"]?.bool == true || (p["id"] == nil && p["channel"] == nil) {
        try tuneFromControl(nil)
      } else {
        try tuneFromControl(p["id"] ?? p["channel"])
      }
      poll()
      return dj.channelJSON

    case "status":
      poll()
      return dj.channelJSON

    case "skip":
      guard tunedID != nil else {
        throw ControlRequestError.bad("no channel is tuned (dj_channel tune {id})")
      }
      dj.perform(.autoMixNow)
      poll()
      return dj.channelJSON

    case "queue":
      let c = try channel()
      let live = c.id == tunedID
      let pool = live ? dj.autoMix.channel.pool : channelPool(c)
      let played = Set(live ? dj.autoMix.channel.played : [])
      let mix = dj.autoMix.playing.flatMap { dj[$0]?.effectiveBPM }
      let rows: [JSONValue] = pool.filter { !played.contains($0.id) }.map { e in
        var o = e.json.object ?? JSONObject()
        o["fit"] = .string(dj.channelFit(e, under: c))
        return .object(o)
      }
      return .object(
        JSONObject([
          ("channel", .string(c.id)), ("set", .string(c.poolSet)),
          ("unplayed", .int(rows.count)), ("played", .int(played.count)), ("queue", .array(rows)),
          ("playingBPM", mix.map { .number($0.rounded()) } ?? .null),
        ]))

    case "add":
      let c = try channel()
      guard let q = p["composition"]?.string ?? p["track"]?.string, !q.isEmpty else {
        throw ControlRequestError.bad("add needs `composition`: a saved track's id (dj_compositions)")
      }
      let found: CompositionStore.Entry
      do { found = try compositionStore.envelope(matching: q).entry } catch {
        throw ControlRequestError.bad("\(error)")
      }
      var set = (try? setStore.load(c.poolSet)) ?? DJSet(name: c.poolSet, created: Self.isoNow())
      if !set.items.contains(where: { $0.composition == found.id }) {
        set.items.append(SetItem(composition: found.id))
        do { try setStore.save(set) } catch {
          throw ControlRequestError.bad("can't write the set `\(c.poolSet)`: \(error)")
        }
      }
      let entry = ChannelPoolEntry(found)
      if c.id == tunedID { dj.perform(.channelAdd(entry: entry)) }
      return .object(
        JSONObject([
          ("channel", .string(c.id)), ("set", .string(c.poolSet)), ("added", entry.json),
          ("poolDepth", .int(set.items.count)),
        ]))

    default:
      throw ControlRequestError.bad(
        "unknown action `\(action)` (list | show | save | delete | tune | status | skip | queue | add)")
    }
  }
}
