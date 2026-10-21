import DJCore
import SwiftUI

// The "Highway" solo visualizer, drawn (the model is `StageHighwayModel`; read its header).
//
// Full window, outside the container like the other solo visualizers; nothing is drawn unless it is
// the one showing. A pure function of the model's scene. The look is an outrun arcade cabinet:
//
//   sky      a gradient that follows the section, twinkling stars, a banded pixel sun, mountains
//            cut out of the horizon and a scrolling neon grid floor (it scrolls with the song's
//            step, so a pause stops it)
//   highway  a dark glass trapezoid per net deck: six lane floors that light when their part
//            plays, the beat grid sliding toward the strike line, neon rails, receptors on the
//            line; notes are bevelled pixel blocks (gems for the tonal parts, floating on stems)
//   effects  kick shockwave rings, snare lightning, hat sparkles, bass ripples, gem rings and
//            shards, all additive
//   hud      deck chip, section, bar, the combo with its multiplier, the star meter
//   crt      scanlines and a vignette over everything
//
// All original procedural drawing; sizes snap to a pixel grid (`px`, 1 point under 400, growing
// with the window) for the chunky look. The view reads nothing but the scene.

struct StageHighwayLayer: View {
  let context: StageContext
  let model: StageHighwayModel

  var body: some View {
    let showing = context.visualizer == .highway
    let scene = model.scene
    StageCanvas { gc, size in
      guard showing, scene.width > 0 else { return }
      StageHighwayPainter.draw(&gc, scene: scene, size: size)
    }
    .allowsHitTesting(false)
  }
}

enum StageHighwayPainter {
  static func draw(_ gc: inout GraphicsContext, scene s: StageHighwayScene, size: CGSize) {
    let px = max(1, (min(size.width, size.height) / 380).rounded(.down))
    let k = Kit(scene: s, size: size, px: px)
    drawSky(&gc, k)
    if s.highways.isEmpty {
      drawAttract(&gc, k)
    } else {
      for hw in s.highways { drawHighway(&gc, hw, k) }
    }
    drawCRT(&gc, k)
    if s.flash > 0.004 {
      gc.fill(
        Path(CGRect(origin: .zero, size: size)),
        with: .color(Color(.sRGB, red: 1, green: 0.96, blue: 0.9, opacity: s.flash)))
    }
  }

  /// What every drawing routine shares.
  struct Kit {
    let scene: StageHighwayScene
    let size: CGSize
    let px: Double
    /// Text and chrome scale: 1 at the 1100 x 760 stage, never below 0.7.
    var hs: Double { max(0.7, min(1.5, min(size.width / 1100, size.height / 760))) }
    var low: Bool { scene.level >= 2 }
  }

  // MARK: helpers

  static func col(_ c: ScopeColor, _ a: Double = 1) -> Color {
    Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: max(0, min(1, a)))
  }

  static func mix(_ a: ScopeColor, _ b: ScopeColor, _ f: Double) -> ScopeColor {
    let t = max(0, min(1, f))
    return ScopeColor(
      r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t,
      a: a.a + (b.a - a.a) * t)
  }

  static let white = ScopeColor(r: 1, g: 1, b: 1)
  static let gold = ScopeColor(r: 1, g: 0.84, b: 0.28)

  static func snap(_ v: Double, _ px: Double) -> Double { (v / px).rounded() * px }

  static func text(
    _ gc: inout GraphicsContext, _ s: String, at p: CGPoint, size: Double, color: Color,
    anchor: UnitPoint = .center, weight: Font.Weight = .bold, glow: Color? = nil
  ) {
    var g = gc
    if let glow { g.addFilter(.shadow(color: glow, radius: size * 0.45)) }
    let t = g.resolve(
      Text(s).font(.system(size: size, weight: weight, design: .monospaced)).foregroundStyle(color))
    g.draw(t, at: p, anchor: anchor)
  }

  // MARK: sky

  static func drawSky(_ gc: inout GraphicsContext, _ k: Kit) {
    let s = k.scene
    let w = k.size.width
    let h = k.size.height
    let m = s.mood
    let horizon = s.highways.first?.frame.horizonY ?? h * 0.13
    gc.fill(
      Path(CGRect(x: 0, y: 0, width: w, height: h)),
      with: .linearGradient(
        Gradient(colors: [col(m.top), col(m.bottom)]), startPoint: .zero,
        endPoint: CGPoint(x: 0, y: horizon + h * 0.05)))

    // stars, steady positions, twinkling with the song's step
    let starCount = k.low ? 28 : 64
    for i in 0..<starCount {
      let x = HighwayNoise.value(7, i, 1) * w
      let y = HighwayNoise.value(7, i, 2) * max(1, horizon * 0.95)
      let tw = abs((s.step * 0.12 + HighwayNoise.value(7, i, 3) * 4).truncatingRemainder(dividingBy: 2) - 1)
      let a = 0.25 + 0.6 * tw
      let sz = HighwayNoise.value(7, i, 4) > 0.85 ? 2.0 * k.px : k.px
      gc.fill(
        Path(CGRect(x: snap(x, k.px), y: snap(y, k.px), width: sz, height: sz)),
        with: .color(Color.white.opacity(a)))
    }

    // the sun: banded, half sunk into the horizon
    let r = min(w, h) * 0.12 * (0.7 + 0.5 * m.sun)
    let cx = w / 2
    let cy = horizon - r * 0.08
    var halo = gc
    halo.blendMode = .plusLighter
    halo.fill(
      Path(ellipseIn: CGRect(x: cx - r * 2.1, y: cy - r * 2.1, width: r * 4.2, height: r * 4.2)),
      with: .radialGradient(
        Gradient(colors: [col(m.sunBottom, 0.38 * m.sun), col(m.sunBottom, 0)]),
        center: CGPoint(x: cx, y: cy), startRadius: r * 0.5, endRadius: r * 2.1))
    let band = max(k.px * 2, r / 14)
    var y = cy - r
    var row = 0
    while y < cy + r {
      let dy = (y + band / 2) - cy
      let half = sqrt(max(0, r * r - dy * dy))
      let t = (y - (cy - r)) / (2 * r)
      // slits in the lower half, wider toward the bottom
      let slit = t > 0.5 ? band * min(0.85, (t - 0.45) * 1.6) : 0
      if half > 0 && band - slit > 0.5 {
        gc.fill(
          Path(CGRect(x: cx - half, y: y, width: half * 2, height: band - slit)),
          with: .color(col(mix(m.sunTop, m.sunBottom, t))))
      }
      y += band
      row += 1
    }

    // mountains along the horizon
    var ridge = Path()
    ridge.move(to: CGPoint(x: 0, y: horizon))
    let cols = Int(w / (k.px * 6)) + 2
    for i in 0...cols {
      let x = Double(i) * k.px * 6
      let a = HighwayNoise.value(11, i / 6, 0)
      let b = HighwayNoise.value(11, i / 3, 1)
      let peak = (0.55 * a + 0.45 * b) * h * 0.085 * (0.6 + 0.4 * abs(sin(Double(i) * 0.09)))
      ridge.addLine(to: CGPoint(x: x, y: snap(horizon - peak, k.px)))
    }
    ridge.addLine(to: CGPoint(x: w, y: horizon))
    ridge.closeSubpath()
    gc.fill(ridge, with: .color(col(mix(m.top, ScopeColor(r: 0, g: 0, b: 0), 0.55))))
    gc.stroke(ridge, with: .color(col(m.grid, 0.45)), lineWidth: max(1, k.px * 0.75))

    // the floor
    let floor = CGRect(x: 0, y: horizon, width: w, height: h - horizon)
    gc.fill(
      Path(floor),
      with: .linearGradient(
        Gradient(colors: [
          col(mix(m.bottom, ScopeColor(r: 0, g: 0, b: 0), 0.7)),
          col(mix(m.top, ScopeColor(r: 0, g: 0, b: 0), 0.75)),
        ]), startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: h)))
    // grid: horizontal lines come toward the viewer a beat's width a quarter step
    var grid = Path()
    let lines = k.low ? 10 : 16
    let phase = (s.step / 4).truncatingRemainder(dividingBy: 1)
    for j in 0..<lines {
      let t = (Double(j) + 1 - phase) / Double(lines)
      let yy = horizon + (h - horizon) * t * t
      grid.move(to: CGPoint(x: 0, y: yy))
      grid.addLine(to: CGPoint(x: w, y: yy))
    }
    for i in -10...10 {
      grid.move(to: CGPoint(x: cx, y: horizon))
      grid.addLine(to: CGPoint(x: cx + Double(i) * w * 0.16, y: h))
    }
    gc.stroke(grid, with: .color(col(m.grid, 0.2)), lineWidth: max(1, k.px * 0.5))
  }

  // MARK: attract screen

  static func drawAttract(_ gc: inout GraphicsContext, _ k: Kit) {
    let w = k.size.width
    let h = k.size.height
    let blink = Int(k.scene.now * 1.6) % 2 == 0
    text(
      &gc, "HIGHWAY", at: CGPoint(x: w / 2, y: h * 0.40), size: 46 * k.hs,
      color: col(ScopeColor(r: 1, g: 0.35, b: 0.85)), glow: col(ScopeColor(r: 1, g: 0.2, b: 0.8)))
    text(
      &gc, "NO NET DECK", at: CGPoint(x: w / 2, y: h * 0.40 + 52 * k.hs), size: 16 * k.hs,
      color: Color.white.opacity(0.85))
    if blink {
      text(
        &gc, "LOAD A GENERATED TRACK ON A OR B  -  PRESS PLAY",
        at: CGPoint(x: w / 2, y: h * 0.40 + 84 * k.hs), size: 11 * k.hs,
        color: col(ScopeColor(r: 0.4, g: 0.93, b: 1)))
    }
  }

  // MARK: a highway

  static func drawHighway(_ gc: inout GraphicsContext, _ hw: StageHighway, _ k: Kit) {
    let f0 = hw.frame
    var g = gc
    g.clip(to: Path(CGRect(x: f0.x - 4, y: 0, width: f0.w + 8, height: k.size.height)))
    let dim = (0.45 + 0.55 * hw.presence) * (hw.playing ? 1 : 0.7)
    g.opacity = dim
    let f = hw.frame
    let m = k.scene.mood
    let star = hw.starActive
    let rail = mix(m.grid, gold, star)
    let ahead = HighwayFrame.lookahead
    let nearZ = -2.0

    func pt(_ lane: Double, _ z: Double) -> CGPoint {
      CGPoint(x: f.screenX(lane: lane, z: z), y: f.screenY(z: z))
    }

    // body
    var body = Path()
    body.move(to: pt(-1, ahead))
    body.addLine(to: pt(1, ahead))
    body.addLine(to: pt(1, nearZ))
    body.addLine(to: pt(-1, nearZ))
    body.closeSubpath()
    g.fill(
      body,
      with: .linearGradient(
        Gradient(colors: [
          Color(.sRGB, red: 0.03, green: 0.02, blue: 0.1, opacity: 0.35),
          Color(.sRGB, red: 0.04, green: 0.03, blue: 0.13, opacity: 0.82),
        ]), startPoint: CGPoint(x: 0, y: f.horizonY), endPoint: CGPoint(x: 0, y: f.screenY(z: nearZ))))
    if star > 0.01 {
      g.fill(body, with: .color(col(gold, 0.07 * star)))
    }

    // lane floors light when their part plays
    var add = g
    add.blendMode = .plusLighter
    for (i, role) in HighwayRole.lanes.enumerated() {
      let glow = hw.laneGlow[i]
      guard glow > 0.02 else { continue }
      let c = HighwayFrame.laneCenter(i)
      let a = c - HighwayFrame.laneHalf
      let b = c + HighwayFrame.laneHalf
      var q = Path()
      q.move(to: pt(a, 20))
      q.addLine(to: pt(b, 20))
      q.addLine(to: pt(b, nearZ))
      q.addLine(to: pt(a, nearZ))
      q.closeSubpath()
      add.fill(
        q,
        with: .linearGradient(
          Gradient(colors: [col(role.color, 0), col(role.color, 0.5 * glow)]),
          startPoint: pt(c, 20), endPoint: pt(c, 0)))
    }
    if hw.kickPulse > 0.02 {
      add.fill(body, with: .color(col(HighwayRole.kick.color, 0.16 * hw.kickPulse)))
    }

    // lane dividers and beat grid
    var lines = Path()
    for i in 0...HighwayFrame.laneCount {
      let lane = -1 + 2 * Double(i) / Double(HighwayFrame.laneCount)
      lines.move(to: pt(lane, ahead))
      lines.addLine(to: pt(lane, nearZ))
    }
    g.stroke(lines, with: .color(col(m.grid, 0.22)), lineWidth: max(1, k.px * 0.5))
    for (i, z) in hw.beatZ.enumerated() {
      let bar = hw.barLines[i]
      let fade = max(0, 1 - z / ahead)
      var l = Path()
      l.move(to: pt(-1, z))
      l.addLine(to: pt(1, z))
      g.stroke(
        l, with: .color(col(bar ? white : m.grid, (bar ? 0.55 : 0.28) * fade)),
        lineWidth: max(1, k.px * (bar ? 1.2 : 0.6)))
    }

    // rails
    var rails = Path()
    rails.move(to: pt(-1, ahead))
    rails.addLine(to: pt(-1, nearZ))
    rails.move(to: pt(1, ahead))
    rails.addLine(to: pt(1, nearZ))
    g.stroke(rails, with: .color(col(rail, 0.18 + 0.2 * star)), lineWidth: k.px * 6)
    g.stroke(rails, with: .color(col(mix(rail, white, 0.35), 0.95)), lineWidth: max(1.5, k.px * 1.5))

    drawReceptors(&g, hw, k, pt)

    // notes, far to near
    for it in hw.items.reversed() { drawItem(&g, it, hw, k) }

    // effects over them
    var fx = g
    fx.blendMode = .plusLighter
    for b in hw.bursts { drawBurst(&fx, b, hw, k) }

    drawHUD(&gc, hw, k, dim)
  }

  /// The strike line and one receptor per lane, lit by the lane's afterglow.
  static func drawReceptors(
    _ g: inout GraphicsContext, _ hw: StageHighway, _ k: Kit, _ pt: (Double, Double) -> CGPoint
  ) {
    let f = hw.frame
    let pulse = hw.kickPulse
    let left = pt(-1, 0).x
    let right = pt(1, 0).x
    let y = f.strikeY
    let lineH = max(2, k.px * (2 + 2 * pulse))
    // the line itself
    g.fill(
      Path(CGRect(x: left, y: y - lineH / 2, width: right - left, height: lineH)),
      with: .color(col(mix(white, HighwayRole.kick.color, 0.4 * pulse), 0.85)))
    var add = g
    add.blendMode = .plusLighter
    add.fill(
      Path(CGRect(x: left, y: y - lineH * 2, width: right - left, height: lineH * 4)),
      with: .linearGradient(
        Gradient(colors: [
          col(white, 0), col(mix(white, HighwayRole.kick.color, 0.5), 0.18 + 0.4 * pulse),
          col(white, 0),
        ]), startPoint: CGPoint(x: 0, y: y - lineH * 2), endPoint: CGPoint(x: 0, y: y + lineH * 2)))
    // receptors
    for (i, role) in HighwayRole.lanes.enumerated() {
      let c = HighwayFrame.laneCenter(i)
      let laneW = 2 * f.halfW * HighwayFrame.laneHalf
      let glow = hw.laneGlow[i]
      let isTune = role.isLifted
      let wr = laneW * (role == .hat ? 0.5 : (isTune ? 0.5 : 0.8))
      let hr = laneW * (role == .hat ? 0.2 : (isTune ? 0.5 : 0.34))
      let rect = CGRect(
        x: snap(f.screenX(lane: c, z: 0) - wr / 2, k.px), y: snap(y - hr / 2, k.px),
        width: snap(wr, k.px), height: snap(hr, k.px))
      if isTune {
        let d = diamond(rect)
        g.fill(d, with: .color(col(role.color, 0.12 + 0.55 * glow)))
        g.stroke(d, with: .color(col(role.color, 0.8)), lineWidth: max(1, k.px))
      } else {
        g.fill(Path(rect), with: .color(col(role.color, 0.12 + 0.55 * glow)))
        g.stroke(Path(rect), with: .color(col(role.color, 0.8)), lineWidth: max(1, k.px))
      }
      if glow > 0.05 {
        add.fill(
          Path(ellipseIn: rect.insetBy(dx: -wr * 0.4, dy: -hr * 0.9)),
          with: .radialGradient(
            Gradient(colors: [col(role.color, 0.5 * glow), col(role.color, 0)]),
            center: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0,
            endRadius: wr * 0.9))
      }
    }
  }

  static func diamond(_ r: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: r.midX, y: r.minY))
    p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
    p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
    p.addLine(to: CGPoint(x: r.minX, y: r.midY))
    p.closeSubpath()
    return p
  }

  // MARK: notes

  static func drawItem(
    _ g: inout GraphicsContext, _ it: StageHighwayItem, _ hw: StageHighway, _ k: Kit
  ) {
    let f = hw.frame
    let role = it.role
    let sc = f.scale(it.z)
    let pop = 1 + min(it.age, 1.3) * 0.3
    let laneW = 2 * f.halfW * HighwayFrame.laneHalf * sc
    let baseY = f.screenY(z: it.z)
    let cxLane = it.lane >= 0 ? HighwayFrame.laneCenter(it.lane) : 0
    let x = f.screenX(lane: cxLane, z: it.z)
    let lift = it.lift * f.liftHeight * sc
    let a = it.alpha
    let base = mix(role.color, white, 0.55 * it.glow)

    // sustain tail first (under the head)
    if it.tailEnd > it.z + 0.5, it.lane >= 0 || role == .kick {
      let z2 = it.tailEnd
      let sc2 = f.scale(z2)
      let lift2 = it.lift * f.liftHeight * sc2
      let w1 = laneW * 0.16
      let w2 = 2 * f.halfW * HighwayFrame.laneHalf * sc2 * 0.16
      let x2 = f.screenX(lane: cxLane, z: z2)
      let y1 = baseY - lift
      let y2 = f.screenY(z: z2) - lift2
      var tail = Path()
      tail.move(to: CGPoint(x: x - w1, y: y1))
      tail.addLine(to: CGPoint(x: x + w1, y: y1))
      tail.addLine(to: CGPoint(x: x2 + w2, y: y2))
      tail.addLine(to: CGPoint(x: x2 - w2, y: y2))
      tail.closeSubpath()
      g.fill(tail, with: .color(col(role.color, 0.55 * a)))
      g.stroke(tail, with: .color(col(mix(role.color, white, 0.4), 0.8 * a)), lineWidth: max(1, k.px * 0.6))
    }

    switch role {
    case .kick:
      let x0 = f.screenX(lane: -0.97, z: it.z)
      let x1 = f.screenX(lane: 0.97, z: it.z)
      let hgt = max(k.px * 2, laneW * (it.accent ? 0.22 : 0.15)) * pop
      bevel(
        &g, CGRect(x: snap(x0, k.px), y: snap(baseY - hgt / 2, k.px), width: snap(x1 - x0, k.px), height: snap(hgt, k.px)),
        base, a, it.glow, k)
    case .snare:
      block(&g, x, baseY, laneW * 0.8 * pop, laneW * 0.34 * pop, base, a, it.glow, k)
    case .hat:
      block(&g, x, baseY, laneW * (it.accent ? 0.7 : 0.5) * pop, laneW * 0.2 * pop, base, a, it.glow, k)
    case .bass:
      block(&g, x, baseY, laneW * 0.9 * pop, laneW * 0.4 * pop, base, a, it.glow, k)
    case .harmony, .arp, .melody:
      let half = laneW * (role == .melody ? 0.3 : (role == .arp ? 0.22 : 0.26)) * (it.accent ? 1.25 : 1) * pop
      let cy = baseY - lift - half
      // stem and shadow on the floor
      if lift > 2 {
        var stem = Path()
        stem.move(to: CGPoint(x: x, y: baseY))
        stem.addLine(to: CGPoint(x: x, y: cy + half))
        g.stroke(stem, with: .color(col(role.color, 0.35 * a)), lineWidth: max(1, k.px * 0.6))
        let sh = CGRect(x: x - half * 0.8, y: baseY - half * 0.18, width: half * 1.6, height: half * 0.36)
        g.fill(Path(ellipseIn: sh), with: .color(col(role.color, 0.28 * a)))
      }
      gem(&g, x, cy, half, base, a, it.glow, k)
    }

    // a halo on what is about to be, or has just been, struck
    if it.glow > 0.12 {
      var add = g
      add.blendMode = .plusLighter
      let rad = max(laneW * 0.75, 6)
      let cy = role.isLifted ? baseY - lift - laneW * 0.26 : baseY
      add.fill(
        Path(ellipseIn: CGRect(x: x - rad, y: cy - rad * 0.7, width: rad * 2, height: rad * 1.4)),
        with: .radialGradient(
          Gradient(colors: [col(role.color, 0.5 * it.glow * a), col(role.color, 0)]),
          center: CGPoint(x: x, y: cy), startRadius: 0, endRadius: rad))
    }
  }

  static func block(
    _ g: inout GraphicsContext, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
    _ c: ScopeColor, _ a: Double, _ glow: Double, _ k: Kit
  ) {
    let r = CGRect(
      x: snap(x - w / 2, k.px), y: snap(y - h / 2, k.px), width: max(k.px * 2, snap(w, k.px)),
      height: max(k.px * 2, snap(h, k.px)))
    bevel(&g, r, c, a, glow, k)
  }

  /// A bevelled pixel block: lit top, shaded right and bottom, a bright core.
  static func bevel(
    _ g: inout GraphicsContext, _ r: CGRect, _ c: ScopeColor, _ a: Double, _ glow: Double, _ k: Kit
  ) {
    guard r.width > 0, r.height > 0 else { return }
    g.fill(Path(r), with: .color(col(c, a)))
    let e = max(1, min(k.px * 2, r.height / 4))
    g.fill(
      Path(CGRect(x: r.minX, y: r.minY, width: r.width, height: e)),
      with: .color(col(StageMinecraftPainter.shade(c, 1.35), a)))
    g.fill(
      Path(CGRect(x: r.minX, y: r.maxY - e, width: r.width, height: e)),
      with: .color(col(StageMinecraftPainter.shade(c, 0.6), a)))
    g.fill(
      Path(CGRect(x: r.maxX - e, y: r.minY + e, width: e, height: max(0, r.height - 2 * e))),
      with: .color(col(StageMinecraftPainter.shade(c, 0.74), a)))
    if r.width > 8 * k.px, r.height > 4 * k.px {
      let core = r.insetBy(dx: r.width * 0.3, dy: r.height * 0.32)
      g.fill(Path(core), with: .color(col(mix(c, white, 0.5 + 0.4 * glow), a * 0.85)))
    }
  }

  /// A faceted gem: left/top face lit, right/bottom dark, a white glint.
  static func gem(
    _ g: inout GraphicsContext, _ x: Double, _ cy: Double, _ half: Double, _ c: ScopeColor,
    _ a: Double, _ glow: Double, _ k: Kit
  ) {
    let hh = max(k.px * 2, snap(half, k.px))
    let top = CGPoint(x: snap(x, k.px), y: snap(cy - hh * 1.15, k.px))
    let bottom = CGPoint(x: top.x, y: snap(cy + hh * 1.15, k.px))
    let left = CGPoint(x: snap(x - hh, k.px), y: snap(cy, k.px))
    let right = CGPoint(x: snap(x + hh, k.px), y: left.y)
    let mid = CGPoint(x: top.x, y: left.y)
    var whole = Path()
    whole.move(to: top)
    whole.addLine(to: right)
    whole.addLine(to: bottom)
    whole.addLine(to: left)
    whole.closeSubpath()
    g.fill(whole, with: .color(col(c, a)))
    var lit = Path()
    lit.move(to: top)
    lit.addLine(to: left)
    lit.addLine(to: mid)
    lit.closeSubpath()
    g.fill(lit, with: .color(col(StageMinecraftPainter.shade(c, 1.4), a)))
    var dark = Path()
    dark.move(to: mid)
    dark.addLine(to: right)
    dark.addLine(to: bottom)
    dark.closeSubpath()
    g.fill(dark, with: .color(col(StageMinecraftPainter.shade(c, 0.62), a)))
    g.stroke(whole, with: .color(col(mix(c, white, 0.5), a * 0.9)), lineWidth: max(1, k.px * 0.7))
    if hh >= k.px * 3 {
      let s = max(k.px, snap(hh * 0.28, k.px))
      g.fill(
        Path(CGRect(x: top.x - hh * 0.3 - s / 2, y: top.y + hh * 0.55, width: s, height: s)),
        with: .color(col(white, a * (0.6 + 0.4 * glow))))
    }
  }

  // MARK: effects

  static func drawBurst(
    _ g: inout GraphicsContext, _ b: StageHighwayBurst, _ hw: StageHighway, _ k: Kit
  ) {
    let f = hw.frame
    let a = b.age
    let fade = max(0, 1 - a)
    let laneW = 2 * f.halfW * HighwayFrame.laneHalf
    let role = b.role
    let c = role.color
    let v = 0.6 + 0.4 * b.velocity
    switch role {
    case .kick:
      // shockwave: rings spreading across the highway at the strike line, flattened by perspective
      for i in 0..<(k.low ? 1 : 3) {
        let r = a - Double(i) * 0.14
        guard r > 0 else { continue }
        let rx = f.halfW * (0.15 + 1.25 * r)
        let ry = rx * 0.17
        let rect = CGRect(x: f.cx - rx, y: f.strikeY - ry, width: rx * 2, height: ry * 2)
        g.stroke(
          Path(ellipseIn: rect),
          with: .color(col(mix(c, white, 0.35 * (1 - r)), pow(1 - r, 1.6) * v)),
          lineWidth: max(1, k.px * (4 * (1 - r) + 1)))
      }
      g.fill(
        Path(ellipseIn: CGRect(x: f.cx - f.halfW, y: f.strikeY - f.halfW * 0.16, width: f.halfW * 2, height: f.halfW * 0.32)),
        with: .radialGradient(
          Gradient(colors: [col(c, 0.5 * pow(fade, 2) * v), col(c, 0)]),
          center: CGPoint(x: f.cx, y: f.strikeY), startRadius: 0, endRadius: f.halfW))
    case .snare:
      // lightning up the lane
      let flicker = a < 0.12 ? 1 : (Int(a * 16) % 2 == 0 ? 0.85 : 0.4)
      let x0 = f.screenX(lane: HighwayFrame.laneCenter(b.lane), z: 0)
      let topY = f.screenY(z: 26)
      let segs = k.low ? 6 : 10
      var bolt = Path()
      bolt.move(to: CGPoint(x: x0, y: f.strikeY))
      var fork: CGPoint?
      for i in 1...segs {
        let t = Double(i) / Double(segs)
        let y = f.strikeY + (topY - f.strikeY) * t
        let sway = (HighwayNoise.value(b.seed, i, 1) * 2 - 1) * laneW * 0.45 * (1 - t * 0.5)
        let p = CGPoint(x: x0 + sway * (i == segs ? 0.3 : 1), y: y)
        bolt.addLine(to: p)
        if i == 4 { fork = p }
      }
      if let fork {
        let dir = HighwayNoise.value(b.seed, 90, 0) > 0.5 ? 1.0 : -1.0
        bolt.move(to: fork)
        bolt.addLine(to: CGPoint(x: fork.x + dir * laneW * 0.5, y: fork.y - (f.strikeY - topY) * 0.08))
        bolt.addLine(to: CGPoint(x: fork.x + dir * laneW * 0.8, y: fork.y - (f.strikeY - topY) * 0.15))
      }
      let al = fade * flicker * v
      g.stroke(bolt, with: .color(col(c, 0.28 * al)), style: StrokeStyle(lineWidth: k.px * 7, lineJoin: .miter))
      g.stroke(bolt, with: .color(col(c, 0.75 * al)), style: StrokeStyle(lineWidth: k.px * 3, lineJoin: .miter))
      g.stroke(bolt, with: .color(col(white, al)), style: StrokeStyle(lineWidth: max(1, k.px * 1.2), lineJoin: .miter))
      g.fill(
        Path(ellipseIn: CGRect(x: x0 - laneW * 0.7, y: f.strikeY - laneW * 0.25, width: laneW * 1.4, height: laneW * 0.5)),
        with: .radialGradient(
          Gradient(colors: [col(white, 0.7 * al), col(c, 0)]), center: CGPoint(x: x0, y: f.strikeY),
          startRadius: 0, endRadius: laneW * 0.7))
    case .hat:
      // sparkles: little plus-shaped stars thrown up and out
      let x0 = f.screenX(lane: HighwayFrame.laneCenter(b.lane), z: 0)
      let n = k.low ? 3 : 7
      for i in 0..<n {
        let ang = -Double.pi / 2 + (HighwayNoise.value(b.seed, i, 1) - 0.5) * 2.3
        let sp = (0.5 + HighwayNoise.value(b.seed, i, 2)) * laneW * 0.9
        let t = a
        let px = x0 + cos(ang) * sp * t
        let py = f.strikeY + sin(ang) * sp * t * 1.1 + t * t * laneW * 0.5
        let len = max(k.px, laneW * 0.07 * (1 - t) + k.px)
        let al = fade * (0.55 + 0.45 * HighwayNoise.value(b.seed, i, 3))
        var star = Path()
        star.move(to: CGPoint(x: px - len, y: py))
        star.addLine(to: CGPoint(x: px + len, y: py))
        star.move(to: CGPoint(x: px, y: py - len))
        star.addLine(to: CGPoint(x: px, y: py + len))
        g.stroke(star, with: .color(col(mix(c, white, 0.5), al)), lineWidth: max(1, k.px))
      }
    case .bass:
      // a ripple that rolls out along the floor, and the lane's floor lit (laneGlow)
      let x0 = f.screenX(lane: HighwayFrame.laneCenter(b.lane), z: 0)
      let rx = laneW * (0.45 + 1.1 * a)
      let rect = CGRect(x: x0 - rx, y: f.strikeY - rx * 0.16, width: rx * 2, height: rx * 0.32)
      g.stroke(
        Path(ellipseIn: rect), with: .color(col(c, pow(fade, 1.4) * v)),
        lineWidth: max(1, k.px * (3 * fade + 1)))
    case .harmony, .arp, .melody:
      // a ring and shards at the gem's height
      let x0 = f.screenX(lane: HighwayFrame.laneCenter(b.lane), z: 0)
      let cy = f.strikeY - b.lift * f.liftHeight - laneW * 0.26
      let size = laneW * (0.3 + 0.95 * a) * (role == .melody ? 1.15 : 0.9)
      g.stroke(
        diamond(CGRect(x: x0 - size, y: cy - size * 1.15, width: size * 2, height: size * 2.3)),
        with: .color(col(mix(c, white, 0.3), pow(fade, 1.3) * v)),
        lineWidth: max(1, k.px * (3 * fade + 1)))
      let n = k.low ? 2 : (role == .arp ? 3 : 5)
      for i in 0..<n {
        let ang = -Double.pi / 2 + (HighwayNoise.value(b.seed, i, 5) - 0.5) * 2.6
        let sp = (0.5 + HighwayNoise.value(b.seed, i, 6)) * laneW * 0.8
        let sx = x0 + cos(ang) * sp * a
        let sy = cy + sin(ang) * sp * a - a * laneW * 0.3
        let s = max(k.px, snap(laneW * 0.07 * fade, k.px))
        g.fill(
          Path(CGRect(x: snap(sx, k.px), y: snap(sy, k.px), width: s, height: s)),
          with: .color(col(mix(c, white, 0.4), fade)))
      }
      // a light shaft down to the floor
      if b.lift > 0.08 {
        var shaft = Path()
        shaft.move(to: CGPoint(x: x0, y: cy))
        shaft.addLine(to: CGPoint(x: x0, y: f.strikeY))
        g.stroke(shaft, with: .color(col(c, 0.5 * fade * fade)), lineWidth: max(1, k.px * 2))
      }
    }
  }

  // MARK: hud

  static func drawHUD(_ gc: inout GraphicsContext, _ hw: StageHighway, _ k: Kit, _ dim: Double) {
    let f = hw.frame
    let hs = k.hs
    var g = gc
    g.opacity = max(0.55, dim)
    let m = k.scene.mood
    let accent = mix(m.grid, white, 0.3)

    // deck chip and section, top left of the highway
    let chipX = f.cx - f.halfW
    let chipY = f.y + 14 * hs
    let chip = CGRect(x: chipX, y: chipY, width: 62 * hs, height: 20 * hs)
    g.fill(Path(chip), with: .color(col(mix(m.grid, ScopeColor(r: 0, g: 0, b: 0), 0.55), 0.85)))
    g.stroke(Path(chip), with: .color(col(accent, 0.9)), lineWidth: max(1, k.px))
    text(&g, "DECK \(hw.deck)", at: CGPoint(x: chip.midX, y: chip.midY), size: 11 * hs, color: .white)
    let section = hw.section.isEmpty ? "LOOP" : hw.section.uppercased()
    text(
      &g, section, at: CGPoint(x: chip.maxX + 8 * hs, y: chip.midY), size: 11 * hs,
      color: col(accent), anchor: .leading)
    text(
      &g, "BAR \(hw.bar)  \(Int(hw.tempo.rounded())) BPM",
      at: CGPoint(x: f.cx + f.halfW, y: chip.midY), size: 10 * hs,
      color: Color.white.opacity(0.55), anchor: .trailing, weight: .regular)

    // lane names under the receptors
    let laneW = 2 * f.halfW * HighwayFrame.laneHalf
    if laneW >= 34 {
      for (i, role) in HighwayRole.lanes.enumerated() {
        text(
          &g, role.title, at: CGPoint(x: f.screenX(lane: HighwayFrame.laneCenter(i), z: 0), y: f.strikeY + 26 * hs),
          size: min(9.5 * hs, laneW * 0.2), color: col(role.color, 0.85), weight: .semibold)
      }
    }

    // combo
    let comboY = f.strikeY + 66 * hs
    let comboColor = mix(white, gold, hw.starActive)
    text(&g, "COMBO", at: CGPoint(x: f.cx, y: comboY - 24 * hs), size: 9.5 * hs, color: Color.white.opacity(0.6), weight: .semibold)
    text(
      &g, "\(hw.combo)", at: CGPoint(x: f.cx, y: comboY + 4 * hs), size: 34 * hs,
      color: col(comboColor), glow: col(mix(m.grid, gold, hw.starActive)))
    if hw.multiplier > 1 {
      let mc = CGRect(x: f.cx + 46 * hs + CGFloat(String(hw.combo).count) * 9 * hs, y: comboY - 8 * hs, width: 38 * hs, height: 20 * hs)
      g.fill(Path(mc), with: .color(col(mix(HighwayRole.melody.color, gold, hw.starActive), 0.9)))
      text(&g, "x\(hw.multiplier)", at: CGPoint(x: mc.midX, y: mc.midY), size: 13 * hs, color: .black)
    }

    // star meter: a stack of pixel cells up the left rail
    let cells = 12
    let cellH = max(4, 9 * hs)
    let mx = f.cx - f.halfW - 26 * hs
    let myBottom = f.strikeY - 6 * hs
    let lit = Int((hw.star * Double(cells)).rounded(.down))
    for i in 0..<cells {
      let r = CGRect(x: mx, y: myBottom - Double(i + 1) * (cellH + k.px), width: 12 * hs, height: cellH)
      let on = i < lit
      let c = mix(HighwayRole.snare.color, gold, Double(i) / Double(cells - 1))
      g.fill(Path(r), with: .color(on ? col(c, hw.starActive > 0.1 ? 1 : 0.9) : Color.white.opacity(0.08)))
    }
    text(
      &g, "STAR", at: CGPoint(x: mx + 6 * hs, y: myBottom + 9 * hs), size: 8.5 * hs,
      color: col(hw.starActive > 0.1 ? gold : white, 0.8), weight: .semibold)
    if hw.starActive > 0.15 {
      let blink = 0.7 + 0.3 * sin(k.scene.now * 14)
      text(
        &g, "STAR POWER", at: CGPoint(x: f.cx, y: comboY + 34 * hs),
        size: 15 * hs, color: col(gold, hw.starActive * blink), glow: col(gold))
    }

    if !hw.playing {
      let on = Int(k.scene.now * 1.5) % 2 == 0
      if on {
        text(
          &g, "PAUSE", at: CGPoint(x: f.cx, y: f.y + f.h * 0.46), size: 22 * hs,
          color: Color.white.opacity(0.9), glow: .white)
      }
    }
  }

  // MARK: crt

  static func drawCRT(_ gc: inout GraphicsContext, _ k: Kit) {
    let w = k.size.width
    let h = k.size.height
    // scanlines: one dark line per three points (per px * 3)
    let pitch = max(3, k.px * 3)
    var lines = Path()
    var y = 0.0
    while y < h {
      lines.addRect(CGRect(x: 0, y: y, width: w, height: max(1, k.px * 0.9)))
      y += pitch
    }
    gc.fill(lines, with: .color(Color.black.opacity(0.17)))
    // vignette
    let r = hypot(w, h) / 2
    gc.fill(
      Path(CGRect(x: 0, y: 0, width: w, height: h)),
      with: .radialGradient(
        Gradient(stops: [
          .init(color: Color.black.opacity(0), location: 0.55),
          .init(color: Color.black.opacity(0.5), location: 1),
        ]), center: CGPoint(x: w / 2, y: h / 2), startRadius: 0, endRadius: r))
  }
}
