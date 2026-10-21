/// The deck's `playing` flag is what was asked for; the audio thread's `isPlaying` is what it did.
/// A play the runner ignored (no project applied yet, a command that raced a load) leaves the two
/// apart for good, so the button says "pause" over a silent deck. Seen apart for `patience` polls
/// in a row, the intent wins: the transport is sent again.
struct TransportReconciler {
  var patience = 10  // polls (30 Hz): long enough for a command in flight to land
  private var apart = 0

  /// The transport to re-send (`true` = play, `false` = pause), or nil when they agree or it's too soon.
  mutating func step(intended: Bool, actual: Bool) -> Bool? {
    guard intended != actual else { apart = 0; return nil }
    apart += 1
    guard apart >= patience else { return nil }
    apart = 0
    return intended
  }
}
