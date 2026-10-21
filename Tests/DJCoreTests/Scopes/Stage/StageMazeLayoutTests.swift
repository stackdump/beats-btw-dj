import Testing

@testable import DJCore

// The Maze's layout: a ring of N steps folded into a serpentine corridor, and the stack of rings
// fitted to the playfield. Pure values, no engine.

@Suite struct StageMazeLayoutTests {
  static let area = StageRect(x: 20, y: 80, w: 1060, h: 560)

  static func specs(_ sizes: [Int]) -> [MazeRingSpec] {
    // ranks from the top down, importance in the same order as the roles' (kick last = highest
    // importance, so it is kept longest)
    sizes.enumerated().map {
      MazeRingSpec(id: "r\($0.offset)", size: $0.element, rank: $0.offset, importance: sizes.count - $0.offset)
    }
  }

  @Test func aRingIsAClosedCorridorWithEvenlySpacedNodes() {
    let c = MazeLayout.corridor(
      id: "x", size: 32, rows: 2, rowLen: 300, rowGap: 30, origin: StagePoint(x: 100, y: 100))
    #expect(c.nodes.count == 32 && c.rows == 2)
    #expect(c.points.first == StagePoint(x: 100, y: 100), "node 0 starts the first row")
    #expect(c.nodes[0] == StagePoint(x: 100, y: 100))
    // the loop closes: the last point is where the closing segment starts, and it is near node 0
    let last = c.points[c.points.count - 1]
    #expect(abs(last.y - 100) < 1e-9 && last.x < 100)
    // equal arclength between nodes: sampling at k + 0.5 sits between node k and k + 1
    let step = c.length / 32
    for k in 0..<32 {
      let a = c.at(arclength: Double(k) * step).point
      #expect(abs(a.x - c.nodes[k].x) < 1e-6 && abs(a.y - c.nodes[k].y) < 1e-6)
    }
    #expect(c.at(node: 32).point == c.nodes[0], "wraps")
    #expect(c.at(node: -1).point == c.nodes[31], "wraps backwards")
    // the cumulative table is monotonic and ends before the closing segment
    #expect(zip(c.cumulative, c.cumulative.dropFirst()).allSatisfy { $0 <= $1 })
    #expect(c.cumulative.last! < c.length)
  }

  @Test func theHeroHeadsRightOnTheFirstRowAndBackOnTheSecond() {
    let c = MazeLayout.corridor(
      id: "x", size: 40, rows: 2, rowLen: 400, rowGap: 30, origin: StagePoint(x: 0, y: 0))
    let first = c.at(node: 1)
    #expect(abs(first.heading) < 1e-9, "east")
    // somewhere on the way round the heading is west
    var seenWest = false
    for k in 0..<400 where abs(abs(c.at(arclength: c.length * Double(k) / 400).heading) - Double.pi) < 1e-6 {
      seenWest = true
    }
    #expect(seenWest)
  }

  @Test func rowsGrowWithTheRingAndStayEven() {
    var last = 0
    for n in [8, 16, 64, 128, 256, 512, 1024, 4096] {
      let r = MazeLayout.rows(size: n, spacing: 6, rowGap: 14, rowMax: 900)
      #expect(r % 2 == 0 && r >= 2 && r >= last, "\(n) steps fold into \(r) rows")
      last = r
    }
    #expect(MazeLayout.rows(size: 16, spacing: 6, rowGap: 14, rowMax: 900) == 2, "a short ring is a racetrack")
    #expect(MazeLayout.rows(size: 1024, spacing: 6, rowGap: 14, rowMax: 900) >= 8)
  }

  @Test func everyRingFitsThePlayfieldFrom16To1024Steps() {
    for sizes in [[16], [16, 64, 64, 64, 8, 16], [1024], [1024, 512, 256, 128, 64, 16], [16, 16, 16, 16, 1024, 1024]] {
      let a = Self.area
      let layout = MazeLayout.solve(rings: Self.specs(sizes), area: a)
      #expect(layout.corridors.count + layout.hidden == sizes.count, "\(sizes)")
      #expect(layout.hidden == 0, "\(sizes) all fit a full window")
      let half = layout.corridorWidth / 2 + 3
      for c in layout.corridors {
        #expect(c.nodes.count == c.size)
        #expect(c.bounds.x - half >= a.x - 1 && c.bounds.x + c.bounds.w + half <= a.x + a.w + 1, "\(sizes): \(c.id) wide")
        #expect(c.bounds.y - half >= a.y - 1 && c.bounds.y + c.bounds.h + half <= a.y + a.h + 1, "\(sizes): \(c.id) high")
        for p in c.nodes {
          #expect(p.x >= a.x && p.x <= a.x + a.w && p.y >= a.y && p.y <= a.y + a.h)
        }
      }
      // stacked, never overlapping: each corridor's box ends above the next one's
      for (u, v) in zip(layout.corridors, layout.corridors.dropFirst()) {
        #expect(u.bounds.y + u.bounds.h + layout.corridorWidth < v.bounds.y, "\(sizes): \(u.id) over \(v.id)")
      }
    }
  }

  @Test func allCorridorsKeepTheSamePelletSpacing() {
    let layout = MazeLayout.solve(rings: Self.specs([16, 64, 64, 256]), area: Self.area)
    #expect(layout.corridors.count == 4)
    for c in layout.corridors {
      // (a corridor whose row would be shorter than three gaps is stretched; none here)
      #expect(abs(c.spacing - layout.spacing) / layout.spacing < 0.12, "\(c.id): \(c.spacing) vs \(layout.spacing)")
    }
  }

  @Test func aBiggerRingFoldsIntoMoreRowsAndTheSpacingShrinksToFit() {
    let small = MazeLayout.solve(rings: Self.specs([16]), area: Self.area)
    let big = MazeLayout.solve(rings: Self.specs([1024]), area: Self.area)
    #expect(small.corridors[0].rows == 2)
    #expect(big.corridors[0].rows > 2 && big.corridors[0].rows % 2 == 0)
    #expect(big.spacing < small.spacing, "1024 steps get closer pellets than 16")
    #expect(big.spacing >= 3.2 - 1e-9)
  }

  @Test func ringsStackByRankTopToBottom() {
    let specs = [
      MazeRingSpec(id: "kick", size: 16, rank: 9, importance: 0),
      MazeRingSpec(id: "melody", size: 64, rank: 2, importance: 2),
      MazeRingSpec(id: "bass", size: 64, rank: 5, importance: 1),
    ]
    let layout = MazeLayout.solve(rings: specs, area: Self.area)
    #expect(layout.corridors.map(\.id) == ["melody", "bass", "kick"])
    #expect(layout.source == [1, 2, 0], "the corridor knows which input it was")
    let ys = layout.corridors.map(\.bounds.y)
    #expect(ys == ys.sorted())
  }

  @Test func whenNothingFitsTheLeastImportantRingsAreLeftOut() {
    let tiny = StageRect(x: 0, y: 0, w: 300, h: 160)
    let layout = MazeLayout.solve(rings: Self.specs([4096, 4096, 4096, 4096, 4096, 4096, 4096, 4096]), area: tiny)
    #expect(layout.hidden > 0 && layout.corridors.count == 8 - layout.hidden)
    #expect(!layout.corridors.isEmpty)
    #expect(layout.corridors.allSatisfy { $0.bounds.y >= tiny.y - 10 })
  }

  @Test func theLayoutAdaptsToASmallWindow() {
    let a = StageRect(x: 10, y: 40, w: 480, h: 260)
    let layout = MazeLayout.solve(rings: Self.specs([16, 64, 64, 64, 8, 16]), area: a, unit: 0.45)
    #expect(layout.hidden == 0)
    let half = layout.corridorWidth / 2
    for c in layout.corridors {
      #expect(c.bounds.x - half >= a.x - 1 && c.bounds.x + c.bounds.w + half <= a.x + a.w + 1)
      #expect(c.bounds.y - half >= a.y - 1 && c.bounds.y + c.bounds.h + half <= a.y + a.h + 1)
    }
    #expect(layout.rowGap < 20)
  }

  @Test func solvingIsDeterministicAndSurvivesDegenerateInput() {
    let a = MazeLayout.solve(rings: Self.specs([16, 64]), area: Self.area)
    let b = MazeLayout.solve(rings: Self.specs([16, 64]), area: Self.area)
    #expect(a == b)
    #expect(MazeLayout.solve(rings: [], area: Self.area).corridors.isEmpty)
    #expect(MazeLayout.solve(rings: Self.specs([1]), area: Self.area).corridors.isEmpty, "a ring needs two places")
    #expect(MazeLayout.solve(rings: Self.specs([16]), area: StageRect(x: 0, y: 0, w: 10, h: 10)).corridors.isEmpty)
  }
}
