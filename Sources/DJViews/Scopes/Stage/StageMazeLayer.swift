import DJCore
import SwiftUI

// The "Maze" solo visualizer, drawn (the model is `StageMazeModel`; read its header).
//
// Full window, outside the container like the other solo visualizers; nothing is drawn unless it
// is the one showing. A pure function of the model's `MazeScene`: black ground, the playfield's
// frame, each ring's corridor (a blue double wall: a wide blue stroke with a narrower black one
// over it), the pellets, the hero and the ghosts, the pixel-font HUD, then a CRT touch
// (scanlines and a vignette). Original procedural vector art in the arcade manner; no game
// sprites or ROM data.
//
// GLOW. One blurred copy of all the walls (as `StageSoloPainter.glow` does a canvas shadow), not
// one per ring; dropped from visual level 2 up, with the hero's halo.

struct StageMazeLayer: View {
  let context: StageContext
  let model: StageMazeModel

  var body: some View {
    let showing = context.visualizer == .maze
    let scene = model.scene
    let level = context.vizLevel
    StageCanvas { gc, size in
      guard showing, scene.width > 0 else { return }
      StageMazePainter.draw(&gc, scene: scene, size: size, level: level)
    }
    .allowsHitTesting(false)
  }
}

enum StageMazePainter {
  static let wallBlue = Color(.sRGB, red: 0.13, green: 0.13, blue: 1, opacity: 1)
  static let pelletPink = Color(.sRGB, red: 1, green: 0.72, blue: 0.68, opacity: 1)
  static let pacYellow = Color(.sRGB, red: 1, green: 0.93, blue: 0, opacity: 1)

  static func draw(_ gc: inout GraphicsContext, scene s: MazeScene, size: CGSize, level: Int) {
    let full = CGRect(origin: .zero, size: size)
    gc.fill(Path(full), with: .color(Color(.sRGB, red: 0, green: 0, blue: 0.015)))
    drawFrame(&gc, s, level: level)
    drawWalls(&gc, s, level: level)
    drawPellets(&gc, s)
    drawPopups(&gc, s)
    for (i, r) in s.rings.enumerated() { drawHero(&gc, s, ring: r, index: i, level: level) }
    for g in s.ghosts { drawGhost(&gc, s, g) }
    if s.layout.corridors.isEmpty { drawDemo(&gc, s) }
    drawHUD(&gc, s)
    drawCRT(&gc, s, size: size)
  }

  // MARK: frame and walls

  static func drawFrame(_ gc: inout GraphicsContext, _ s: MazeScene, level: Int) {
    let f = s.field
    guard f.w > 0, f.h > 0 else { return }
    let lw = max(1.5, 2 * s.unit)
    let rect = CGRect(x: f.x, y: f.y, width: f.w, height: f.h)
    let path = Path(roundedRect: rect, cornerRadius: 10 * s.unit)
    let tint = s.power ? Color(.sRGB, red: 0.4, green: 0.7, blue: 1, opacity: 1) : wallBlue
    if level < 2 {
      gc.drawLayer { l in
        l.addFilter(.blur(radius: 5 * s.unit))
        l.stroke(path, with: .color(tint.opacity(0.7)), lineWidth: lw * 2)
      }
    }
    gc.stroke(path, with: .color(tint), lineWidth: lw)
    gc.stroke(
      Path(roundedRect: rect.insetBy(dx: lw * 3, dy: lw * 3), cornerRadius: 7 * s.unit),
      with: .color(tint.opacity(0.55)), lineWidth: lw * 0.7)
  }

  static func corridorPath(_ c: MazeCorridor) -> Path {
    var p = Path()
    guard let first = c.points.first else { return p }
    p.move(to: CGPoint(x: first.x, y: first.y))
    for q in c.points.dropFirst() { p.addLine(to: CGPoint(x: q.x, y: q.y)) }
    p.closeSubpath()
    return p
  }

  static func drawWalls(_ gc: inout GraphicsContext, _ s: MazeScene, level: Int) {
    let cw = s.layout.corridorWidth
    guard cw > 0 else { return }
    let lw = max(1.2, 1.6 * s.unit)
    let style = StrokeStyle(lineWidth: cw + 2 * lw, lineCap: .round, lineJoin: .round)
    let inner = StrokeStyle(lineWidth: cw, lineCap: .round, lineJoin: .round)
    var paths: [Path] = []
    var all = Path()
    for r in s.rings {
      let p = corridorPath(s.layout.corridors[r.corridor])
      paths.append(p)
      if !r.muted { all.addPath(p) }
    }
    if level < 2 {
      gc.drawLayer { l in
        l.addFilter(.blur(radius: 4 * s.unit))
        l.stroke(all, with: .color(wallBlue.opacity(0.55)), style: style)
      }
    }
    for (r, p) in zip(s.rings, paths) {
      gc.stroke(p, with: .color(wallColor(r)), style: style)
    }
    for (r, p) in zip(s.rings, paths) {
      // walled off: the corridor floods with deep blue instead of staying open
      let floor =
        r.muted
        ? Color(.sRGB, red: 0.02, green: 0.02, blue: 0.3, opacity: 1)
        : Color(.sRGB, red: 0, green: 0, blue: 0.015, opacity: 1)
      gc.stroke(p, with: .color(floor), style: inner)
      if r.muted {
        // the bricks: dashes across the flooded corridor
        gc.stroke(
          p, with: .color(Color(.sRGB, red: 0.2, green: 0.2, blue: 0.9, opacity: 0.55)),
          style: StrokeStyle(
            lineWidth: cw * 0.7, lineCap: .butt, lineJoin: .round,
            dash: [max(2, s.layout.spacing * 0.7), max(2, s.layout.spacing * 1.2)]))
      }
    }
  }

  static func wallColor(_ r: MazeRingScene) -> Color {
    if r.muted { return Color(.sRGB, red: 0.1, green: 0.1, blue: 0.5, opacity: 1) }
    let lift = max(r.glow * 0.5, r.lapFlash)
    let c = r.role.color
    // a note just eaten lights the walls with its own colour, a lap with white
    let mix = min(1, r.glow * 0.45)
    let base = (0.13, 0.13, 1.0)
    let rr = base.0 + (c.r - base.0) * mix + lift * 0.5
    let gg = base.1 + (c.g - base.1) * mix + lift * 0.5
    let bb = base.2 + (c.b - base.2) * mix
    return Color(.sRGB, red: min(1, rr), green: min(1, gg), blue: min(1, bb), opacity: 1)
  }

  // MARK: pellets

  static func drawPellets(_ gc: inout GraphicsContext, _ s: MazeScene) {
    let cw = s.layout.corridorWidth
    guard cw > 0 else { return }
    var plain = Path()
    let dot = max(0.9, min(2.4 * s.unit, cw * 0.1))
    for r in s.rings where !r.muted {
      let c = s.layout.corridors[r.corridor]
      let n = c.size
      var k = r.eaten + 1
      while k < n {
        let v = k < r.velocities.count ? r.velocities[k] : 0
        let p = c.nodes[k]
        if v == 0 {
          plain.addRect(CGRect(x: p.x - dot, y: p.y - dot, width: dot * 2, height: dot * 2))
        } else if r.role == .stinger {
          drawFruit(&gc, name: MazeFruit.names[k % MazeFruit.names.count], at: p, size: cw * 0.78)
        } else if v >= MazeRole.powerVelocity {
          if s.blink {
            let rad = cw * 0.4
            let color = r.role.color.color
            gc.fill(
              Path(ellipseIn: CGRect(x: p.x - rad * 1.7, y: p.y - rad * 1.7, width: rad * 3.4, height: rad * 3.4)),
              with: .color(r.role.color.withAlpha(0.22).color))
            gc.fill(
              Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)),
              with: .color(color))
          }
        } else {
          let rad = cw * (0.16 + 0.14 * Double(v) / 127)
          gc.fill(
            Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)),
            with: .color(r.role.color.color))
        }
        k += 1
      }
    }
    gc.fill(plain, with: .color(pelletPink))
  }

  static func drawPopups(_ gc: inout GraphicsContext, _ s: MazeScene) {
    let cw = s.layout.corridorWidth
    guard cw > 0 else { return }
    for r in s.rings {
      let c = s.layout.corridors[r.corridor]
      for p in r.popups where p.node < c.nodes.count {
        let at = c.nodes[p.node]
        let a = p.age
        // the bite: a ring that opens out, then the points rising
        if a < 0.35 {
          let t = a / 0.35
          let rad = cw * (0.4 + 1.1 * t)
          gc.stroke(
            Path(ellipseIn: CGRect(x: at.x - rad, y: at.y - rad, width: rad * 2, height: rad * 2)),
            with: .color(r.role.color.withAlpha(1 - t).color), lineWidth: max(1, cw * 0.1))
        }
        let px = max(1.2, s.pixel * 0.55)
        let text = "\(p.points)"
        let wpx = Double(MazeFont.width(text)) * px
        let alpha = max(0, 1 - a * a)
        drawCells(
          &gc, text, left: at.x - wpx / 2, top: at.y - cw * 0.6 - a * cw * 1.1 - px * 3.5,
          pixel: px, color: r.role.color.withAlpha(alpha).color)
      }
    }
  }

  // MARK: sprites

  static func drawHero(
    _ gc: inout GraphicsContext, _ s: MazeScene, ring r: MazeRingScene, index: Int, level: Int
  ) {
    let cw = s.layout.corridorWidth
    guard cw > 0 else { return }
    let radius = cw * 0.62
    let at = CGPoint(x: r.hero.x, y: r.hero.y)
    if r.muted {
      var ring = Path()
      ring.addEllipse(in: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2))
      gc.stroke(ring, with: .color(pacYellow.opacity(0.3)), lineWidth: max(1, cw * 0.08))
      return
    }
    if level < 2 {
      gc.fill(
        Path(ellipseIn: CGRect(x: at.x - radius * 2, y: at.y - radius * 2, width: radius * 4, height: radius * 4)),
        with: .radialGradient(
          Gradient(colors: [pacYellow.opacity(0.35), pacYellow.opacity(0)]), center: at,
          startRadius: 0, endRadius: radius * 2))
    }
    gc.fill(pie(center: at, radius: radius, heading: r.heading, open: r.mouth), with: .color(pacYellow))
  }

  /// Pac-Man: a disc with a mouth of half-angle `0.03 pi ... 0.28 pi` facing `heading`.
  static func pie(center c: CGPoint, radius: Double, heading: Double, open: Double) -> Path {
    let half = Double.pi * (0.03 + 0.25 * min(1, max(0, open)))
    var p = Path()
    p.move(to: c)
    let steps = 28
    let span = 2 * Double.pi - 2 * half
    for k in 0...steps {
      let a = heading + half + span * Double(k) / Double(steps)
      p.addLine(to: CGPoint(x: c.x + radius * cos(a), y: c.y + radius * sin(a)))
    }
    p.closeSubpath()
    return p
  }

  static func drawGhost(_ gc: inout GraphicsContext, _ s: MazeScene, _ g: MazeGhost) {
    let cw = s.layout.corridorWidth
    guard cw > 0 else { return }
    drawGhostSprite(&gc, g, at: CGPoint(x: g.point.x, y: g.point.y), radius: cw * 0.6)
  }

  static func drawGhostSprite(
    _ gc: inout GraphicsContext, _ g: MazeGhost, at c: CGPoint, radius r: Double
  ) {
    let dx = cos(g.heading)
    let dy = sin(g.heading)
    if g.mode != .eyes {
      var body = Path()
      body.move(to: CGPoint(x: c.x - r, y: c.y + r))
      body.addLine(to: CGPoint(x: c.x - r, y: c.y))
      for k in 0...16 {
        let a = Double.pi + Double.pi * Double(k) / 16
        body.addLine(to: CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
      }
      body.addLine(to: CGPoint(x: c.x + r, y: c.y + r))
      for j in 1...6 {
        let x = c.x + r - Double(j) * (2 * r / 6)
        body.addLine(to: CGPoint(x: x, y: c.y + r - (j % 2 == 1 ? r * 0.3 : 0)))
      }
      body.closeSubpath()
      let color: Color
      if g.mode == .scared {
        color = g.flicker ? .white : Color(.sRGB, red: 0.13, green: 0.13, blue: 1, opacity: 1)
      } else {
        color = g.color.color
      }
      gc.fill(body, with: .color(color))
    }
    if g.mode == .scared {
      let face = g.flicker ? Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 1) : Color(.sRGB, red: 1, green: 0.85, blue: 0.7, opacity: 1)
      for sx in [-0.36, 0.36] {
        gc.fill(
          Path(ellipseIn: CGRect(x: c.x + sx * r - r * 0.11, y: c.y - r * 0.28, width: r * 0.22, height: r * 0.22)),
          with: .color(face))
      }
      var mouth = Path()
      let y = c.y + r * 0.35
      mouth.move(to: CGPoint(x: c.x - r * 0.6, y: y))
      for k in 1...6 {
        mouth.addLine(to: CGPoint(x: c.x - r * 0.6 + Double(k) * r * 0.2, y: y + (k % 2 == 1 ? -r * 0.14 : r * 0.04)))
      }
      gc.stroke(mouth, with: .color(face), lineWidth: max(1, r * 0.1))
    } else {
      for sx in [-0.38, 0.38] {
        let ex = c.x + sx * r
        let ey = c.y - r * 0.2
        gc.fill(
          Path(ellipseIn: CGRect(x: ex - r * 0.27, y: ey - r * 0.34, width: r * 0.54, height: r * 0.68)),
          with: .color(.white))
        gc.fill(
          Path(ellipseIn: CGRect(x: ex + dx * r * 0.13 - r * 0.14, y: ey + dy * r * 0.2 - r * 0.14, width: r * 0.28, height: r * 0.28)),
          with: .color(Color(.sRGB, red: 0.1, green: 0.1, blue: 0.9, opacity: 1)))
      }
    }
  }

  static func drawFruit(_ gc: inout GraphicsContext, name: String, at p: StagePoint, size: Double) {
    let r = size / 2
    let c = CGPoint(x: p.x, y: p.y)
    func disc(_ cx: Double, _ cy: Double, _ rad: Double, _ col: Color) {
      gc.fill(
        Path(ellipseIn: CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2)),
        with: .color(col))
    }
    let red = Color(.sRGB, red: 1, green: 0.15, blue: 0.2, opacity: 1)
    let green = Color(.sRGB, red: 0.2, green: 0.85, blue: 0.3, opacity: 1)
    switch name {
    case "cherry":
      var stem = Path()
      stem.move(to: CGPoint(x: c.x - r * 0.45, y: c.y + r * 0.3))
      stem.addQuadCurve(to: CGPoint(x: c.x + r * 0.3, y: c.y - r * 0.9), control: CGPoint(x: c.x - r * 0.3, y: c.y - r * 0.6))
      stem.move(to: CGPoint(x: c.x + r * 0.45, y: c.y + r * 0.4))
      stem.addQuadCurve(to: CGPoint(x: c.x + r * 0.3, y: c.y - r * 0.9), control: CGPoint(x: c.x + r * 0.4, y: c.y - r * 0.2))
      gc.stroke(stem, with: .color(green), lineWidth: max(1, r * 0.15))
      disc(c.x - r * 0.45, c.y + r * 0.4, r * 0.48, red)
      disc(c.x + r * 0.45, c.y + r * 0.5, r * 0.48, red)
    case "strawberry":
      disc(c.x, c.y + r * 0.1, r * 0.75, red)
      disc(c.x, c.y - r * 0.55, r * 0.3, green)
    case "orange":
      disc(c.x, c.y + r * 0.1, r * 0.78, Color(.sRGB, red: 1, green: 0.6, blue: 0.1, opacity: 1))
      disc(c.x, c.y - r * 0.7, r * 0.22, green)
    case "apple":
      disc(c.x, c.y + r * 0.1, r * 0.8, Color(.sRGB, red: 0.9, green: 0.1, blue: 0.15, opacity: 1))
      disc(c.x + r * 0.15, c.y - r * 0.8, r * 0.2, green)
    case "melon":
      disc(c.x, c.y + r * 0.1, r * 0.8, Color(.sRGB, red: 0.35, green: 0.85, blue: 0.4, opacity: 1))
      disc(c.x, c.y + r * 0.1, r * 0.4, Color(.sRGB, red: 0.7, green: 1, blue: 0.7, opacity: 1))
    case "galaxian":
      var ship = Path()
      ship.move(to: CGPoint(x: c.x, y: c.y + r))
      ship.addLine(to: CGPoint(x: c.x - r * 0.9, y: c.y - r * 0.7))
      ship.addLine(to: CGPoint(x: c.x, y: c.y - r * 0.2))
      ship.addLine(to: CGPoint(x: c.x + r * 0.9, y: c.y - r * 0.7))
      ship.closeSubpath()
      gc.fill(ship, with: .color(Color(.sRGB, red: 1, green: 0.9, blue: 0.1, opacity: 1)))
      disc(c.x, c.y - r * 0.1, r * 0.2, Color(.sRGB, red: 0.2, green: 0.4, blue: 1, opacity: 1))
    case "bell":
      var bell = Path()
      bell.move(to: CGPoint(x: c.x - r * 0.8, y: c.y + r * 0.6))
      bell.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r * 0.9), control: CGPoint(x: c.x - r * 0.8, y: c.y - r * 0.9))
      bell.addQuadCurve(to: CGPoint(x: c.x + r * 0.8, y: c.y + r * 0.6), control: CGPoint(x: c.x + r * 0.8, y: c.y - r * 0.9))
      bell.closeSubpath()
      gc.fill(bell, with: .color(Color(.sRGB, red: 1, green: 0.85, blue: 0.2, opacity: 1)))
      disc(c.x, c.y + r * 0.75, r * 0.2, Color(.sRGB, red: 1, green: 0.4, blue: 0.4, opacity: 1))
    default:  // key
      let col = Color(.sRGB, red: 0.4, green: 0.95, blue: 1, opacity: 1)
      gc.stroke(
        Path(ellipseIn: CGRect(x: c.x - r * 0.35, y: c.y - r * 0.95, width: r * 0.7, height: r * 0.7)),
        with: .color(col), lineWidth: max(1, r * 0.2))
      var shaft = Path()
      shaft.move(to: CGPoint(x: c.x, y: c.y - r * 0.25))
      shaft.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.9))
      shaft.move(to: CGPoint(x: c.x, y: c.y + r * 0.5))
      shaft.addLine(to: CGPoint(x: c.x + r * 0.4, y: c.y + r * 0.5))
      gc.stroke(shaft, with: .color(col), lineWidth: max(1, r * 0.2))
    }
  }

  /// The empty maze: nothing to run through, so the arcade's attract mode, a still lineup.
  static func drawDemo(_ gc: inout GraphicsContext, _ s: MazeScene) {
    let f = s.field
    let r = max(8, s.pixel * 4)
    let y = f.y + f.h * 0.68
    var x = f.x + f.w / 2 - 5 * r * 1.2
    gc.fill(pie(center: CGPoint(x: x, y: y), radius: r, heading: Double.pi, open: 0.7), with: .color(pacYellow))
    for (i, c) in MazeGhost.palette.enumerated() {
      x += r * 2.4
      let g = MazeGhost(
        point: StagePoint(x: x, y: y), heading: Double.pi, color: c, mode: .scared, flicker: i == 3,
        corridor: 0)
      drawGhostSprite(&gc, g, at: CGPoint(x: x, y: y), radius: r)
    }
  }

  // MARK: HUD

  static func drawCells(
    _ gc: inout GraphicsContext, _ text: String, left: Double, top: Double, pixel: Double, color: Color
  ) {
    var p = Path()
    for c in MazeFont.cells(text) {
      p.addRect(
        CGRect(x: left + Double(c.col) * pixel, y: top + Double(c.row) * pixel, width: pixel, height: pixel))
    }
    gc.fill(p, with: .color(color))
  }

  static func drawHUD(_ gc: inout GraphicsContext, _ s: MazeScene) {
    for t in s.texts {
      if t.plate {
        let pad = t.pixel * 2
        gc.fill(
          Path(CGRect(x: t.left - pad, y: t.y - pad, width: t.width + pad * 2, height: t.height + pad * 2)),
          with: .color(.black))
      }
      drawCells(&gc, t.text, left: t.left, top: t.y, pixel: t.pixel, color: t.color.color)
    }
    // lives (the decks) and the level fruit, in the footer
    let px = s.pixel
    let r = 3.2 * px
    let y = s.height - 5.5 * px
    for i in 0..<s.lives {
      let c = CGPoint(x: s.field.x + 6 * px + Double(i) * r * 2.5, y: y)
      gc.fill(pie(center: c, radius: r, heading: 0, open: 0.8), with: .color(pacYellow))
    }
    for (i, f) in s.fruits.reversed().enumerated() {
      let p = StagePoint(x: s.width - s.field.x - 6 * px - Double(i) * r * 2.6, y: y)
      drawFruit(&gc, name: MazeFruit.names[f], at: p, size: r * 2.2)
    }
  }

  // MARK: CRT

  static func drawCRT(_ gc: inout GraphicsContext, _ s: MazeScene, size: CGSize) {
    var lines = Path()
    let pitch = max(2, (3 * s.unit).rounded())
    var y = 0.0
    while y < size.height {
      lines.addRect(CGRect(x: 0, y: y, width: size.width, height: max(1, pitch / 3)))
      y += pitch
    }
    gc.fill(lines, with: .color(.black.opacity(0.2)))
    let c = CGPoint(x: size.width / 2, y: size.height / 2)
    gc.fill(
      Path(CGRect(origin: .zero, size: size)),
      with: .radialGradient(
        Gradient(colors: [.clear, .black.opacity(0.5)]), center: c,
        startRadius: min(size.width, size.height) * 0.4,
        endRadius: hypot(size.width, size.height) * 0.55))
  }
}
