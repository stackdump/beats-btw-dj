import Testing

@testable import DJCore

@Suite struct TransportReconcilerTests {
  @Test func agreementSendsNothing() {
    var r = TransportReconciler()
    for _ in 0..<50 {
      #expect(r.step(intended: true, actual: true) == nil)
      #expect(r.step(intended: false, actual: false) == nil)
    }
  }

  @Test func aCommandInFlightIsGivenTimeToLand() {
    var r = TransportReconciler()
    for _ in 0..<(r.patience - 1) { #expect(r.step(intended: true, actual: false) == nil) }
    #expect(r.step(intended: true, actual: true) == nil)  // it landed: the count starts over
    for _ in 0..<(r.patience - 1) { #expect(r.step(intended: true, actual: false) == nil) }
  }

  @Test func anIgnoredPlayIsSentAgain() {
    var r = TransportReconciler()
    var sent: Bool?
    for _ in 0..<r.patience { sent = r.step(intended: true, actual: false) }
    #expect(sent == true)
  }

  @Test func anIgnoredPauseIsSentAgain() {
    var r = TransportReconciler()
    var sent: Bool?
    for _ in 0..<r.patience { sent = r.step(intended: false, actual: true) }
    #expect(sent == false)
  }
}
