import Testing

@testable import DJCore

// The Maze visualizer's logic: what a frame of rings, step and deck state turns into. Inputs are
// injected (`StageMazeModel.advance(width:height:input:)`), so no engine runs; the real-song cases
// build their rings from a composed project.

@MainActor
@Suite struct StageMazeModelTests {
  static let w = 1100.0
  static let h = 760.0

  static func ring(
    _ id: String, deck: String = "A", role: MazeRole, size: Int, hits: [Int: Int] = [:],
    token: Int = 0, muted: Bool = false
  ) -> MazeRingInput {
    var v = [Int](repeating: 0, count: size)
    for (k, vel) in hits { v[k] = vel }
    return MazeRingInput(
      id: "\(deck)/\(id)", deck: deck, netId: id, role: role, size: size, velocities: v,
      token: token, muted: muted)
  }

  static func input(
    _ rings: [MazeRingInput], step: Double, serial: Int32 = 1, transport: ScopeTransport = .playing,
    macro: Bool = false, timeline: StageControlTimeline = .empty, wander: [StageWanderDeck] = [],
    decks: Int = 1
  ) -> MazeInput {
    MazeInput(
      rings: rings, leadDeck: "A", step: step, transport: transport, macro: macro,
      timeline: timeline, trackSerial: serial, wander: wander, decks: decks)
  }

  static let kit = [
    ring("kick", role: .kick, size: 16, hits: [0: 100, 4: 100, 8: 100, 12: 100]),
    ring("bass", role: .bass, size: 64, hits: [0: 90, 6: 80, 10: 120]),
  ]

  func dist(_ a: StagePoint, _ b: StagePoint) -> Double {
    ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
  }

  func run(_ m: StageMazeModel, _ input: MazeInput, now: Double = 10, dt: Double = 1.0 / 30) {
    m.advance(width: Self.w, height: Self.h, input: input, now: now, dt: dt)
  }

  // MARK: roles

  @Test func aSongsNetsFindTheirRoles() {
    let spec = TrackSpec(genre: "techno", seed: 42, structure: "standard")
    let rings = MazeRingInput.rings(of: DJMusicality.apply(spec.project(), spec: spec))
    let roles = Dictionary(uniqueKeysWithValues: rings.map { ($0.netId, $0.role) })
    #expect(roles["kick-0"] == .kick && roles["snare"] == .snare && roles["hihat-0"] == .hat)
    #expect(roles["bass-0"] == .bass && roles["harmony"] == .harmony && roles["melody-0"] == .melody)
    #expect(roles["hit1"] == .stinger)
    #expect(!rings.contains { $0.netId.hasPrefix("fill") || $0.netId.hasPrefix("struct") }, "control nets are no corridors")
    #expect(rings.filter { $0.role == .bass }.count == 1, "one corridor per riff group, not per variant")
    #expect(rings.first { $0.netId == "kick-0" }!.velocities.filter { $0 > 0 }.count == 4)
    // register order, top to bottom
    #expect(MazeRole.stinger.rank < MazeRole.melody.rank && MazeRole.melody.rank < MazeRole.harmony.rank)
    #expect(MazeRole.bass.rank < MazeRole.kick.rank && MazeRole.snare.rank < MazeRole.kick.rank)
    #expect(MazeRole.of(netId: "x", riffGroup: "", instrument: "", channel: 10) == .perc)
  }

  // MARK: the hero

  @Test func theHeroSitsOnTheStepAndChompsOnTheGrid() {
    let m = StageMazeModel()
    run(m, Self.input(Self.kit, step: 21))
    var s = m.scene
    #expect(s.rings.count == 2)
    let kick = s.rings.first { $0.role == .kick }!
    let bass = s.rings.first { $0.role == .bass }!
    #expect(kick.pos == 5 && bass.pos == 21, "step 21 is node 5 of the 16-ring and 21 of the 64")
    #expect(kick.eaten == 5 && bass.eaten == 21)
    #expect(kick.mouth < 1e-9, "the mouth is shut on the step")
    run(m, Self.input(Self.kit, step: 21.5))
    s = m.scene
    #expect(abs(s.rings.first { $0.role == .kick }!.mouth - 1) < 1e-9, "wide open between steps")
    // the hero is where the corridor says node 5.5 is
    let kc = s.layout.corridors[s.rings.first { $0.role == .kick }!.corridor]
    let p = kc.at(node: 5.5).point
    #expect(s.rings.first { $0.role == .kick }!.hero == p)
  }

  @Test func theLapRollsOverAndTheMazeRefills() {
    let m = StageMazeModel()
    run(m, Self.input(Self.kit, step: 15.5))
    #expect(m.scene.rings.first { $0.role == .kick }!.eaten == 15, "everything but the last is eaten")
    run(m, Self.input(Self.kit, step: 16.2))
    let k = m.scene.rings.first { $0.role == .kick }!
    #expect(k.eaten == 0 && k.pos < 1, "a new lap: only node 0 is gone")
  }

  @Test func thePictureIsAFunctionOfTheStepNotOfTheFrames() {
    let a = StageMazeModel()
    let b = StageMazeModel()
    run(a, Self.input(Self.kit, step: 70.3))
    for s in stride(from: 0.0, through: 70.3, by: 3.1) { run(b, Self.input(Self.kit, step: s)) }
    run(b, Self.input(Self.kit, step: 70.3))
    #expect(a.scene.rings == b.scene.rings)
    #expect(a.scene.layout == b.scene.layout)
    #expect(a.scene.ghosts == b.scene.ghosts)
  }

  // MARK: the score

  @Test func eatingScoresTenForAPlaceAndTenTimesVelocityForANote() {
    let m = StageMazeModel()
    let rings = [Self.ring("kick", role: .kick, size: 16, hits: [0: 100, 4: 50])]
    run(m, Self.input(rings, step: 0))
    #expect(m.scene.score == 1000, "step 0 eats the kick note at velocity 100")
    run(m, Self.input(rings, step: 3.9))
    #expect(m.scene.score == 1000 + 3 * 10, "steps 1, 2 and 3 are plain places")
    run(m, Self.input(rings, step: 4.0))
    #expect(m.scene.score == 1030 + 500)
    #expect(m.scene.streak == 1)
    run(m, Self.input(rings, step: 5.0))
    #expect(m.scene.streak == 0, "a step with no note ends the streak")
  }

  @Test func mutedRingsDontScoreAndAFrameDropDoesntLoseSteps() {
    let m = StageMazeModel()
    let n = StageMazeModel()
    let muted = [Self.ring("kick", role: .kick, size: 16, hits: [0: 100, 2: 100], muted: true)]
    run(m, Self.input(muted, step: 10))
    #expect(m.scene.score == 0)
    // 16 steps seen frame by frame, or in one jump: the same score
    let live = Self.kit
    for s in 0...16 { run(m, Self.input(live, step: Double(s) + 0.5, serial: 2)) }
    run(n, Self.input(live, step: 0.5, serial: 2))
    run(n, Self.input(live, step: 16.5, serial: 2))
    #expect(m.scene.score == n.scene.score && n.scene.score > 0)
  }

  @Test func aSeekDoesntScoreAndABackwardSeekKeepsTheScore() {
    let m = StageMazeModel()
    run(m, Self.input(Self.kit, step: 4.5))
    let before = m.scene.score
    run(m, Self.input(Self.kit, step: 400))
    #expect(m.scene.score == before, "a jump of more than four bars is not eaten")
    run(m, Self.input(Self.kit, step: 8))
    #expect(m.scene.score == before)
    run(m, Self.input(Self.kit, step: 9))
    #expect(m.scene.score > before)
  }

  @Test func aStoppedDeckScoresNothing() {
    let m = StageMazeModel()
    run(m, Self.input(Self.kit, step: 4.5, transport: .stopped))
    #expect(m.scene.score == 0)
  }

  @Test func aNewSongStartsANewGameAndKeepsTheHighScore() {
    let m = StageMazeModel()
    run(m, Self.input(Self.kit, step: 0, serial: 1))
    run(m, Self.input(Self.kit, step: 30, serial: 1))
    let first = m.scene.score
    #expect(first > 0 && m.scene.highScore == first)
    run(m, Self.input(Self.kit, step: 0, serial: 2))
    #expect(m.scene.score < first && m.scene.score > 0, "back to the new song's first step")
    #expect(m.scene.highScore == first, "the best finished track stays")
  }

  @Test func aNoteBitesPopsUpItsPointsAndFades() {
    let m = StageMazeModel()
    run(m, Self.input(Self.kit, step: 8.5))
    var kick = m.scene.rings.first { $0.role == .kick }!
    let pop = kick.popups.first { $0.node == 8 }
    #expect(pop?.points == 1000 && pop!.age < 0.2)
    #expect(kick.glow > 0.5, "the walls light with the bite")
    run(m, Self.input(Self.kit, step: 13.5))
    kick = m.scene.rings.first { $0.role == .kick }!
    #expect(kick.popups.contains { $0.node == 12 } && !kick.popups.contains { $0.node == 8 }, "node 8's score has gone")
    run(m, Self.input(Self.kit, step: 11.5))
    #expect(m.scene.rings.first { $0.role == .kick }!.popups.contains { $0.node == 8 && $0.age > 0.5 })
  }

  @Test func theFirstLapHasNoPopupsForNodesNotYetEaten() {
    let m = StageMazeModel()
    run(m, Self.input(Self.kit, step: 1.5))
    // node 12 (a hit) is behind the start of the lap in ring order, not eaten
    #expect(m.scene.rings.first { $0.role == .kick }!.popups.allSatisfy { $0.node <= 1 })
  }

  // MARK: walls, ghosts, power

  @Test func aMutedRingIsWalledOff() {
    let m = StageMazeModel()
    let rings = [
      Self.ring("kick", role: .kick, size: 16, hits: [0: 100]),
      Self.ring("bass", role: .bass, size: 64, hits: [0: 100], muted: true),
    ]
    run(m, Self.input(rings, step: 5))
    let bass = m.scene.rings.first { $0.role == .bass }!
    #expect(bass.muted && bass.popups.isEmpty && bass.glow == 0)
  }

  @Test func theOtherDecksTokenIsAGhostOnTheSharedRolesCorridor() {
    let m = StageMazeModel()
    var rings = Self.kit
    rings.append(Self.ring("kick", deck: "B", role: .kick, size: 16, token: 8))
    rings.append(Self.ring("harmony", deck: "B", role: .harmony, size: 64, token: 3))
    run(m, Self.input(rings, step: 8, decks: 2), dt: 10)
    let s = m.scene
    #expect(s.ghosts.count == 1, "only the kick is on both decks; harmony isn't on A")
    let g = s.ghosts[0]
    let kc = s.layout.corridors[g.corridor]
    #expect(kc.id == "A/kick")
    let at = kc.at(node: 8).point
    #expect(abs(g.point.x - at.x) < 1e-6 && abs(g.point.y - at.y) < 1e-6, "halfway round, as B's token is")
    #expect(g.mode == .chase && s.lives == 2)
    run(m, Self.input(rings, step: 8, decks: 2), dt: 10)
    #expect(m.scene.ghosts == s.ghosts)
    // B's token in phase with A's hero puts the ghost on the hero
    var inPhase = Self.kit
    inPhase.append(Self.ring("kick", deck: "B", role: .kick, size: 16, token: 8))
    let n = StageMazeModel()
    run(n, Self.input(inPhase, step: 8, serial: 5, decks: 2), dt: 10)
    let hero = n.scene.rings.first { $0.role == .kick }!.hero
    #expect(abs(n.scene.ghosts[0].point.x - hero.x) < 1e-6)
  }

  @Test func theGhostGlidesToItsTargetWithTheFrameTime() {
    let m = StageMazeModel()
    var rings = Self.kit
    rings.append(Self.ring("kick", deck: "B", role: .kick, size: 16, token: 2))
    run(m, Self.input(rings, step: 2, decks: 2), dt: 1)
    rings[2].token = 6
    run(m, Self.input(rings, step: 3, decks: 2), dt: 0.01)
    let kc = m.scene.layout.corridors[m.scene.ghosts[0].corridor]
    let from = kc.at(node: 2).point
    let to = kc.at(node: 6).point
    let g = m.scene.ghosts[0].point
    #expect(dist(g, from) < dist(to, from) * 0.5, "mostly still at the start of the move")
    run(m, Self.input(rings, step: 4, decks: 2), dt: 5)
    let g2 = m.scene.ghosts[0].point
    #expect(dist(g2, to) < 0.5, "and there a moment later")
  }

  @Test func aMacroOrADropIsPowerPelletMode() {
    let m = StageMazeModel()
    run(m, Self.input(Self.kit, step: 10))
    #expect(!m.scene.power)
    run(m, Self.input(Self.kit, step: 11, macro: true))
    #expect(m.scene.power)
    // a real song: techno 42 drops at step 256 (two bars of power, then back to chasing)
    let spec = TrackSpec(genre: "techno", seed: 42, structure: "standard")
    let t = StageControlTimeline.build(DJMusicality.apply(spec.project(), spec: spec))
    var rings = Self.kit
    rings.append(Self.ring("kick", deck: "B", role: .kick, size: 16, token: 2))
    let n = StageMazeModel()
    run(n, Self.input(rings, step: 250, timeline: t, decks: 2))
    #expect(!n.scene.power && n.scene.ghosts.first?.mode == .chase)
    run(n, Self.input(rings, step: 262, timeline: t, decks: 2))
    #expect(n.scene.power && n.scene.ghosts.first?.mode == .scared, "the ghost turns blue at the drop")
    run(n, Self.input(rings, step: 300, timeline: t, decks: 2))
    #expect(!n.scene.power && n.scene.ghosts.first?.mode == .chase)
  }

  @Test func aWanderMoveSendsAGhostRoundACorridorForTwoBars() {
    let m = StageMazeModel()
    func wander(_ step: Int, _ kind: WanderMoveKind = .seed) -> [StageWanderDeck] {
      let mv = WanderMove(step: step, bar: 16, kind: kind, detail: "seed 41 → 44", spec: nil, cid: nil)
      return [StageWanderDeck(deck: "A", on: true, step: step, moves: [mv])]
    }
    run(m, Self.input(Self.kit, step: 10, wander: wander(3)))
    #expect(m.scene.ghosts.isEmpty, "the first look at a deck's walk only notes where it is")
    run(m, Self.input(Self.kit, step: 12, wander: wander(4)))
    #expect(m.scene.ghosts.count == 1)
    let born = m.scene.ghosts[0]
    run(m, Self.input(Self.kit, step: 20, wander: wander(4)))
    #expect(m.scene.ghosts.count == 1 && m.scene.ghosts[0].point != born.point, "it runs")
    #expect(m.scene.texts.contains { $0.text.hasPrefix("A: SEED 41 > 44") }, "the move is in the ticker")
    run(m, Self.input(Self.kit, step: 12 + StageMazeModel.sprintSteps + 1, wander: wander(4)))
    #expect(m.scene.ghosts.isEmpty, "gone after two bars")
    // another kind of move, another colour
    let n = StageMazeModel()
    run(n, Self.input(Self.kit, step: 10, wander: wander(3)))
    run(n, Self.input(Self.kit, step: 12, wander: wander(4, .macro)))
    #expect(n.scene.ghosts[0].color != born.color)
  }

  // MARK: states and HUD

  @Test func theStateOfTheGameIsOnTheScreen() {
    let m = StageMazeModel()
    run(m, Self.input(Self.kit, step: 3))
    #expect(m.scene.banner == .ready)
    #expect(m.scene.texts.contains { $0.text == "READY!" && $0.plate })
    run(m, Self.input(Self.kit, step: 100))
    #expect(m.scene.banner == .none)
    run(m, Self.input(Self.kit, step: 100, transport: .stopped))
    #expect(m.scene.banner == .gameOver)
    #expect(m.scene.texts.contains { $0.text == "GAME OVER" })
    run(m, Self.input(Self.kit, step: 0, transport: .stopped))
    #expect(m.scene.banner == .ready, "loaded and not started")
    run(m, Self.input([], step: 0, transport: .noNet, decks: 0))
    #expect(m.scene.banner == .insertCoin && m.scene.rings.isEmpty && m.scene.layout.corridors.isEmpty)
    #expect(m.scene.texts.contains { $0.text == "INSERT COIN" })
  }

  @Test func theHeaderHasTheArcadeFurniture() {
    let m = StageMazeModel()
    let spec = TrackSpec(genre: "techno", seed: 42, structure: "standard")
    let t = StageControlTimeline.build(DJMusicality.apply(spec.project(), spec: spec))
    m.advance(
      width: Self.w, height: Self.h, input: Self.input(Self.kit, step: 300, timeline: t, decks: 2),
      now: 0.1)
    let texts = m.scene.texts.map(\.text)
    #expect(texts.contains("1UP") && texts.contains("HIGH SCORE"))
    #expect(texts.contains("BAR 19"), "step 300 is the 19th bar: \(texts)")
    #expect(texts.contains("DROP"), "the section: \(texts)")
    #expect(m.scene.lives == 2)
    #expect(m.scene.fruits.count == 3 && m.scene.fruits.last == 2, "a fruit per section gone by")
    // every text fits the window
    for x in m.scene.texts {
      #expect(x.left >= 0 && x.left + x.width <= Self.w, "\(x.text)")
    }
    // 1UP blinks with the clock
    m.advance(width: Self.w, height: Self.h, input: Self.input(Self.kit, step: 301, timeline: t), now: 0.6)
    #expect(!m.scene.texts.contains { $0.text == "1UP" })
  }

  @Test func theLayoutFollowsTheWindowAndIsRebuiltOnlyWhenTheRingsChange() {
    let m = StageMazeModel()
    m.advance(width: 1100, height: 760, input: Self.input(Self.kit, step: 1))
    let big = m.scene.layout
    m.advance(width: 1100, height: 760, input: Self.input(Self.kit, step: 2))
    #expect(m.scene.layout == big)
    m.advance(width: 520, height: 360, input: Self.input(Self.kit, step: 2))
    let small = m.scene.layout
    #expect(small != big && small.rowGap < big.rowGap)
    let f = m.scene.field
    for c in small.corridors {
      #expect(c.bounds.x >= f.x && c.bounds.x + c.bounds.w <= f.x + f.w)
      #expect(c.bounds.y >= f.y && c.bounds.y + c.bounds.h <= f.y + f.h)
    }
    #expect(m.scene.pixel < 3)
  }

  @Test func theBigMazeFoldsAndRunsAThousandStepRing() {
    let m = StageMazeModel()
    let rings = [
      Self.ring("melody", role: .melody, size: 1024, hits: [0: 90, 512: 127]),
      Self.ring("bass", role: .bass, size: 256, hits: [0: 100]),
      Self.ring("kick", role: .kick, size: 16, hits: [0: 100, 4: 100]),
    ]
    run(m, Self.input(rings, step: 700.4))
    let s = m.scene
    #expect(s.layout.hidden == 0 && s.layout.corridors.count == 3)
    #expect(s.layout.corridors[0].rows > 2, "the long ring is a serpentine")
    #expect(s.rings[0].pos == 700.4.truncatingRemainder(dividingBy: 1024) && s.rings[0].eaten == 700)
  }

  // MARK: font

  @Test func theFontCoversTheHUDAndEveryGlyphIs5x7() {
    for ch in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!-+:./>?'= " {
      #expect(MazeFont.glyphs[ch]?.count == 7, "\(ch)")
      #expect(MazeFont.glyphs[ch]!.allSatisfy { $0 < 32 }, "\(ch) is five cells wide")
    }
    #expect(MazeFont.width("1UP") == 17 && MazeFont.width("") == 0)
    #expect(MazeFont.sanitize("seed 41 → 44 · x") == "SEED 41 > 44 - X")
    #expect(MazeFont.sanitize("é~{") == "")
    let a = MazeFont.cells("A")
    #expect(a.count == 18 && a.allSatisfy { $0.col < 5 && $0.row < 7 })
    #expect(MazeFont.cells("II").contains { $0.col >= 6 }, "the second character is 6 cells over")
  }
}
