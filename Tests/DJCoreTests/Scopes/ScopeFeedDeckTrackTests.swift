import Testing

@testable import DJCore

// `ScopeFeed.deckTrack`: each net deck's own clock, song serial and project on a master feed (the
// Highway visualizer shows both decks side by side).

@MainActor
struct ScopeFeedDeckTrackTests {
  @Test func aMasterFeedGivesEachDeckItsOwnClockAndProject() throws {
    let rig = try ScopeRig(net: ["A", "B"])
    defer { rig.stop() }
    let master = rig.hub.feed(.master)
    master.acquire()
    rig.render(frames: 4096)
    rig.hub.pump()
    let a = try #require(master.deckTrack("A"))
    let b = try #require(master.deckTrack("B"))
    #expect(a.clock.transport == .playing && b.clock.transport == .playing)
    #expect(a.serial != 0 && b.serial != 0)
    #expect(a.project != nil && b.project != nil)
    // the lead's numbers are the lead's own
    let lead = try #require(master.leadDeck)
    #expect(master.deckTrack(lead)?.clock == master.clock)
    // a deck that is not followed has nothing
    #expect(master.deckTrack("Z") == nil)
    // a stopped deck says so, whatever the other does
    rig.dj["A"]!.setPlaying(false)
    rig.render(frames: 2048)
    rig.hub.pump()
    #expect(master.deckTrack("A")?.clock.transport == .stopped)
    #expect(master.deckTrack("B")?.clock.transport == .playing)
  }
}
