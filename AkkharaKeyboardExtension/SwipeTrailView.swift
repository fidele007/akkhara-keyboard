//
//  SwipeTrailView.swift
//  AkkharaKeyboardExtension
//
//  The QuickPath-style ink trail drawn under the finger while swipe typing:
//  full width at the fingertip, tapering to nothing as each point ages, so the
//  tail chases the finger and, after lift, shrinks back into the last point.
//  Each finger has its own trail: two thumbs never draw a line between them.
//

import UIKit

final class SwipeTrailView: UIView {

    // Tuned by eye against the iOS 26 keyboard.
    private let inkLifetime: CFTimeInterval = 0.3
    /// The colourful trail stays whole and fades out slowly instead.
    private let colourfulLifetime: CFTimeInterval = 1.5
    private var lifetime: CFTimeInterval { colourful ? colourfulLifetime : inkLifetime }
    private let headWidth: CGFloat = 9
    private let colour = UIColor.systemBlue.withAlphaComponent(0.55)

    /// Hue steps along the path, one colour per `colourSpan` points of travel.
    private let palette: [UIColor] = [.systemBlue, .systemRed, .systemGreen, .systemYellow, .systemOrange]
    private let colourSpan: CGFloat = 40
    private var colourful = false

    private struct Stroke {
        var points: [(point: CGPoint, time: CFTimeInterval, distance: CGFloat)] = []
        var travelled: CGFloat = 0
    }
    /// One stroke per finger, keyed by the key that finger touched down on.
    private var strokes: [ObjectIdentifier: Stroke] = [:]
    private var displayLink: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Extend `finger`'s trail. Points already in a trail keep ageing, so there is
    /// no explicit "end": once the finger lifts the trail drains by itself.
    func add(_ newPoints: [CGPoint], finger: ObjectIdentifier) {
        let now = CACurrentMediaTime()
        if strokes.isEmpty { colourful = SharedStore.colourfulSwipeTrail }
        var stroke = strokes[finger] ?? Stroke()
        var last = stroke.points.last?.point
        for point in newPoints {
            if let last { stroke.travelled += hypot(point.x - last.x, point.y - last.y) }
            last = point
            stroke.points.append((point, now, stroke.travelled))
        }
        strokes[finger] = stroke
        guard displayLink == nil else { return }
        // The link retains its target; `tick` invalidates it once the trail
        // has drained, which breaks the cycle.
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Drop every trail at once (the swipe was cancelled, not finished).
    func clear() {
        strokes = [:]
        tick()
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        for key in Array(strokes.keys) {
            strokes[key]?.points.removeAll { now - $0.time >= lifetime }
            if strokes[key]?.points.isEmpty == true { strokes[key] = nil }
        }
        if strokes.isEmpty {
            displayLink?.invalidate()
            displayLink = nil
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let now = CACurrentMediaTime()
        context.setLineCap(.round)
        if colourful {
            // ponytail: overlapping round caps double the alpha at joints, faintly; fine at this fade.
            context.setLineWidth(6)
            for stroke in strokes.values where stroke.points.count > 1 {
                let points = stroke.points
                for i in 1..<points.count {
                    let life = 1 - (now - points[i - 1].time) / lifetime
                    context.setAlpha(0.85 * CGFloat(max(life, 0)))
                    context.setStrokeColor(palette[Int(points[i].distance / colourSpan) % palette.count].cgColor)
                    context.move(to: points[i - 1].point)
                    context.addLine(to: points[i].point)
                    context.strokePath()
                }
            }
            return
        }
        // Opaque round-capped segments composited as one translucent layer, so
        // the overlapping caps at each joint don't darken into beads.
        context.setAlpha(colour.cgColor.alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setStrokeColor(colour.withAlphaComponent(1).cgColor)
        for stroke in strokes.values where stroke.points.count > 1 {
            let points = stroke.points
            for i in 1..<points.count {
                let life = 1 - (now - points[i - 1].time) / lifetime
                context.setLineWidth(headWidth * CGFloat(max(life, 0)))
                context.move(to: points[i - 1].point)
                context.addLine(to: points[i].point)
                context.strokePath()
            }
        }
        context.endTransparencyLayer()
    }
}
