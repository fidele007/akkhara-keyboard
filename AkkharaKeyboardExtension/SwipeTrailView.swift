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

    /// Colours the path blends through, one per `colourSpan` points of travel (same as Android).
    private let palette: [(r: CGFloat, g: CGFloat, b: CGFloat)] = [
        (33, 150, 243), (244, 67, 54), (76, 175, 80), (255, 193, 7), (255, 152, 0)].map { ($0.0 / 255, $0.1 / 255, $0.2 / 255) }
    private let colourSpan: CGFloat = 56

    private func colour(at distance: CGFloat) -> UIColor {
        let f = distance / colourSpan, i = Int(f) % palette.count, t = f - floor(f)
        let a = palette[i], b = palette[(i + 1) % palette.count]
        return UIColor(red: a.r + (b.r - a.r) * t, green: a.g + (b.g - a.g) * t, blue: a.b + (b.b - a.b) * t, alpha: 1)
    }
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

    private struct Sample { var point: CGPoint; var life: CGFloat; var distance: CGFloat }

    /// The stroke's points with a Catmull-Rom curve fitted through them, a sample every few points.
    private func smoothed(_ points: [(point: CGPoint, time: CFTimeInterval, distance: CGFloat)], now: CFTimeInterval) -> [Sample] {
        func life(_ i: Int) -> CGFloat { CGFloat(max(1 - (now - points[i].time) / lifetime, 0)) }
        var out: [Sample] = []
        for i in 1..<points.count {
            let p0 = points[max(i - 2, 0)].point, p1 = points[i - 1].point, p2 = points[i].point, p3 = points[min(i + 1, points.count - 1)].point
            let steps = min(max(Int(hypot(p2.x - p1.x, p2.y - p1.y) / 3), 1), 8)
            for k in 0..<steps {
                let t = CGFloat(k) / CGFloat(steps), t2 = t * t, t3 = t2 * t
                func axis(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                    0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (3 * b - a - 3 * c + d) * t3)
                }
                out.append(Sample(point: CGPoint(x: axis(p0.x, p1.x, p2.x, p3.x), y: axis(p0.y, p1.y, p2.y, p3.y)),
                                  life: life(i - 1) + (life(i) - life(i - 1)) * t,
                                  distance: points[i - 1].distance + (points[i].distance - points[i - 1].distance) * t))
            }
        }
        out.append(Sample(point: points[points.count - 1].point, life: life(points.count - 1), distance: points[points.count - 1].distance))
        return out
    }

    /// Round-capped opaque segments, `extra` wider than the ribbon, their colours drifting toward the head.
    private func ribbon(_ samples: [Sample], extra: CGFloat, now: CFTimeInterval, in context: CGContext) {
        for i in 1..<samples.count where samples[i].life > 0.01 {
            context.setLineWidth(extra + 10 * samples[i].life)
            context.setStrokeColor(colour(at: samples[i].distance + now * 40).cgColor)
            context.move(to: samples[i - 1].point)
            context.addLine(to: samples[i].point)
            context.strokePath()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let now = CACurrentMediaTime()
        context.setLineCap(.round)
        if colourful {
            // One opaque ribbon through a Catmull-Rom curve of the touch samples, thick at the
            // fingertip and thinning to nothing with age (so no alpha, and no beads where the
            // round caps overlap), over two soft halos that are each composited once.
            for stroke in strokes.values where stroke.points.count > 1 {
                let samples = smoothed(stroke.points, now: now)
                for (extra, alpha) in [(14.0, 0.10), (7.0, 0.18)] as [(CGFloat, CGFloat)] {
                    context.setAlpha(alpha)
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                    ribbon(samples, extra: extra, now: now, in: context)
                    context.endTransparencyLayer()
                }
                context.setAlpha(1)
                ribbon(samples, extra: 0, now: now, in: context)
                if let head = samples.last, head.life > 0.9 {
                    context.setAlpha(0.35)
                    context.setFillColor(colour(at: head.distance + now * 40).cgColor)
                    context.fillEllipse(in: CGRect(x: head.point.x - 12, y: head.point.y - 12, width: 24, height: 24))
                    context.setAlpha(1)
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
