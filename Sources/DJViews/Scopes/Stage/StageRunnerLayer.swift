import DJCore
import SwiftUI

// The "Runner" solo visualizer, drawn (the model is `StageRunnerModel`, the level
// `RunnerLevel`; read their headers). A 16-bit platformer in VIRTUAL pixels: the scene is about
// 275 x 190 of them, scaled up by a whole number of points per pixel, every rectangle filled
// without antialiasing, so the picture is chunky squares at any window size. No image assets:
// the hero, the bug, the blocks, the font and the scenery are drawn from small pixel maps and
// rectangles here. Original art (a DJ with headphones), not a game's characters.
//
// A pure function of the scene: nothing here reads the clock or the model.

struct StageRunnerLayer: View {
  let context: StageContext
  let model: StageRunnerModel

  var body: some View {
    let showing = context.visualizer == .runner
    let scene = model.scene
    StageCanvas { gc, size in
      guard showing, scene.vw > 0 else { return }
      StageRunnerPainter.draw(&gc, scene: scene, size: size)
    }
    .allowsHitTesting(false)
  }
}

// MARK: - the pen

/// Fills rectangles in virtual pixels, never antialiased.
struct RunnerPen {
  let gc: GraphicsContext
  var alpha = 1.0

  func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: ScopeColor) {
    guard w > 0, h > 0 else { return }
    var col = c
    col.a *= alpha
    gc.fill(
      Path(CGRect(x: x, y: y, width: w, height: h)), with: .color(col.color),
      style: FillStyle(antialiased: false))
  }

  func path(_ p: Path, _ c: ScopeColor) {
    var col = c
    col.a *= alpha
    gc.fill(p, with: .color(col.color), style: FillStyle(antialiased: false))
  }

  /// A filled disc of radius `r`, row by row.
  func disc(_ cx: Double, _ cy: Double, _ r: Double, _ c: ScopeColor) {
    var p = Path()
    var dy = -r
    while dy <= r {
      let w = (r * r - dy * dy).squareRoot()
      p.addRect(CGRect(x: cx - w, y: cy + dy, width: 2 * w, height: 1))
      dy += 1
    }
    path(p, c)
  }

  /// A pixel map: one character per pixel, `.` clear; `palette` maps characters to colours.
  func map(
    _ rows: [String], _ palette: [Character: ScopeColor], x: Double, y: Double, flip: Bool = false
  ) {
    var paths: [Character: Path] = [:]
    for (j, row) in rows.enumerated() {
      let chars = Array(row)
      var i = 0
      while i < chars.count {
        let ch = chars[i]
        var k = i
        while k + 1 < chars.count && chars[k + 1] == ch { k += 1 }
        if ch != "." {
          let w = Double(k - i + 1)
          let px = flip ? x + Double(chars.count - 1 - k) : x + Double(i)
          paths[ch, default: Path()].addRect(CGRect(x: px, y: y + Double(j), width: w, height: 1))
        }
        i = k + 1
      }
    }
    for (ch, p) in paths {
      if let c = palette[ch] { path(p, c) }
    }
  }
}

// MARK: - a pixel font (3 x 5)

enum RunnerFont {
  static let glyphs: [Character: [UInt8]] = [
    "A": [2, 5, 7, 5, 5], "B": [6, 5, 6, 5, 6], "C": [3, 4, 4, 4, 3], "D": [6, 5, 5, 5, 6],
    "E": [7, 4, 6, 4, 7], "F": [7, 4, 6, 4, 4], "G": [3, 4, 5, 5, 3], "H": [5, 5, 7, 5, 5],
    "I": [7, 2, 2, 2, 7], "J": [1, 1, 1, 5, 2], "K": [5, 5, 6, 5, 5], "L": [4, 4, 4, 4, 7],
    "M": [5, 7, 7, 5, 5], "N": [6, 5, 5, 5, 5], "O": [2, 5, 5, 5, 2], "P": [6, 5, 6, 4, 4],
    "Q": [2, 5, 5, 6, 3], "R": [6, 5, 6, 5, 5], "S": [3, 4, 2, 1, 6], "T": [7, 2, 2, 2, 2],
    "U": [5, 5, 5, 5, 7], "V": [5, 5, 5, 5, 2], "W": [5, 5, 7, 7, 5], "X": [5, 5, 2, 5, 5],
    "Y": [5, 5, 2, 2, 2], "Z": [7, 1, 2, 4, 7],
    "0": [7, 5, 5, 5, 7], "1": [2, 6, 2, 2, 7], "2": [6, 1, 2, 4, 7], "3": [6, 1, 2, 1, 6],
    "4": [5, 5, 7, 1, 1], "5": [7, 4, 6, 1, 6], "6": [3, 4, 7, 5, 7], "7": [7, 1, 2, 2, 2],
    "8": [7, 5, 7, 5, 7], "9": [7, 5, 7, 1, 6],
    "-": [0, 0, 7, 0, 0], ":": [0, 2, 0, 2, 0], ".": [0, 0, 0, 0, 2], "!": [2, 2, 2, 0, 2],
    "?": [6, 1, 2, 0, 2], "+": [0, 2, 7, 2, 0], "/": [1, 1, 2, 4, 4], "x": [0, 5, 2, 5, 0],
    "*": [5, 2, 7, 2, 5], " ": [0, 0, 0, 0, 0],
  ]

  /// Width of `text` in virtual pixels at pixel size `px` (a space between glyphs).
  static func width(_ text: String, px: Double) -> Double {
    Double(max(0, text.count)) * 4 * px - px
  }

  static func draw(
    _ pen: RunnerPen, _ text: String, x: Double, y: Double, px: Double, color: ScopeColor,
    shadow: ScopeColor? = ScopeColor(r: 0, g: 0, b: 0, a: 0.55)
  ) {
    if let shadow { drawRaw(pen, text, x: x + px, y: y + px, px: px, color: shadow) }
    drawRaw(pen, text, x: x, y: y, px: px, color: color)
  }

  private static func drawRaw(
    _ pen: RunnerPen, _ text: String, x: Double, y: Double, px: Double, color: ScopeColor
  ) {
    var p = Path()
    var cx = x
    for ch in text.uppercased() {
      if let g = glyphs[ch] ?? glyphs[Character(ch.lowercased())] {
        for (row, bits) in g.enumerated() {
          var col = 0
          while col < 3 {
            if bits & (4 >> UInt8(col)) != 0 {
              var run = 1
              while col + run < 3 && bits & (4 >> UInt8(col + run)) != 0 { run += 1 }
              p.addRect(
                CGRect(
                  x: cx + Double(col) * px, y: y + Double(row) * px, width: Double(run) * px,
                  height: px))
              col += run
            } else {
              col += 1
            }
          }
        }
      }
      cx += 4 * px
    }
    pen.path(p, color)
  }
}

// MARK: - the sprites

enum RunnerArt {
  static func c(_ r: Int, _ g: Int, _ b: Int) -> ScopeColor { ScopeColor(r8: r, g8: g, b8: b) }

  static let outline = c(28, 18, 50)

  // The hero: a DJ with headphones. 12 x 15.
  static let heroPalette: [Character: ScopeColor] = [
    "o": outline, "k": c(96, 52, 36), "s": c(255, 208, 162), "e": outline, "w": c(255, 255, 255),
    "m": c(255, 62, 142), "M": c(188, 30, 100), "y": c(255, 212, 66), "Y": c(212, 158, 32),
    "b": c(52, 78, 184), "B": c(32, 50, 130), "r": c(244, 72, 72), "c": c(70, 234, 255),
  ]

  static let head = [
    "...oooooo...",
    "..okkkkkko..",
    ".omkkkkkkmo.",
    ".omssssssmo.",
    ".omsseessmo.",
    ".omssssssmo.",
    "..osssssso..",
  ]
  static let runA = head + [
    "..ccyyyyyo..",
    ".oyyyyyyyyo.",
    ".sYyyyyyyYs.",
    "..oyyyyyyo..",
    "...obbbbo...",
    "..obb..bbo..",
    ".obb....bbo.",
    ".orr....rro.",
  ]
  static let runB = head + [
    "..ccyyyyyo..",
    ".oyyyyyyyyo.",
    ".sYyyyyyyYs.",
    "..oyyyyyyo..",
    "...obbbbo...",
    "...obBBbo...",
    "...obBBbo...",
    "...orrrro...",
  ]
  static let runC = head + [
    "..ccyyyyyo..",
    ".oyyyyyyyyo.",
    ".sYyyyyyyYs.",
    "..oyyyyyyo..",
    "...obbbbo...",
    "..obb.obbo..",
    "..obo..obbo.",
    "..orr...orro",
  ]
  static let jump = head + [
    "s.ccyyyyyo.s",
    "sYyyyyyyyyYs",
    ".oyyyyyyyyo.",
    "..oyyyyyyo..",
    "...obbbbo...",
    "..obbbbbbo..",
    "..orrbbrro..",
  ]
  static let squash = head + [
    "..ccyyyyyo..",
    ".sYyyyyyyYs.",
    "...obbbbo...",
    "..obbbbbbo..",
    ".orrrooorrro",
  ]
  static let cheer = head + [
    "s.ccyyyyyo.s",
    "sYyyyyyyyyYs",
    "sYyyyyyyyyYs",
    "..oyyyyyyo..",
    "...obbbbo...",
    "..obb..bbo..",
    "..orr..rro..",
  ]

  // The bug (a clap): 12 x 10.
  static let bugPalette: [Character: ScopeColor] = [
    "o": outline, "p": c(170, 74, 220), "P": c(120, 44, 168), "w": c(255, 255, 255), "e": outline,
    "y": c(255, 200, 60),
  ]
  static let bugA = [
    "....oooo....",
    "..oopppppoo.",
    ".oppppppppo.",
    ".opweppweppo",
    ".opwepp.eppo",
    "oppppppppppo",
    "oppPPPPPPppo",
    ".oppppppppo.",
    "..yyo..oyy..",
    ".yyyo..oyyy.",
  ]
  static let bugB = [
    "....oooo....",
    "..oopppppoo.",
    ".oppppppppo.",
    ".opweppweppo",
    ".opwepp.eppo",
    "oppppppppppo",
    "oppPPPPPPppo",
    ".oppppppppo.",
    "...yyoyyo...",
    "..yyyoyyyo..",
  ]

  static let star = [
    ".....y.....",
    ".....y.....",
    "....yyy....",
    "yyyyyyyyyyy",
    ".yyyyyyyyy.",
    "..yyyyyyy..",
    "..yyyyyyy..",
    ".yyyy.yyyy.",
    ".yyy...yyy.",
    ".yy.....yy.",
    "y.........y",
  ]
  static let starPalette: [Character: ScopeColor] = ["y": c(255, 226, 70)]

  static let castle = [
    "g.g.g..g.g..g.g.g",
    "ggggg..ggg..ggggg",
    "ggggggggggggggggg",
    "gggwgggggggggwggg",
    "ggggggggggggggggg",
    "ggggggdddddggggggg",
  ]

  static let sign = [
    ".wwwwwwwwwwwwww.",
    "wbbbbbbbbbbbbbbw",
    "wbbbbbbbbbbbbbbw",
    ".wwwwwwwwwwwwww.",
    ".......bb.......",
    ".......bb.......",
  ]

  /// A zone's tint for the ghost.
  static let ghostPalette: [Character: ScopeColor] = {
    var p = heroPalette
    for (k, v) in p {
      let g = (v.r + v.g + v.b) / 3
      p[k] = ScopeColor(r: g * 0.45 + 0.15, g: g * 0.7 + 0.2, b: g * 0.5 + 0.55)
    }
    p["o"] = ScopeColor(r: 0.1, g: 0.15, b: 0.35)
    return p
  }()
}

// MARK: - the painter

enum StageRunnerPainter {
  static func draw(_ gc: inout GraphicsContext, scene s: RunnerScene, size: CGSize) {
    var g = gc
    g.clip(to: Path(CGRect(origin: .zero, size: size)))
    g.scaleBy(x: s.scale, y: s.scale)
    var world = g
    world.translateBy(x: s.shakeX, y: s.shakeY)
    let pen = RunnerPen(gc: world)

    sky(pen, s)
    scenery(pen, s)
    ground(pen, s)
    loop(pen, s)
    for sp in s.behind { sprite(pen, sp, s) }
    ghost(pen, s)
    hero(pen, s)
    for sp in s.ahead { sprite(pen, sp, s) }
    foreground(pen, s)

    let hud = RunnerPen(gc: g)
    if s.flash > 0.01 {
      hud.rect(-8, -8, s.vw + 16, s.vh + 16, ScopeColor(r: 1, g: 1, b: 1, a: s.flash))
    }
    overlay(hud, s)
  }

  // MARK: sky and scenery

  static func skyBands(
    _ pen: RunnerPen, _ s: RunnerScene, top: ScopeColor, bottom: ScopeColor, to y1: Double
  ) {
    let band = 6.0
    let n = max(1, Int((y1 / band).rounded(.up)))
    for i in 0..<n {
      let t = n > 1 ? Double(i) / Double(n - 1) : 0
      pen.rect(-8, Double(i) * band - 4, s.vw + 16, band + 1, ScopeColor.mix(top, bottom, t * t * 0.5 + t * 0.5))
    }
  }

  static func sky(_ pen: RunnerPen, _ s: RunnerScene) {
    let p = s.palette
    skyBands(pen, s, top: p.skyTop, bottom: p.skyBottom, to: s.baseY + 2)
    pen.rect(-8, s.baseY, s.vw + 16, s.vh - s.baseY + 8, p.skyBottom)
    // each zone's sky furniture, the old one fading out as the new one comes in
    if s.zoneBlend < 1 { skyDecor(pen, s, zone: s.zoneFrom, alpha: 1 - s.zoneBlend) }
    skyDecor(pen, s, zone: s.zoneTo, alpha: s.zoneBlend)
  }

  static func hash(_ s: RunnerScene, _ a: Int, _ b: Int) -> Double { RunnerNoise.hash(s.seed, a, b) }

  static func skyDecor(_ pen: RunnerPen, _ s: RunnerScene, zone: RunnerZone, alpha: Double) {
    var pen = pen
    pen.alpha = alpha
    let cam = s.camX
    switch zone {
    case .dawn, .dusk:
      let sunY = s.baseY - 28 - (zone == .dawn ? 8 : 0)
      let sx = (s.vw * 0.72).rounded()
      let col = zone == .dawn ? RunnerArt.c(255, 236, 170) : RunnerArt.c(255, 170, 90)
      pen.disc(sx, sunY, 22, col.withAlpha(0.25))
      pen.disc(sx, sunY, 15, col)
      if zone == .dusk { stars(pen, s, count: 26, limit: s.baseY * 0.5) }
      clouds(pen, s, factor: 0.08, color: zone == .dawn ? RunnerArt.c(255, 214, 200) : RunnerArt.c(255, 180, 150), rows: 1)
    case .meadow:
      clouds(pen, s, factor: 0.08, color: RunnerArt.c(255, 255, 255), rows: 2)
    case .sky:
      clouds(pen, s, factor: 0.05, color: RunnerArt.c(255, 255, 255), rows: 3)
      clouds(pen, s, factor: 0.18, color: RunnerArt.c(238, 246, 255), rows: 2)
    case .storm:
      clouds(pen, s, factor: 0.07, color: RunnerArt.c(44, 36, 70), rows: 3, big: true)
      clouds(pen, s, factor: 0.14, color: RunnerArt.c(70, 52, 92), rows: 2, big: true)
    case .castle:
      stars(pen, s, count: 22, limit: s.baseY * 0.45)
      pen.disc((s.vw * 0.7).rounded(), 52, 26, RunnerArt.c(255, 90, 70).withAlpha(0.22))
      pen.disc((s.vw * 0.7).rounded(), 52, 20, RunnerArt.c(255, 120, 90))
      pen.disc((s.vw * 0.7).rounded() - 6, 46, 4, RunnerArt.c(230, 90, 70))
      pen.disc((s.vw * 0.7).rounded() + 7, 58, 3, RunnerArt.c(230, 90, 70))
      towers(pen, s)
    case .underwater:
      rays(pen, s)
      fish(pen, s)
    }
    _ = cam
  }

  static func stars(_ pen: RunnerPen, _ s: RunnerScene, count: Int, limit: Double) {
    for i in 0..<count {
      let x = (hash(s, 500, i) * s.vw).rounded()
      let y = (hash(s, 501, i) * limit).rounded()
      let tw = (Int(s.step * 0.5) + i) % 7
      pen.rect(x, y, tw == 0 ? 1 : 2, tw == 0 ? 1 : 2, RunnerArt.c(255, 255, 230).withAlpha(tw == 0 ? 0.4 : 0.9))
    }
  }

  static func cloudShape(_ pen: RunnerPen, x: Double, y: Double, k: Double, color: ScopeColor) {
    let rows: [(Double, Double)] = [(6, 10), (3, 16), (0, 22), (0, 22), (2, 18)]
    for (i, r) in rows.enumerated() {
      pen.rect(x + r.0 * k, y + Double(i) * 3 * k, r.1 * k, 3 * k, color)
    }
  }

  static func clouds(
    _ pen: RunnerPen, _ s: RunnerScene, factor: Double, color: ScopeColor, rows: Int,
    big: Bool = false
  ) {
    let cell = 118.0
    let scroll = (s.camX * factor + s.push * 0.15)
    let first = Int(((scroll - 40) / cell).rounded(.down))
    let last = Int(((scroll + s.vw + 40) / cell).rounded(.up))
    for c in first...last {
      for r in 0..<rows {
        let h1 = hash(s, 520 + r, c)
        let h2 = hash(s, 540 + r, c)
        if h1 < 0.3 { continue }
        let x = (Double(c) * cell + h1 * 70 - scroll).rounded()
        let y = (8 + Double(r) * 24 + h2 * 26).rounded()
        cloudShape(pen, x: x, y: y, k: big ? 2 : (h2 > 0.55 ? 1.5 : 1), color: color)
      }
    }
  }

  static func rays(_ pen: RunnerPen, _ s: RunnerScene) {
    for i in 0..<5 {
      let x0 = Double(i) * 74 - 10 - (s.camX * 0.04).truncatingRemainder(dividingBy: 74) + 14 * sin(s.step * 0.04 + Double(i))
      var p = Path()
      p.move(to: CGPoint(x: x0, y: 0))
      p.addLine(to: CGPoint(x: x0 + 18, y: 0))
      p.addLine(to: CGPoint(x: x0 + 62, y: s.baseY))
      p.addLine(to: CGPoint(x: x0 + 36, y: s.baseY))
      p.closeSubpath()
      pen.path(p, ScopeColor(r: 0.7, g: 0.95, b: 1, a: 0.07))
    }
  }

  static func fish(_ pen: RunnerPen, _ s: RunnerScene) {
    for i in 0..<6 {
      let span = s.vw + 80
      let x = (hash(s, 560, i) * span * 3 - s.camX * (0.16 + 0.02 * Double(i % 3)) - s.step * 0.6)
        .truncatingRemainder(dividingBy: span)
      let sx = (x < 0 ? x + span : x) - 40
      let y = 24 + hash(s, 561, i) * (s.baseY - 70)
      let col = RunnerArt.c(255, 170 + Int(hash(s, 562, i) * 60), 80)
      pen.rect(sx, y, 7, 4, col)
      pen.rect(sx + 7, y + 1, 2, 2, col)
      pen.rect(sx - 2, y - 1, 2, 6, col.withAlpha(0.7))
      pen.rect(sx + 5, y + 1, 1, 1, RunnerArt.outline)
    }
  }

  static func towers(_ pen: RunnerPen, _ s: RunnerScene) {
    let cell = 52.0
    let scroll = s.camX * 0.1 + s.push * 0.3
    let first = Int(((scroll - 20) / cell).rounded(.down))
    let last = Int(((scroll + s.vw + 40) / cell).rounded(.up))
    for c in first...last {
      let h = 34 + hash(s, 570, c) * 54
      let w = 20 + (hash(s, 571, c) * 3).rounded(.down) * 4
      let x = (Double(c) * cell - scroll + 8).rounded()
      let y = (s.baseY - 10 - h).rounded()
      let col = s.palette.far
      pen.rect(x, y, w, h + 10, col)
      var cx = x
      while cx < x + w - 2 {
        pen.rect(cx, y - 4, 4, 4, col)
        cx += 8
      }
      if hash(s, 572, c) > 0.35 {
        let lit = (Int(s.step / 8) + c) % 5 != 0
        pen.rect(x + w / 2 - 1, y + 10, 3, 5, lit ? RunnerArt.c(255, 196, 70) : RunnerArt.c(120, 60, 60))
      }
    }
  }

  static func scenery(_ pen: RunnerPen, _ s: RunnerScene) {
    let p = s.palette
    let zone = s.zoneBlend < 0.5 ? s.zoneFrom : s.zoneTo
    let baseline = [s.baseY - 8, s.baseY - 3, s.baseY + 1]
    let colors = [p.far, p.mid, p.near]
    let push = [0.35, 0.7, 1.0]
    for l in 0..<3 {
      if zone == .sky && l == 2 { continue }
      let scroll = s.camX * RunnerBackdrop.scroll[l] + s.push * push[l] * 0.5 + s.kick * 0.0
      var path = Path()
      var x = -4.0
      while x < s.vw + 4 {
        let hgt = RunnerBackdrop.hill(layer: l, x: x + scroll, seed: s.seed).rounded()
        let bounce = l == 0 ? (s.kick * 1.4).rounded() : 0
        path.addRect(CGRect(x: x, y: baseline[l] - hgt - bounce, width: 4, height: hgt + bounce + 12))
        x += 4
      }
      pen.path(path, colors[l])
      if l == 2 { props(pen, s, scroll: scroll, zone: zone) }
    }
  }

  static func props(_ pen: RunnerPen, _ s: RunnerScene, scroll: Double, zone: RunnerZone) {
    let cell = 34.0
    let first = Int(((scroll - 20) / cell).rounded(.down))
    let last = Int(((scroll + s.vw + 20) / cell).rounded(.up))
    for c in first...last {
      let h = hash(s, 600, c)
      guard h > 0.38 else { continue }
      let x = (Double(c) * cell + h * 20 - scroll).rounded()
      let hh = RunnerBackdrop.hill(layer: 2, x: x + scroll, seed: s.seed).rounded()
      let y = s.baseY + 1 - hh
      switch zone {
      case .meadow, .dawn, .dusk, .storm:
        if h > 0.7 {
          // a pine
          let dark = s.palette.near.shaded(0.78)
          pen.rect(x + 3, y - 4, 2, 5, RunnerArt.c(90, 54, 40))
          pen.rect(x, y - 8, 8, 4, dark)
          pen.rect(x + 1, y - 12, 6, 4, dark)
          pen.rect(x + 2, y - 16, 4, 4, dark)
        } else {
          // a bush
          let col = s.palette.near.shaded(0.9)
          pen.rect(x + 2, y - 5, 10, 5, col)
          pen.rect(x, y - 3, 14, 3, col)
          pen.rect(x + 4, y - 7, 5, 2, col)
        }
      case .underwater:
        let col = h > 0.7 ? RunnerArt.c(255, 110, 140) : RunnerArt.c(60, 200, 150)
        let sway = (sin(s.step * 0.25 + h * 9) * 1.6).rounded()
        pen.rect(x + 3 + sway, y - 8, 2, 8, col)
        pen.rect(x + sway, y - 12, 2, 5, col)
        pen.rect(x + 6 + sway, y - 11, 2, 4, col)
      case .castle:
        pen.rect(x + 2, y - 14, 4, 14, s.palette.near.shaded(1.4))
        let flick = (Int(s.step) + c) % 3
        pen.rect(x + 2, y - 18, 4, 4, flick == 0 ? RunnerArt.c(255, 210, 80) : RunnerArt.c(255, 130, 40))
      case .sky:
        break
      }
    }
  }

  // MARK: ground

  static func ground(_ pen: RunnerPen, _ s: RunnerScene) {
    let p = s.palette
    let zone = s.zoneBlend < 0.5 ? s.zoneFrom : s.zoneTo
    let lavaZone = zone == .storm || zone == .castle
    // pits
    for col in s.columns where col.pit {
      pen.rect(col.x, s.baseY, RunnerLevel.tilePx, s.vh - s.baseY + 8, p.abyss)
      if lavaZone || zone == .underwater {
        let hot = zone == .underwater ? RunnerArt.c(60, 150, 220) : RunnerArt.c(255, 200, 60)
        let off = Double((Int(s.step * 2) + col.tile) % 3) * 2
        pen.rect(col.x + off, s.baseY + 2, 5, 2, hot)
        pen.rect(col.x + 8 + off / 2, s.baseY + 7, 4, 2, hot.shaded(0.85))
      }
    }
    for col in s.columns where !col.pit {
      groundColumn(pen, s, col, zone: zone)
    }
    // the lip's shade where the ground drops into a pit
    for (i, col) in s.columns.enumerated() where col.pit && i > 0 && !s.columns[i - 1].pit {
      let left = s.columns[i - 1]
      pen.rect(left.x + RunnerLevel.tilePx - 2, left.top + 4, 2, s.vh, p.dirtDark)
    }
  }

  static func groundColumn(_ pen: RunnerPen, _ s: RunnerScene, _ col: RunnerColumn, zone: RunnerZone) {
    let p = s.palette
    let w = RunnerLevel.tilePx
    let x = col.x
    let top = col.top
    let bottom = s.vh + 8
    switch zone {
    case .sky:
      pen.rect(x, top + 2, w, bottom - top, p.dirt)
      pen.rect(x, top, w, 3, p.grass)
      pen.rect(x + 2, top - 1, 5, 1, p.grass)
      pen.rect(x + 9, top - 1, 4, 1, p.grass)
      pen.rect(x, top + 3, w, 2, p.grassDark)
      var y = top + 9
      while y < bottom {
        let o = Double(Int(hash(s, 610 + Int(y), col.tile) * 9))
        pen.rect(x + o, y, 5, 1, p.dirtDark)
        y += 8
      }
    case .underwater:
      pen.rect(x, top, w, bottom - top, p.dirt)
      pen.rect(x, top, w, 3, p.grass)
      pen.rect(x, top + 3, w, 1, p.grassDark)
      var y = top + 8
      while y < bottom {
        let o = Double(Int(hash(s, 620 + Int(y), col.tile) * 10))
        pen.rect(x + o, y, 3, 2, p.dirtDark)
        y += 8
      }
      if hash(s, 630, col.tile) > 0.82 {
        pen.rect(x + 5, top - 3, 5, 3, RunnerArt.c(255, 150, 190))
        pen.rect(x + 6, top - 5, 3, 2, RunnerArt.c(255, 150, 190))
      }
    case .castle:
      pen.rect(x, top, w, bottom - top, p.dirt)
      pen.rect(x, top, w, 2, p.grass)
      pen.rect(x, top + 2, w, 1, p.grassDark)
      var y = top + 3
      var row = 0
      while y < bottom {
        pen.rect(x, y + 6, w, 1, p.dirtDark)
        let off = row % 2 == 0 ? 0.0 : 8.0
        pen.rect(x + off, y, 1, 7, p.dirtDark)
        pen.rect(x + off + 8, y, 1, 7, p.dirtDark)
        pen.rect(x + 1, y + 1, 6, 1, p.dirt.shaded(1.18))
        y += 7
        row += 1
      }
    default:
      pen.rect(x, top, w, bottom - top, p.dirt)
      pen.rect(x, top, w, 3, p.grass)
      pen.rect(x, top + 3, w, 1, p.grassDark)
      // tufts
      let t = Double(Int(hash(s, 640, col.tile) * 10))
      pen.rect(x + t, top - 1, 2, 1, p.grass)
      var y = top + 7
      while y < bottom {
        let o = Double(Int(hash(s, 650 + Int(y), col.tile) * 11))
        pen.rect(x + o, y, 3, 2, p.dirtDark)
        pen.rect(x + (o + 7).truncatingRemainder(dividingBy: 13), y + 5, 2, 2, p.dirt.shaded(1.15))
        y += 9
      }
    }
    // the step's wall catches the light on its left
    pen.rect(x, top, 1, bottom - top, ScopeColor(r: 1, g: 1, b: 1, a: 0.08))
  }

  static func loop(_ pen: RunnerPen, _ s: RunnerScene) {
    guard s.loopPath.count > 1 else { return }
    // a ribbon: dark edge, bright track
    for (k, c) in [(8.0, RunnerArt.c(40, 40, 80)), (6.0, RunnerArt.c(230, 232, 255)), (3.0, RunnerArt.c(120, 130, 230))] {
      var p = Path()
      for q in s.loopPath {
        p.addRect(CGRect(x: (q.x - k / 2).rounded(), y: (q.y - k / 2 + 2).rounded(), width: k, height: k))
      }
      pen.path(p, c)
    }
  }

  // MARK: sprites

  static func sprite(_ pen: RunnerPen, _ sp: RunnerSprite, _ s: RunnerScene) {
    let x = sp.x.rounded()
    let y = sp.y.rounded()
    switch sp.kind {
    case .qBlock: block(pen, x: x, y: y, size: sp.w, used: false, glow: sp.t)
    case .usedBlock: block(pen, x: x, y: y, size: sp.w, used: true, glow: sp.t)
    case .ledge: ledge(pen, x: x, y: y, w: sp.w.rounded(), passed: sp.n == 1, glow: sp.t, s)
    case .brick: brick(pen, x: x, y: y)
    case .chip:
      let c: ScopeColor =
        sp.n >= 20 ? RunnerArt.c(110, 108, 140) : (sp.n == 0 ? RunnerArt.c(204, 80, 44) : RunnerArt.c(150, 54, 30))
      pen.rect(x, y, 4, 4, c)
      pen.rect(x, y, 4, 1, c.shaded(1.25))
    case .pipe: pipe(pen, sp, s)
    case .coin: coin(pen, x: x, y: y, frame: sp.n, h: sp.h, color: .gold)
    case .bigCoin: coin(pen, x: x, y: y, frame: sp.n, h: sp.h, color: .red)
    case .gem:
      let big = sp.n == 1
      let col = big ? RunnerArt.c(110, 240, 255) : RunnerArt.c(180, 130, 255)
      if big {
        pen.rect(x + 2, y, 1, 1, col)
        pen.rect(x + 1, y + 1, 3, 1, col)
        pen.rect(x, y + 2, 5, 1, col)
        pen.rect(x + 1, y + 3, 3, 1, col)
        pen.rect(x + 2, y + 4, 1, 1, col)
        pen.rect(x + 2, y + 2, 1, 1, .white)
      } else {
        pen.rect(x + 2, y, 2, 1, col)
        pen.rect(x + 1, y + 1, 4, 2, col)
        pen.rect(x + 2, y + 3, 2, 1, col)
      }
    case .star: pen.map(RunnerArt.star, RunnerArt.starPalette, x: x, y: y)
    case .bug: pen.map(sp.n == 0 ? RunnerArt.bugA : RunnerArt.bugB, RunnerArt.bugPalette, x: x, y: y)
    case .bugFlat:
      pen.rect(x, y + 1, 12, 3, RunnerArt.c(170, 74, 220))
      pen.rect(x, y + 3, 12, 1, RunnerArt.outline)
      pen.rect(x + 3, y + 1, 2, 1, .white)
      pen.rect(x + 7, y + 1, 2, 1, .white)
    case .puff:
      var q = pen
      q.alpha = 1 - sp.t
      let r = 3 + sp.t * 6
      q.disc(x + 8, y + 4, r, RunnerArt.c(255, 255, 255))
    case .popup:
      var q = pen
      q.alpha = 1 - sp.t * sp.t
      RunnerFont.draw(q, "\(sp.n)", x: x, y: y, px: 1, color: RunnerArt.c(255, 240, 120))
    case .spark: spark(pen, x: x, y: y, t: sp.t, n: sp.n)
    case .dash: dash(pen, x: x, y: y, hit: sp.t > 0, s)
    case .gate: gate(pen, x: x, y: y, s)
    case .flag: flag(pen, x: x, y: y, raised: sp.t > 0, s)
    case .sign:
      pen.map(RunnerArt.sign, [
        "w": RunnerArt.c(255, 240, 200), "b": RunnerArt.c(120, 70, 40),
      ], x: x + 2, y: y)
      RunnerFont.draw(pen, "GO", x: x + 5, y: y + 4, px: 1, color: RunnerArt.c(255, 246, 220), shadow: RunnerArt.c(60, 30, 10))
    case .castle: castle(pen, x: x, y: y)
    }
  }

  static func block(
    _ pen: RunnerPen, x: Double, y: Double, size: Double, used: Bool, glow: Double
  ) {
    let body = used ? RunnerArt.c(150, 104, 66) : RunnerArt.c(255, 188, 40)
    let hi = used ? RunnerArt.c(190, 140, 96) : RunnerArt.c(255, 238, 150)
    let lo = used ? RunnerArt.c(100, 64, 40) : RunnerArt.c(190, 110, 20)
    pen.rect(x, y, size, size, RunnerArt.c(70, 36, 14))
    pen.rect(x + 1, y + 1, size - 2, size - 2, body)
    pen.rect(x + 1, y + 1, size - 2, 1, hi)
    pen.rect(x + 1, y + 1, 1, size - 2, hi)
    pen.rect(x + 1, y + size - 2, size - 2, 1, lo)
    pen.rect(x + size - 2, y + 1, 1, size - 2, lo)
    if size >= 16 {
      pen.rect(x + 2, y + 2, 1, 1, lo)
      pen.rect(x + size - 3, y + 2, 1, 1, lo)
      pen.rect(x + 2, y + size - 3, 1, 1, lo)
      pen.rect(x + size - 3, y + size - 3, 1, 1, lo)
      if !used {
        RunnerFont.draw(pen, "?", x: x + 6, y: y + 5, px: 1, color: RunnerArt.c(120, 56, 8), shadow: hi)
      }
    } else if !used {
      pen.rect(x + 3, y + 3, 2, 2, lo)
    }
    if glow > 0 {
      pen.rect(x + 1, y + 1, size - 2, size - 2, ScopeColor(r: 1, g: 1, b: 1, a: 0.6 * glow))
    }
  }

  static func ledge(
    _ pen: RunnerPen, x: Double, y: Double, w: Double, passed: Bool, glow: Double, _ s: RunnerScene
  ) {
    let top = passed ? RunnerArt.c(190, 170, 110) : RunnerArt.c(255, 226, 120)
    let body = passed ? RunnerArt.c(120, 84, 56) : RunnerArt.c(190, 112, 40)
    let line = passed ? RunnerArt.c(84, 54, 36) : RunnerArt.c(120, 64, 20)
    pen.rect(x, y, w, 6, RunnerArt.c(60, 30, 10))
    pen.rect(x + 1, y + 1, w - 2, 2, top)
    pen.rect(x + 1, y + 3, w - 2, 2, body)
    var bx = x + 5
    while bx < x + w - 2 {
      pen.rect(bx, y + 3, 1, 2, line)
      bx += 8
    }
    if glow > 0 {
      pen.rect(x + 1, y + 1, w - 2, 4, ScopeColor(r: 1, g: 1, b: 1, a: 0.55 * glow))
    }
  }

  static func brick(_ pen: RunnerPen, x: Double, y: Double) {
    let base = RunnerArt.c(204, 80, 44)
    let mortar = RunnerArt.c(110, 42, 28)
    pen.rect(x, y, 16, 16, mortar)
    pen.rect(x + 1, y + 1, 14, 4, base)
    pen.rect(x + 1, y + 6, 14, 4, base)
    pen.rect(x + 1, y + 11, 14, 4, base)
    pen.rect(x + 7, y, 1, 5, mortar)
    pen.rect(x + 3, y + 5, 1, 5, mortar)
    pen.rect(x + 11, y + 5, 1, 5, mortar)
    pen.rect(x + 7, y + 10, 1, 5, mortar)
    pen.rect(x + 1, y + 1, 14, 1, base.shaded(1.25))
    pen.rect(x + 1, y + 6, 14, 1, base.shaded(1.25))
    pen.rect(x + 1, y + 11, 14, 1, base.shaded(1.25))
  }

  static func pipe(_ pen: RunnerPen, _ sp: RunnerSprite, _ s: RunnerScene) {
    let x = sp.x.rounded()
    let y = sp.y.rounded()
    let warp = sp.n > 0
    var q = pen
    let dim = warp ? 1.0 : 0.88
    let body = RunnerArt.c(40, 172, 64).shaded(dim)
    let hi = RunnerArt.c(130, 236, 130).shaded(dim)
    let lo = RunnerArt.c(20, 108, 44).shaded(dim)
    let dark = RunnerArt.outline
    q.alpha = 1
    let rimH = 7.0
    let w = sp.w
    // shaft
    q.rect(x + 1, y + rimH, w - 2, sp.h - rimH, dark)
    q.rect(x + 2, y + rimH, w - 4, sp.h - rimH, body)
    q.rect(x + 3, y + rimH, 3, sp.h - rimH, hi)
    q.rect(x + w - 6, y + rimH, 3, sp.h - rimH, lo)
    // rim
    q.rect(x - 1, y, w + 2, rimH, dark)
    q.rect(x, y + 1, w, rimH - 2, body)
    q.rect(x + 1, y + 1, 3, rimH - 2, hi)
    q.rect(x + w - 4, y + 1, 3, rimH - 2, lo)
    if sp.t > 0 {
      q.rect(x, y + 1, w, rimH - 2, ScopeColor(r: 1, g: 1, b: 0.8, a: 0.55 * sp.t))
    }
    if warp {
      // the dark mouth and a ring of light
      q.rect(x + 2, y - 1, w - 4, 2, RunnerArt.c(10, 40, 24))
      q.rect(x + 3, y + 2, w - 6, 1, RunnerArt.c(255, 240, 120).withAlpha(0.8))
    }
  }

  enum CoinColor { case gold, red }

  static func coin(
    _ pen: RunnerPen, x: Double, y: Double, frame: Int, h: Double, color: CoinColor
  ) {
    let widths: [Double] = [6, 5, 2, 5]
    let w = widths[frame & 3]
    let body = color == .gold ? RunnerArt.c(255, 208, 50) : RunnerArt.c(255, 70, 100)
    let edge = color == .gold ? RunnerArt.c(190, 112, 16) : RunnerArt.c(150, 20, 60)
    let cx = x + 3
    pen.rect(cx - w / 2 - 1, y + 1, w + 2, h - 2, edge)
    pen.rect(cx - w / 2, y, w, h, edge)
    pen.rect(cx - w / 2 + 0.0, y + 1, w, h - 2, body)
    if w >= 5 { pen.rect(cx - w / 2 + 1, y + 2, 1, h - 5, body.shaded(1.3)) }
  }

  static func spark(_ pen: RunnerPen, x: Double, y: Double, t: Double, n: Int) {
    let cols = [
      RunnerArt.c(255, 230, 90), RunnerArt.c(110, 240, 255), RunnerArt.c(255, 110, 190),
      RunnerArt.c(255, 255, 255), RunnerArt.c(190, 140, 255),
    ]
    var q = pen
    q.alpha = max(0, 1 - t)
    let c = cols[n % cols.count]
    q.rect(x, y + 1, 3, 1, c)
    q.rect(x + 1, y, 1, 3, c)
  }

  static func dash(_ pen: RunnerPen, x: Double, y: Double, hit: Bool, _ s: RunnerScene) {
    let a = RunnerArt.c(255, 214, 30)
    let b = RunnerArt.c(255, 120, 20)
    pen.rect(x, y, 28, 3, RunnerArt.outline)
    var cx = x + 2
    var i = 0
    while cx < x + 24 {
      pen.rect(cx, y, 4, 3, i % 2 == 0 ? a : b)
      pen.rect(cx + 1, y - 1, 2, 1, a)
      cx += 5
      i += 1
    }
  }

  static func gate(_ pen: RunnerPen, x: Double, y: Double, _ s: RunnerScene) {
    let stone = RunnerArt.c(112, 110, 146)
    let mortar = RunnerArt.c(52, 50, 80)
    pen.rect(x, y, 24, 60, mortar)
    var row = 0
    var yy = y + 1
    while yy < y + 59 {
      pen.rect(x + 1, yy, 22, 6, stone)
      pen.rect(x + 1, yy, 22, 1, stone.shaded(1.2))
      pen.rect(x + (row % 2 == 0 ? 11 : 6), yy, 1, 6, mortar)
      yy += 7
      row += 1
    }
    // the boss: eyes, horns, teeth
    pen.rect(x + 3, y + 10, 18, 14, RunnerArt.c(60, 30, 70))
    let blink = (Int(s.step / 2) % 7) == 0
    pen.rect(x + 5, y + 13, 5, blink ? 1 : 4, RunnerArt.c(255, 70, 50))
    pen.rect(x + 14, y + 13, 5, blink ? 1 : 4, RunnerArt.c(255, 70, 50))
    pen.rect(x + 6, y + 14, 2, 2, RunnerArt.c(255, 240, 160))
    pen.rect(x + 15, y + 14, 2, 2, RunnerArt.c(255, 240, 160))
    pen.rect(x + 4, y + 10, 6, 2, RunnerArt.outline)
    pen.rect(x + 14, y + 10, 6, 2, RunnerArt.outline)
    for i in 0..<4 {
      pen.rect(x + 5 + Double(i) * 4, y + 20, 2, 3, .white)
    }
    pen.rect(x - 1, y - 3, 4, 5, RunnerArt.c(230, 220, 190))
    pen.rect(x + 21, y - 3, 4, 5, RunnerArt.c(230, 220, 190))
  }

  static func flag(_ pen: RunnerPen, x: Double, y: Double, raised: Bool, _ s: RunnerScene) {
    pen.rect(x, y, 2, 64, RunnerArt.c(220, 230, 240))
    pen.rect(x - 1, y - 3, 4, 4, RunnerArt.c(255, 214, 60))
    let wave = Int(s.step * 1.2) % 3
    let cloth = RunnerArt.c(80, 220, 120)
    for i in 0..<8 {
      let hgt = Double(8 - i)
      pen.rect(x + 2 + Double(i) * 1.5, y + 3 + Double(i) * 0.5 + (i % 3 == wave ? 1 : 0), 2, hgt, cloth)
    }
  }

  static func castle(_ pen: RunnerPen, x: Double, y: Double) {
    let wall = RunnerArt.c(170, 160, 190)
    pen.rect(x + 4, y + 8, 32, 28, wall)
    pen.rect(x + 4, y + 4, 6, 6, wall)
    pen.rect(x + 17, y + 4, 6, 6, wall)
    pen.rect(x + 30, y + 4, 6, 6, wall)
    pen.rect(x + 14, y - 6, 12, 14, wall)
    pen.rect(x + 14, y - 10, 4, 4, wall)
    pen.rect(x + 22, y - 10, 4, 4, wall)
    pen.rect(x + 16, y + 20, 8, 16, RunnerArt.c(60, 40, 80))
    pen.rect(x + 18, y + 2, 4, 6, RunnerArt.c(255, 200, 80))
    pen.rect(x + 4, y + 8, 32, 1, wall.shaded(1.2))
  }

  // MARK: the hero and the ghost

  static func figureMap(_ f: RunnerFigure) -> [String] {
    switch f.mode {
    case .air, .climb, .swim: RunnerArt.jump
    case .squash: RunnerArt.squash
    case .win: RunnerArt.cheer
    case .run, .hidden, .roll:
      [RunnerArt.runA, RunnerArt.runB, RunnerArt.runC, RunnerArt.runB][f.frame & 3]
    }
  }

  static func figure(
    _ pen: RunnerPen, _ f: RunnerFigure, _ s: RunnerScene, palette: [Character: ScopeColor]
  ) {
    guard f.visible else { return }
    let x = f.x.rounded()
    if f.mode == .roll {
      roll(pen, cx: x, cy: (f.feet - 6).rounded(), spin: s.step * 2.4)
      return
    }
    let rows = figureMap(f)
    let top = (f.feet - Double(rows.count)).rounded()
    // the scarf streams behind
    let wave = [0.0, 1.0, 0.0, -1.0][f.frame & 3]
    let sc = palette["c"] ?? RunnerArt.c(70, 234, 255)
    let streak = f.mode == .air || f.mode == .climb ? 1.0 : 0.0
    for i in 1...4 {
      let dy = (wave * (i % 2 == 0 ? 1 : -1) + streak * Double(i) * 0.5).rounded()
      pen.rect(x - 6 - Double(i) * 2, top + 7 + dy, 2, 2, sc)
    }
    pen.map(rows, palette, x: x - 6, y: top)
  }

  static func roll(_ pen: RunnerPen, cx: Double, cy: Double, spin: Double) {
    let r = 6.0
    var body = Path()
    var stripe = Path()
    var edge = Path()
    var dy = -r
    while dy <= r - 1 {
      var dx = -r
      while dx <= r - 1 {
        let px = dx + 0.5
        let py = dy + 0.5
        let d = (px * px + py * py).squareRoot()
        if d <= r {
          let rect = CGRect(x: cx + dx, y: cy + dy, width: 1, height: 1)
          if d > r - 1.2 {
            edge.addRect(rect)
          } else {
            let u = px * cos(spin) + py * sin(spin)
            if u.truncatingRemainder(dividingBy: 6) > 3.2 || u.truncatingRemainder(dividingBy: 6) < -2.8 {
              stripe.addRect(rect)
            } else {
              body.addRect(rect)
            }
          }
        }
        dx += 1
      }
      dy += 1
    }
    pen.path(edge, RunnerArt.outline)
    pen.path(body, RunnerArt.c(255, 212, 66))
    pen.path(stripe, RunnerArt.c(255, 62, 142))
  }

  static func hero(_ pen: RunnerPen, _ s: RunnerScene) {
    // the shadow on the ground under him
    let h = s.hero
    if h.visible && h.mode != .swim {
      let lift = max(0, h.ground - h.feet)
      let w = max(4, 10 - lift * 0.25)
      pen.rect((h.x - w / 2).rounded(), h.ground.rounded(), w.rounded(), 1, ScopeColor(r: 0, g: 0, b: 0, a: 0.3))
    }
    // the trail
    for (i, t) in s.trail.enumerated() {
      var q = pen
      q.alpha = 0.18 + 0.1 * Double(i)
      figure(q, t, s, palette: RunnerArt.ghostPalette)
    }
    // dust at the feet on every kick
    if h.visible && s.kick > 0.25 && (h.mode == .run || h.mode == .squash) {
      let d = (1 - s.kick) * 12
      var q = pen
      q.alpha = s.kick
      q.rect((h.x - 6 - d).rounded(), (h.feet - 2).rounded(), 2, 2, .white)
      q.rect((h.x + 5 + d).rounded(), (h.feet - 2).rounded(), 2, 2, .white)
    }
    figure(pen, h, s, palette: RunnerArt.heroPalette)
    // swimming: bubbles
    if h.visible && h.mode == .swim {
      for i in 0..<3 {
        let t = (s.step * 0.6 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1)
        pen.rect((h.x + 5 + Double(i) * 2).rounded(), (h.feet - 14 - t * 16).rounded(), 2, 2, ScopeColor(r: 0.8, g: 0.95, b: 1, a: 0.8 * (1 - t)))
      }
    }
  }

  static func ghost(_ pen: RunnerPen, _ s: RunnerScene) {
    let g = s.ghost
    guard g.visible else { return }
    var q = pen
    q.alpha = 0.5
    figure(q, g, s, palette: RunnerArt.ghostPalette)
    if !g.tag.isEmpty {
      RunnerFont.draw(pen, g.tag, x: (g.x - 1).rounded(), y: (g.feet - 24).rounded(), px: 1, color: RunnerArt.c(150, 200, 255))
    }
  }

  // MARK: weather, lava, speed

  static func foreground(_ pen: RunnerPen, _ s: RunnerScene) {
    let zone = s.zoneBlend < 0.5 ? s.zoneFrom : s.zoneTo
    if zone == .storm || (s.zoneFrom == .storm && s.zoneBlend < 1) {
      rain(pen, s)
    }
    if zone == .underwater {
      bubbles(pen, s)
    }
    // lava, rising in a buildup, a glow at the foot of the castle
    var lava = s.lava
    if zone == .castle { lava = max(lava, 0.12) }
    if lava > 0.01 {
      let height = lava * 22
      let top = s.vh - height
      var x = -4.0
      while x < s.vw + 4 {
        let wave = (2 * sin(s.step * 0.9 + x * 0.16)).rounded()
        pen.rect(x, top + wave, 4, height + 8 - wave, RunnerArt.c(255, 96, 24))
        pen.rect(x, top + wave + 6, 4, height + 8, RunnerArt.c(214, 52, 28))
        pen.rect(x, top + wave, 4, 2, RunnerArt.c(255, 214, 80))
        if hash(s, 700, Int(x / 4) + Int(s.step * 1.5) / 3) > 0.9 {
          pen.rect(x, top + wave - 4, 2, 2, RunnerArt.c(255, 170, 40))
        }
        x += 4
      }
      pen.rect(-8, top - 6, s.vw + 16, 6, RunnerArt.c(255, 120, 30).withAlpha(0.18 * min(1, lava * 3)))
    }
    // lightning
    if s.lightning > 0.05 {
      var x = (hash(s, 710, s.lightningStep) * s.vw * 0.8 + s.vw * 0.1).rounded()
      var y = -2.0
      var p = Path()
      var i = 0
      while y < s.baseY - 18 {
        let dx = ((hash(s, 711 + i, s.lightningStep) - 0.5) * 16).rounded()
        p.addRect(CGRect(x: x, y: y, width: 3, height: 9))
        x += dx
        y += 8
        p.addRect(CGRect(x: min(x, x - dx), y: y, width: abs(dx) + 3, height: 2))
        i += 1
      }
      pen.path(p, ScopeColor(r: 1, g: 1, b: 0.82, a: min(1, s.lightning * 1.4)))
      pen.rect(-8, -8, s.vw + 16, s.vh + 16, ScopeColor(r: 0.85, g: 0.9, b: 1, a: 0.22 * s.lightning))
    }
    // speed lines
    if s.boost > 0.05 {
      for i in 0..<16 {
        let len = (24 + hash(s, 720, i) * 70) * s.boost + 6
        let span = s.vw + 140
        let x = s.vw + 40 - ((s.step * 38 + hash(s, 721, i) * span * 2).truncatingRemainder(dividingBy: span))
        let y = (8 + hash(s, 722, i) * (s.baseY - 10)).rounded()
        pen.rect(x.rounded(), y, len.rounded(), 1, ScopeColor(r: 1, g: 1, b: 1, a: 0.5 * s.boost))
      }
    }
  }

  static func rain(_ pen: RunnerPen, _ s: RunnerScene) {
    var p = Path()
    for i in 0..<46 {
      let x = (hash(s, 730, i) * (s.vw + 40) - (s.step * 5).truncatingRemainder(dividingBy: 40))
      let y = (s.step * 26 + hash(s, 731, i) * s.vh).truncatingRemainder(dividingBy: s.vh)
      p.addRect(CGRect(x: (x - y * 0.2).rounded(), y: y.rounded(), width: 1, height: 4))
    }
    pen.path(p, ScopeColor(r: 0.7, g: 0.8, b: 1, a: 0.45))
  }

  static func bubbles(_ pen: RunnerPen, _ s: RunnerScene) {
    for i in 0..<22 {
      let x = hash(s, 740, i) * s.vw + 3 * sin(s.step * 0.3 + Double(i))
      let y = s.vh - (s.step * (3 + hash(s, 741, i) * 4) + hash(s, 742, i) * s.vh).truncatingRemainder(dividingBy: s.vh)
      let c = ScopeColor(r: 0.8, g: 0.95, b: 1, a: 0.5)
      pen.rect(x.rounded(), y.rounded() - 1, 2, 1, c)
      pen.rect(x.rounded() - 1, y.rounded(), 1, 2, c)
      pen.rect(x.rounded() + 2, y.rounded(), 1, 2, c)
      pen.rect(x.rounded(), y.rounded() + 2, 2, 1, c)
    }
  }

  // MARK: HUD

  static func overlay(_ pen: RunnerPen, _ s: RunnerScene) {
    let h = s.hud
    // fit the biggest pixel size that fits five columns
    let hp: Double = s.vw >= 350 ? 2 : 1
    let band = 11 * hp + 5
    pen.rect(0, 0, s.vw, band, ScopeColor(r: 0.04, g: 0.03, b: 0.1, a: 0.62))
    pen.rect(0, band, s.vw, 1, ScopeColor(r: 1, g: 1, b: 1, a: 0.12))
    let white = RunnerArt.c(255, 255, 255)
    let label = RunnerArt.c(255, 214, 120)
    let cols = 5
    let cw = (s.vw - 6) / Double(cols)
    func cell(_ i: Int, _ top: String, _ value: String, _ vc: ScopeColor = white) {
      let x = 4 + cw * Double(i)
      RunnerFont.draw(pen, top, x: x.rounded(), y: 2 + hp, px: hp, color: label)
      RunnerFont.draw(pen, value, x: x.rounded(), y: 2 + hp * 7, px: hp, color: vc)
    }
    cell(0, "PLAYER \(h.deck)", String(format: "%06d", h.score))
    cell(1, "COINS", "x" + String(format: "%03d", h.coins), RunnerArt.c(255, 226, 90))
    cell(2, "WORLD", "\(h.world)-\(h.stage)")
    cell(3, "TIME", String(format: "%03d", h.barsLeft))
    cell(4, "\(h.bpm) BPM", h.section.isEmpty ? "-" : h.section)

    // the course map: the song as a strip of zones, the hero on it
    let my = band + 3
    let mw = s.vw - 8
    pen.rect(4, my, mw, 3, ScopeColor(r: 0, g: 0, b: 0, a: 0.5))
    for seg in s.map {
      let c = RunnerPalette.of(seg.zone).skyTop
      let x0 = 4 + seg.from * mw
      let x1 = 4 + seg.to * mw
      pen.rect(x0.rounded(), my + 1, max(1, (x1 - x0).rounded() - 1), 1, ScopeColor.mix(c, .white, 0.35))
    }
    let mx = 4 + h.progress * mw
    pen.rect((mx - 1).rounded(), my - 1, 3, 5, white)
    pen.rect((mx).rounded(), my - 2, 1, 1, RunnerArt.c(255, 62, 142))

    // the section banner, sliding in at every section start
    if h.bannerAge < 1 && s.hasLevel {
      let a = h.bannerAge < 0.6 ? 1 : max(0, (1 - h.bannerAge) / 0.4)
      var q = pen
      q.alpha = a
      let slide = (1 - smoothStep(h.bannerAge / 0.08)) * -18
      let bp: Double = 2
      let t1 = "WORLD \(h.world)-1"
      let t2 = h.section.uppercased()
      let y0 = (s.vh * 0.3 + slide).rounded()
      let w1 = RunnerFont.width(t1, px: bp)
      let w2 = RunnerFont.width(t2, px: bp)
      q.rect(((s.vw - max(w1, w2)) / 2 - 6).rounded(), y0 - 4, max(w1, w2).rounded() + 12, 7 * bp + 5 * bp + 10, ScopeColor(r: 0, g: 0, b: 0, a: 0.45))
      RunnerFont.draw(q, t1, x: ((s.vw - w1) / 2).rounded(), y: y0, px: bp, color: white)
      RunnerFont.draw(q, t2, x: ((s.vw - w2) / 2).rounded(), y: y0 + 7 * bp, px: bp, color: RunnerArt.c(255, 214, 80))
    }
    if !s.hasLevel {
      let t1 = "NO NET DECK"
      let t2 = "LOAD A TRACK TO RUN"
      let bp: Double = 2
      let w1 = RunnerFont.width(t1, px: bp)
      let w2 = RunnerFont.width(t2, px: 1)
      let y0 = (s.vh * 0.32).rounded()
      RunnerFont.draw(pen, t1, x: ((s.vw - w1) / 2).rounded(), y: y0, px: bp, color: white)
      RunnerFont.draw(pen, t2, x: ((s.vw - w2) / 2).rounded(), y: y0 + 12, px: 1, color: label)
    } else if !h.playing {
      let t = "PAUSE"
      let w = RunnerFont.width(t, px: 2)
      RunnerFont.draw(pen, t, x: ((s.vw - w) / 2).rounded(), y: (s.vh * 0.46).rounded(), px: 2, color: white)
    }
  }

  static func smoothStep(_ x: Double) -> Double {
    let t = min(1, max(0, x))
    return t * t * (3 - 2 * t)
  }
}

extension ScopeColor {
  static let white = ScopeColor(r: 1, g: 1, b: 1)
}
