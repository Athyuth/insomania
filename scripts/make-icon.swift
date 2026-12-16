import AppKit

// Draws the app icon: a sleepy cat lying down, eyes half open.
let out = CommandLine.arguments[1]
func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor { NSColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a) }
func p(_ x: Double, _ y: Double) -> NSPoint { NSPoint(x: x, y: y) }

// In the manner of Apple's own icons: a system-colour gradient and one plain white symbol.
func draw() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    let top = rgb(255, 196, 46), bottom = rgb(240, 130, 16)   // cat's-eye amber, light to deep
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = rgb(0, 0, 0, 0.25); shadow.shadowBlurRadius = 24; shadow.shadowOffset = NSSize(width: 0, height: -12); shadow.set()
    bottom.setFill(); tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: bottom, ending: top)!.draw(in: tile, angle: 90)

    let white = NSColor.white, ink = rgb(122, 62, 8)
    func shape(_ path: NSBezierPath, _ fill: NSColor, round: Double = 0) {
        fill.setFill(); path.fill()
        if round > 0 { fill.setStroke(); path.lineWidth = round; path.lineJoinStyle = .round; path.stroke() }
    }
    func stroke(_ path: NSBezierPath, _ color: NSColor, _ width: Double) {
        color.setStroke(); path.lineWidth = width; path.lineCapStyle = .round; path.stroke()
    }

    // Body, lying down
    let body = NSBezierPath(); body.move(to: p(430, 270)); body.line(to: p(744, 270))
    body.curve(to: p(590, 572), controlPoint1: p(880, 290), controlPoint2: p(830, 576))
    body.curve(to: p(430, 480), controlPoint1: p(510, 570), controlPoint2: p(450, 535)); body.close()
    shape(body, rgb(255, 255, 255, 0.78), round: 12)
    // Tail along the front
    let tail = NSBezierPath(); tail.move(to: p(778, 352)); tail.curve(to: p(555, 280), controlPoint1: p(790, 262), controlPoint2: p(680, 268))
    stroke(tail, ink, 82); stroke(tail, white, 58)

    // Head with ears, a thin gap separating it from the body
    let head = NSBezierPath(ovalIn: NSRect(x: 194, y: 262, width: 348, height: 300))
    stroke(head, ink, 26)
    for s in [-1.0, 1.0] {
        let ear = NSBezierPath(); ear.move(to: p(368 + s*171, 428)); ear.line(to: p(368 + s*150, 628)); ear.line(to: p(368 + s*36, 548)); ear.close()
        shape(ear, white, round: 30)
    }
    shape(head, white)

    // Half-open eyes and a small nose
    for x in [296.0, 440.0] {
        let eye = NSBezierPath(); eye.appendArc(withCenter: p(x, 424), radius: 44, startAngle: 180, endAngle: 360); eye.close()
        shape(eye, ink)
        let lid = NSBezierPath(); lid.move(to: p(x - 50, 424)); lid.line(to: p(x + 50, 424))
        stroke(lid, ink, 18)
    }
    let nose = NSBezierPath(); nose.move(to: p(352, 356)); nose.line(to: p(384, 356)); nose.line(to: p(368, 340)); nose.close()
    shape(nose, ink, round: 10)

    // Z's
    for (x, y, w) in [(540.0, 626.0, 46.0), (624, 686, 62), (724, 752, 82)] {
        let z = NSBezierPath(); z.move(to: p(x, y + w)); z.line(to: p(x + w, y + w)); z.line(to: p(x, y)); z.line(to: p(x + w, y))
        z.lineJoinStyle = .round; stroke(z, white, w * 0.22)
    }
}

for (name, px) in [("16x16",16),("16x16@2x",32),("32x32",32),("32x32@2x",64),("128x128",128),("128x128@2x",256),("256x256",256),("256x256@2x",512),("512x512",512),("512x512@2x",1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: Double(px) / 1024); t.concat()
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
