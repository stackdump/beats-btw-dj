import Foundation

// MazeFont: the arcade's 5 × 7 pixel font, as data. The "Maze" visualizer draws its HUD with it
// (a filled square per lit cell), so the text is pixel-exact at any size and needs no font file.
// Pure values; `StageMazeFontTests` check that every glyph the HUD uses exists and is 5 × 7.

/// One lit cell of a text: `col` counts from the text's left edge (6 per character: 5 wide and a
/// 1-cell gap), `row` 0...6 from the top.
public struct MazeCell: Equatable, Sendable {
  public var col: Int
  public var row: Int
}

public enum MazeFont {
  public static let glyphWidth = 5
  public static let glyphHeight = 7
  /// Cells from one character's left edge to the next's.
  public static let advance = 6

  /// Columns a text spans (no trailing gap).
  public static func width(_ text: String) -> Int {
    let n = text.count
    return n == 0 ? 0 : n * advance - 1
  }

  /// Upper-case, with the few symbols the font lacks mapped to ones it has; anything else is
  /// dropped.
  public static func sanitize(_ text: String) -> String {
    var out = ""
    for ch in text.uppercased() {
      switch ch {
      case "→", "➜", "⇒": out.append(">")
      case "·", "•", "–", "—", "_": out.append("-")
      case "±": out.append("+")
      default:
        if glyphs[ch] != nil { out.append(ch) }
      }
    }
    return out
  }

  /// The lit cells of `text` (already sanitised or not: unknown characters are skipped but still
  /// take their slot as blanks, so a caller that measured with `width` stays aligned).
  public static func cells(_ text: String) -> [MazeCell] {
    var out: [MazeCell] = []
    out.reserveCapacity(text.count * 14)
    for (i, ch) in text.enumerated() {
      guard let rows = glyphs[ch] else { continue }
      for (r, bits) in rows.enumerated() {
        for c in 0..<glyphWidth where bits & (1 << (glyphWidth - 1 - c)) != 0 {
          out.append(MazeCell(col: i * advance + c, row: r))
        }
      }
    }
    return out
  }

  /// The glyph rows, 5 bits each (bit 4 = the leftmost cell).
  static let glyphs: [Character: [UInt8]] = {
    var table: [Character: [UInt8]] = [:]
    for (ch, art) in source {
      let rows = art.split(separator: "|").map { row -> UInt8 in
        var bits: UInt8 = 0
        for c in row { bits = bits << 1 | (c == "#" ? 1 : 0) }
        return bits
      }
      table[ch] = rows
    }
    table[" "] = [UInt8](repeating: 0, count: 7)
    return table
  }()

  // 7 rows of 5 cells, `#` lit.
  private static let source: [Character: String] = [
    "A": ".###.|#...#|#...#|#####|#...#|#...#|#...#",
    "B": "####.|#...#|#...#|####.|#...#|#...#|####.",
    "C": ".###.|#...#|#....|#....|#....|#...#|.###.",
    "D": "####.|#...#|#...#|#...#|#...#|#...#|####.",
    "E": "#####|#....|#....|####.|#....|#....|#####",
    "F": "#####|#....|#....|####.|#....|#....|#....",
    "G": ".###.|#...#|#....|#.###|#...#|#...#|.###.",
    "H": "#...#|#...#|#...#|#####|#...#|#...#|#...#",
    "I": ".###.|..#..|..#..|..#..|..#..|..#..|.###.",
    "J": "..###|...#.|...#.|...#.|...#.|#..#.|.##..",
    "K": "#...#|#..#.|#.#..|##...|#.#..|#..#.|#...#",
    "L": "#....|#....|#....|#....|#....|#....|#####",
    "M": "#...#|##.##|#.#.#|#.#.#|#...#|#...#|#...#",
    "N": "#...#|##..#|#.#.#|#..##|#...#|#...#|#...#",
    "O": ".###.|#...#|#...#|#...#|#...#|#...#|.###.",
    "P": "####.|#...#|#...#|####.|#....|#....|#....",
    "Q": ".###.|#...#|#...#|#...#|#.#.#|#..#.|.##.#",
    "R": "####.|#...#|#...#|####.|#.#..|#..#.|#...#",
    "S": ".####|#....|#....|.###.|....#|....#|####.",
    "T": "#####|..#..|..#..|..#..|..#..|..#..|..#..",
    "U": "#...#|#...#|#...#|#...#|#...#|#...#|.###.",
    "V": "#...#|#...#|#...#|#...#|#...#|.#.#.|..#..",
    "W": "#...#|#...#|#...#|#.#.#|#.#.#|##.##|#...#",
    "X": "#...#|#...#|.#.#.|..#..|.#.#.|#...#|#...#",
    "Y": "#...#|#...#|.#.#.|..#..|..#..|..#..|..#..",
    "Z": "#####|....#|...#.|..#..|.#...|#....|#####",
    "0": ".###.|#...#|#..##|#.#.#|##..#|#...#|.###.",
    "1": "..#..|.##..|..#..|..#..|..#..|..#..|.###.",
    "2": ".###.|#...#|....#|...#.|..#..|.#...|#####",
    "3": "####.|....#|....#|.###.|....#|....#|####.",
    "4": "...#.|..##.|.#.#.|#..#.|#####|...#.|...#.",
    "5": "#####|#....|####.|....#|....#|#...#|.###.",
    "6": ".###.|#....|#....|####.|#...#|#...#|.###.",
    "7": "#####|....#|...#.|..#..|.#...|.#...|.#...",
    "8": ".###.|#...#|#...#|.###.|#...#|#...#|.###.",
    "9": ".###.|#...#|#...#|.####|....#|....#|.###.",
    "!": "..#..|..#..|..#..|..#..|..#..|.....|..#..",
    "-": ".....|.....|.....|#####|.....|.....|.....",
    "+": ".....|..#..|..#..|#####|..#..|..#..|.....",
    ":": ".....|..#..|.....|.....|..#..|.....|.....",
    ".": ".....|.....|.....|.....|.....|.##..|.##..",
    "/": "....#|...#.|...#.|..#..|.#...|.#...|#....",
    ">": "#....|.#...|..#..|...#.|..#..|.#...|#....",
    "?": ".###.|#...#|....#|...#.|..#..|.....|..#..",
    "'": "..#..|..#..|.#...|.....|.....|.....|.....",
    "=": ".....|.....|#####|.....|#####|.....|.....",
  ]
}
