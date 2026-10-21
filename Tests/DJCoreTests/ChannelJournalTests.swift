import Testing

@testable import DJCore

private let rate = 11_025.0

/// A tune is a poke like any other: journaled with the whole channel and pool, replayed to the
/// same state, carried by a checkpoint.
@MainActor
struct ChannelJournalTests {
  @Test func aTuneIsJournaledReplayedAndCheckpointed() throws {
    let dir = tempJournalDir()
    defer { removeDir(dir) }
    let dj = try DJEngine(decks: ["A", "B"], offline: true, sampleRate: rate)
    dj.deterministic = true
    try dj.start()
    defer { dj.stop() }
    let journal = try Journal(engine: dj, directory: dir, started: journalDate(1_760_000_000)) {
      JournalStoreState()
    }
    let conductor = OfflineConductor(engine: dj, router: ControllerRouter(engine: dj))
    let ch = houseChannel { $0.sources = ChannelSources(generated: 1, composed: 1) }
    let pool = [
      ChannelPoolEntry(id: "a", name: "A", source: "composed", tempo: 128),
      ChannelPoolEntry(id: "b", name: "B", source: "library", tempo: 126),
    ]
    var mid: JournalEntry?
    for b in 0..<80 {
      _ = try conductor.step {
        switch b {
        case 5: dj.perform(.tune(channel: ch, pool: pool))
        case 20: dj.perform(.channelAdd(entry: ChannelPoolEntry(id: "c", tempo: 130)))
        case 40: mid = journal.checkpoint()
        case 60: dj.perform(.tune(channel: nil, pool: []))
        default: break
        }
      }
    }
    journal.close()
    let c = try readNewestJournal(dir)
    let acts = c.entries.compactMap { e -> DeckAction? in
      if case .action(let a) = e.event { return a }
      return nil
    }
    #expect(acts.count == 3)
    #expect(acts.first == .tune(channel: ch, pool: pool), "the whole channel, not its name")
    // replayed up to the moment before the tune ends: tuned, the pool as filed
    let at = try #require(c.entries.first { if case .action(.tune(nil, _)) = $0.event { true } else { false } })
    let before = try Journal.replay(c, toSeq: at.seq - 1, fromStart: true).state
    #expect(before.autoMix.channel.tuned == ch)
    #expect(before.autoMix.channel.pool.map(\.id) == ["a", "b", "c"])
    #expect(before.autoMix.settings.on)
    // from the mid checkpoint the same state
    let viaCheckpoint = try Journal.replay(c, toSeq: at.seq - 1).state
    #expect(viaCheckpoint.autoMix.channel == before.autoMix.channel)
    #expect(mid != nil, "the checkpoint was written")
    // to the end: tuned away, auto-mix off again
    let end = try Journal.replay(c, fromStart: true).state
    #expect(end.autoMix.channel.isDefault && !end.autoMix.settings.on)
    // a checkpoint line carries it (the line is the state's JSON)
    let state = JournalState(engine: dj)
    #expect(JournalState(json: state.json) == state)
  }
}
