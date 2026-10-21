import Foundation

// StageMazeLayout: where the "Maze" visualizer puts a deck's ring nets. Pure values and pure
// functions (no SwiftUI, no clock), unit-tested in `StageMazeLayoutTests`.
//
// A composer ring is `p0 → t0 → p1 → … → p(n-1) → t(n-1) → p0` with one token: a closed corridor
// of N pellet nodes. Every ring becomes ONE corridor loop in the maze, and all of them share the
// same pellet spacing `d` (so the hero moves the same number of points per step in every
// corridor; a short ring simply laps sooner):
//
//   * a ring is laid out as a SERPENTINE: R rows (R even, at least 2) joined by half-circle
//     U-turns, closed by a return corridor on the left, so the loop is a racetrack for R = 2 and
//     folds into 4, 6, 8… rows as N grows. Node i sits at arclength i · L / N, node 0 at the start
//     of the first row heading right.
//   * the rings are stacked top to bottom by register (stingers and arps high, melody, harmony,
//     bass, then the drum kit with the kick lowest) and centred in the playfield.
//   * `solve` picks the largest `d` (down to a floor) at which the whole stack fits the area; if
//     even the floor does not fit, the corridors tighten, then the least important rings are
//     left out (`hidden`).

/// What the layout needs of one ring.
public struct MazeRingSpec: Equatable, Sendable {
  public var id: String
  /// Steps (nodes) in the ring.
  public var size: Int
  /// Top-to-bottom position (`MazeRole.rank`): lower is higher up the screen.
  public var rank: Int
  /// Which rings to keep when they do not all fit: lower is more important.
  public var importance: Int

  public init(id: String, size: Int, rank: Int, importance: Int = 0) {
    self.id = id
    self.size = size
    self.rank = rank
    self.importance = importance
  }
}

/// One ring's corridor: a closed polyline and the node positions on it.
public struct MazeCorridor: Equatable, Sendable {
  /// The spec's `id`.
  public var id: String
  public var size: Int
  /// Rows of the serpentine (even, at least 2).
  public var rows: Int
  /// The closed centre line (the last point joins the first), dense enough to stroke as a path.
  public var points: [StagePoint]
  /// Arclength at each point; `length` is the closed loop's.
  public var cumulative: [Double]
  public var length: Double
  /// Node `i` of the ring: at arclength `i · length / size`.
  public var nodes: [StagePoint]
  /// The box the corridor's centre line spans.
  public var bounds: StageRect

  /// Points between two nodes along the corridor (`length / size`).
  public var spacing: Double { size > 0 ? length / Double(size) : 0 }

  /// The point at `node` (any real number, wrapped into 0..<size) and the direction of travel
  /// there, in radians (screen coordinates, y down).
  public func at(node: Double) -> (point: StagePoint, heading: Double) {
    guard size > 0, points.count > 1, length > 0 else {
      return (points.first ?? StagePoint(x: 0, y: 0), 0)
    }
    let n = Double(size)
    var f = node.truncatingRemainder(dividingBy: n)
    if f < 0 { f += n }
    return at(arclength: f / n * length)
  }

  /// The point at arclength `s` (wrapped) and its heading.
  public func at(arclength raw: Double) -> (point: StagePoint, heading: Double) {
    var s = raw.truncatingRemainder(dividingBy: length)
    if s < 0 { s += length }
    // last index with cumulative <= s
    var lo = 0
    var hi = points.count - 1
    while lo < hi {
      let mid = (lo + hi + 1) / 2
      if cumulative[mid] <= s { lo = mid } else { hi = mid - 1 }
    }
    let a = points[lo]
    let b = points[(lo + 1) % points.count]
    let segment = (lo + 1 < points.count ? cumulative[lo + 1] : length) - cumulative[lo]
    let t = segment > 1e-9 ? (s - cumulative[lo]) / segment : 0
    return (
      StagePoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t),
      atan2(b.y - a.y, b.x - a.x)
    )
  }
}

public struct MazeLayout: Equatable, Sendable {
  /// One per kept ring, top to bottom.
  public var corridors: [MazeCorridor]
  /// Index into the `rings` handed to `solve` of each corridor (rings may be reordered/dropped).
  public var source: [Int]
  /// Points between pellets, the same in every corridor (nominal; a corridor's own `spacing`
  /// differs by the rounding of its fold).
  public var spacing: Double
  /// Vertical distance between the rows of a serpentine.
  public var rowGap: Double
  /// How wide a corridor is (between its two walls' inner edges).
  public var corridorWidth: Double
  /// The playfield the layout was solved for.
  public var area: StageRect
  /// Rings left out because even the tightest layout did not hold them.
  public var hidden: Int

  public static let empty = MazeLayout(
    corridors: [], source: [], spacing: 0, rowGap: 0, corridorWidth: 0,
    area: StageRect(x: 0, y: 0, w: 0, h: 0), hidden: 0)

  /// Rows a ring of `size` nodes folds into at pellet spacing `d`, row gap `g` and a widest row
  /// of `rowMax` (even, at least 2).
  public static func rows(size: Int, spacing d: Double, rowGap g: Double, rowMax: Double) -> Int {
    var r = 2
    while r < 64 {
      let row = (Double(size) * d - fixedLength(rows: r, rowGap: g)) / Double(r)
      if row <= rowMax { return r }
      r += 2
    }
    return r
  }

  /// The length of a serpentine's path that is not its straight rows: the U-turns, the return
  /// corridor and its two rounded corners.
  static func fixedLength(rows r: Int, rowGap g: Double) -> Double {
    let m = returnOffset(g)
    let rc = cornerRadius(g)
    return Double(r - 1) * Double.pi * g / 2 + 2 * (m - rc) + Double.pi * rc + Double(r - 1) * g
      - 2 * rc
  }

  static func returnOffset(_ g: Double) -> Double { 1.5 * g }
  static func cornerRadius(_ g: Double) -> Double { 0.5 * g }

  /// A serpentine of `rows` rows of `rowLen`, row gap `g`, whose first row starts at `origin`.
  public static func corridor(
    id: String, size: Int, rows: Int, rowLen: Double, rowGap g: Double, origin: StagePoint
  ) -> MazeCorridor {
    let xL = origin.x
    let xR = origin.x + rowLen
    let y0 = origin.y
    var pts: [StagePoint] = [StagePoint(x: xL, y: y0)]
    let arcSteps = 10
    func uturn(right: Bool, cy: Double) {
      let r = g / 2
      for k in 1...arcSteps {
        let th = -Double.pi / 2 + Double.pi * Double(k) / Double(arcSteps)
        let x = right ? xR + r * cos(th) : xL - r * cos(th)
        pts.append(StagePoint(x: x, y: cy + r * sin(th)))
      }
    }
    for i in 0..<rows {
      let y = y0 + Double(i) * g
      let rightward = i % 2 == 0
      pts.append(StagePoint(x: rightward ? xR : xL, y: y))
      if i < rows - 1 { uturn(right: rightward, cy: y + g / 2) }
    }
    // the return corridor, left of the left U-turns
    let m = returnOffset(g)
    let rc = cornerRadius(g)
    let yb = y0 + Double(rows - 1) * g
    pts.append(StagePoint(x: xL - m + rc, y: yb))
    for k in 1...arcSteps {  // heading left, turn up
      let th = Double.pi / 2 + Double.pi / 2 * Double(k) / Double(arcSteps)
      pts.append(StagePoint(x: xL - m + rc + rc * cos(th), y: yb - rc + rc * sin(th)))
    }
    pts.append(StagePoint(x: xL - m, y: y0 + rc))
    for k in 1...arcSteps {  // heading up, turn right
      let th = Double.pi + Double.pi / 2 * Double(k) / Double(arcSteps)
      pts.append(StagePoint(x: xL - m + rc + rc * cos(th), y: y0 + rc + rc * sin(th)))
    }
    // the last point is (xL - m + rc, y0): the closing segment runs to the first point.

    var cum: [Double] = [0]
    cum.reserveCapacity(pts.count)
    for i in 1..<pts.count {
      cum.append(cum[i - 1] + hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y))
    }
    let last = pts[pts.count - 1]
    let total = cum[pts.count - 1] + hypot(pts[0].x - last.x, pts[0].y - last.y)

    var c = MazeCorridor(
      id: id, size: size, rows: rows, points: pts, cumulative: cum, length: total, nodes: [],
      bounds: StageRect(
        x: xL - m, y: y0, w: rowLen + m + g / 2, h: Double(rows - 1) * g))
    c.nodes = (0..<size).map { c.at(node: Double($0)).point }
    return c
  }

  /// Lay `rings` out in `area`. `unit` scales the design numbers (1 at the 1100 × 760 window).
  public static func solve(rings: [MazeRingSpec], area: StageRect, unit: Double = 1) -> MazeLayout {
    let u = max(0.3, unit)
    let usable = rings.enumerated().filter { $0.element.size >= 2 }
    guard !usable.isEmpty, area.w > 40, area.h > 40 else {
      var e = MazeLayout.empty
      e.area = area
      return e
    }
    // keep the most important rings first when something has to go
    var kept = usable.sorted {
      $0.element.importance != $1.element.importance
        ? $0.element.importance < $1.element.importance : $0.offset < $1.offset
    }
    var hidden = 0
    let dMax = 40 * u
    let dMin = 3.2 * u

    struct Plan {
      var d: Double
      var g: Double
      var rows: [Int]
      var height: Double
    }
    func plan(_ list: [(offset: Int, element: MazeRingSpec)], d: Double, g: Double) -> Plan {
      let rowMax = max(g, area.w - (g / 2 + returnOffset(g) + 2 * g))
      let counts = list.map {
        MazeLayout.rows(size: $0.element.size, spacing: d, rowGap: g, rowMax: rowMax)
      }
      var h = 0.0
      for r in counts { h += Double(r) * g }
      h += Double(max(0, list.count - 1)) * 0.8 * g
      return Plan(d: d, g: g, rows: counts, height: h)
    }
    func gap(for d: Double) -> Double { min(30 * u, max(13 * u, d * 1.1)) }

    var chosen: Plan?
    while chosen == nil {
      var d = dMax
      while d >= dMin - 1e-9 {
        let p = plan(kept, d: d, g: gap(for: d))
        if p.height <= area.h {
          chosen = p
          break
        }
        d *= 0.93
      }
      if chosen == nil {
        // tighten the corridors at the floor spacing before giving rings up
        var g = gap(for: dMin)
        while g > 8 * u {
          g *= 0.94
          let p = plan(kept, d: dMin, g: g)
          if p.height <= area.h {
            chosen = p
            break
          }
        }
      }
      if chosen == nil {
        if kept.count == 1 {
          chosen = plan(kept, d: dMin, g: 8 * u)
        } else {
          kept.removeLast()
          hidden += 1
        }
      }
    }
    let p = chosen!

    // top to bottom by register; ties keep the caller's order
    let order = kept.indices.sorted {
      kept[$0].element.rank != kept[$1].element.rank
        ? kept[$0].element.rank < kept[$1].element.rank : kept[$0].offset < kept[$1].offset
    }
    let slack = max(0, area.h - p.height)
    let extra = min(2.5 * p.g, slack / Double(kept.count + 1))
    let used = p.height + extra * Double(max(0, kept.count - 1))
    var y = area.y + max(0, (area.h - used) / 2) + p.g / 2
    var corridors: [MazeCorridor] = []
    var source: [Int] = []
    let m = returnOffset(p.g)
    for k in order {
      let spec = kept[k].element
      let r = p.rows[k]
      let rowLen = max(
        3 * p.g, (Double(spec.size) * p.d - fixedLength(rows: r, rowGap: p.g)) / Double(r))
      let width = rowLen + m + p.g / 2
      let xL = area.x + (area.w - width) / 2 + m
      corridors.append(
        corridor(
          id: spec.id, size: spec.size, rows: r, rowLen: rowLen, rowGap: p.g,
          origin: StagePoint(x: xL, y: y)))
      source.append(kept[k].offset)
      y += Double(r) * p.g + 0.8 * p.g + extra
    }
    return MazeLayout(
      corridors: corridors, source: source, spacing: p.d, rowGap: p.g,
      corridorWidth: 0.56 * p.g, area: area, hidden: hidden)
  }
}
