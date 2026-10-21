import Testing

@testable import DJCore
@testable import DJViews

/// `dj_channel`, `dj_perform tune / channelStep`, `dj_state.channel`, and the strip. Every store is
/// a temporary one: nothing here reads or writes the app's own channels, sets or compositions.
@MainActor
struct ChannelControlTests {
  func model() throws -> AppModel {
    let dj = try DJEngine(decks: ["A", "B"], offline: true, sampleRate: 22_050)
    dj.deterministic = true
    dj["A"]!.loadDemo()
    dj["B"]!.loadDemo()
    try dj.start()
    let m = AppModel(
      engine: dj, favorites: temporaryFavorites(), compositions: temporaryCompositions(),
      sets: temporarySets(), channels: temporaryChannels())
    m.defaults = scratchDefaults()
    m.start()
    return m
  }

  func call(_ m: AppModel, _ method: String, _ json: String = "{}") async throws -> JSONValue {
    try await m.control(method, try JSONValue.parse(json))
  }

  func ch(_ m: AppModel, _ json: String) async throws -> JSONValue {
    try await call(m, "channel", json)
  }

  let definition =
    #"{"name":"Deep house","genres":["house","techno"],"instruments":{"melody":["supersaw"]},"tempo":{"min":120,"max":135},"sources":{"generated":1,"composed":1},"cuts":true}"#

  func roll(_ name: String, tempo: Int, set: String? = nil) -> String {
    #"{"load":false,"name":"\#(name)","tempo":\#(tempo),"energy":0.6,"key":"A minor","# + (set.map { #""set":"\#($0)","# } ?? "")
      + #""parts":{"kick":{"every":16,"until":64,"notes":[[0],[4],[8],[12]]},"bass":{"every":16,"until":64,"notes":[[2,45,2]]}}}"#
  }

  @Test func savingListingShowingAndDeleting() async throws {
    let m = try model()
    let empty = try await ch(m, "{}")
    #expect(empty["channels"]?.array?.isEmpty == true && empty["tuned"] == .null)
    let saved = try await ch(m, #"{"action":"save","definition":\#(definition)}"#)
    #expect(saved["channel"]?["id"]?.string == "deep-house" && saved["poolSet"]?.string == "deep-house")
    #expect(saved["saved"]?.string?.hasSuffix("deep-house.json") == true)
    let list = try await ch(m, #"{"action":"list"}"#)
    let row = try #require(list["channels"]?.array?.first)
    #expect(row["id"]?.string == "deep-house" && row["tuned"]?.bool == false)
    #expect(row["summary"]?.string?.contains("house + techno") == true)
    #expect(row["poolDepth"]?.int == 0)
    let shown = try await ch(m, #"{"action":"show","id":"deep"}"#)
    #expect(shown["channel"]?["instruments"]?["melody"]?.array?.first?.string == "supersaw")
    #expect(shown["problems"]?.array?.isEmpty == true)
    await #expect { try await ch(m, #"{"action":"show","id":"nope"}"#) } throws: {
      "\($0)".contains("no channel called `nope`")
    }
    await #expect {
      try await ch(m, #"{"action":"save","definition":{"name":"Bad","genres":["nope"]}}"#)
    } throws: { "\($0)".contains("unknown genre `nope`") }
    await #expect { try await ch(m, #"{"action":"save"}"#) } throws: {
      "\($0)".contains("save needs `definition`")
    }
    let gone = try await ch(m, #"{"action":"delete","id":"deep-house"}"#)
    #expect(gone["deleted"]?.string == "deep-house")
    #expect(m.channelStore.list().isEmpty)
    await #expect { try await ch(m, #"{"action":"bogus"}"#) } throws: {
      "\($0)".contains("unknown action")
    }
  }

  @Test func tuningThroughPerformRecordsTheWholeChannelAndPool() async throws {
    let m = try model()
    _ = try await ch(m, #"{"action":"save","definition":\#(definition)}"#)
    _ = try await call(m, "composeRoll", roll("Roll One", tempo: 128, set: "deep-house"))
    let rec = try SessionRecorder.start(on: try #require(m.engine))
    let state = try await call(
      m, "perform", #"{"action":{"op":"tune","channel":"deep"}}"#)
    let c = try #require(state["channel"])
    #expect(c["tuned"]?.string == "deep-house" && c["mixing"]?.bool == true)
    #expect(c["pool"]?["depth"]?.int == 1 && c["pool"]?["unplayed"]?.int == 1)
    #expect(state["autoMix"]?["on"]?.bool == true)
    let events = rec.finish().events.map(\.kind)
    guard case .action(.tune(let recorded?, let pool)) = events.first else {
      Issue.record("not a tune: \(events)")
      return
    }
    #expect(recorded.id == "deep-house" && recorded.genres == ["house", "techno"])
    #expect(pool.map(\.name) == ["Roll One"] && pool.first?.source == "composed")
    #expect(pool.first?.tempo == 128 && pool.first?.key == "A minor")
    // away again
    let off = try await call(m, "perform", #"{"action":{"op":"tune","channel":null}}"#)
    #expect(off["channel"]?["tuned"] == .null && off["autoMix"]?["on"]?.bool == false)
    await #expect { try await call(m, "perform", #"{"action":{"op":"tune","channel":"nope"}}"#) } throws: {
      "\($0)".contains("no channel called")
    }
    await #expect {
      try await call(m, "perform", #"{"action":{"op":"channelAdd","entry":{"id":"x"}}}"#)
    } throws: { "\($0)".contains("use dj_channel add") }
  }

  @Test func filingAndQueueingTheTunedChannelsPool() async throws {
    let m = try model()
    _ = try await ch(m, #"{"action":"save","definition":\#(definition)}"#)
    _ = try await ch(m, #"{"action":"tune","id":"deep-house"}"#)
    // pre-rolled with load false, then filed: the set and the live pool both get it
    let r = try await call(m, "composeRoll", roll("Filed", tempo: 126))
    let id = try #require(r["saved"]?.string).split(separator: "/").last!.dropLast(5)
    let added = try await ch(m, #"{"action":"add","composition":"\#(id)"}"#)
    #expect(added["set"]?.string == "deep-house" && added["poolDepth"]?.int == 1)
    #expect(try m.setStore.load("deep-house").items.map(\.composition) == [String(id)])
    #expect(m.engine?.autoMix.channel.pool.map(\.id) == [String(id)])
    _ = try await ch(m, #"{"action":"add","composition":"\#(id)"}"#)  // once
    #expect(m.engine?.autoMix.channel.pool.count == 1)
    let q = try await ch(m, #"{"action":"queue"}"#)
    #expect(q["unplayed"]?.int == 1 && q["queue"]?.array?.first?["name"]?.string == "Filed")
    #expect(q["queue"]?.array?.first?["fit"]?.string == "blend")
    let status = try await ch(m, #"{"action":"status"}"#)
    #expect(status["tuned"]?.string == "deep-house" && status["pool"]?["depth"]?.int == 1)
    #expect(status["line"]?.string?.hasPrefix("Deep house") == true)
    // tracks filed by other tools (dj_compose load false set …) join the live pool by the same poke
    let other = try await call(m, "composeRoll", roll("Ahead", tempo: 124, set: "deep-house"))
    #expect(other["set"]?["items"]?.int == 2)
    #expect(m.engine?.autoMix.channel.pool.count == 1)
    var now = 1e12  // past any real uptime a poll stamped
    m.uptime = { now }
    m.serviceChannelPool()
    #expect(m.engine?.autoMix.channel.pool.map(\.name) == ["Filed", "Ahead"])
    now += 1  // less than the check interval: nothing to do, nothing doubled
    m.serviceChannelPool()
    #expect(m.engine?.autoMix.channel.pool.count == 2)
  }

  @Test func skipNeedsAChannelAndTheDialWalksTheStore() async throws {
    let m = try model()
    await #expect { try await ch(m, #"{"action":"skip"}"#) } throws: {
      "\($0)".contains("no channel is tuned")
    }
    _ = try await ch(m, #"{"action":"save","definition":\#(definition)}"#)
    _ = try await ch(m, #"{"action":"save","definition":{"name":"Acid trance","genres":["trance"]}}"#)
    // ids: acid-trance < deep-house; forward from nothing starts at the first
    var s = try await call(m, "perform", #"{"action":{"op":"channelStep","delta":1}}"#)
    #expect(s["channel"]?["tuned"]?.string == "acid-trance")
    s = try await call(m, "perform", #"{"action":{"op":"channelStep","delta":1}}"#)
    #expect(s["channel"]?["pending"]?.string == "deep-house", "the dial waits for a phrase")
    #expect(s["channel"]?["tuned"]?.string == "acid-trance")
    let skip = try await ch(m, #"{"action":"skip"}"#)
    #expect(skip["tuned"]?.string == "acid-trance")
    let quiet = try await ch(m, #"{"action":"tune","off":true}"#)
    #expect(quiet["tuned"] == .null)
    // the tool and the op are documented
    #expect(MCPBridge.methods["dj_channel"] == "channel")
    let tools = MCPBridge.tools
    #expect(tools.contains { $0["name"]?.string == "dj_channel" })
  }

  @Test func theStripShowsTheTunedChannelAndTheNextPick() async throws {
    let m = try model()
    #expect(m.channel.name == nil && m.channel.line == "no channel tuned")
    _ = try await ch(m, #"{"action":"save","definition":\#(definition)}"#)
    _ = try await ch(m, #"{"action":"tune","id":"deep-house"}"#)
    m.poll()
    #expect(m.channel.name == "Deep house" && m.channel.mixing)
    #expect(m.channel.line.hasPrefix("Deep house"))
    m.channelStep(1)
    m.poll()
    #expect(m.channel.pending == nil, "the only channel: the dial lands on itself, at once")
  }
}
