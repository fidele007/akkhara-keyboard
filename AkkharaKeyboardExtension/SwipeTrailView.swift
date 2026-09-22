//
//  SwipeTrailView.swift
//  AkkharaKeyboardExtension
//
//  The QuickPath-style ink trail drawn under the finger while swipe typing:
//  full width at the fingertip, tapering to nothing as each point ages, so the
//  tail chases the finger and, after lift, shrinks back into the last point.
//

import UIKit

final class SwipeTrailView: UIView {

    // Tuned by eye against the iOS 26 keyboard.
    private let lifetime: CFTimeInterval = 0.3
    private let headWidth: CGFloat = 9
    private let colour = UIColor.systemBlue.withAlphaComponent(0.55)

    private var points: [(point: CGPoint, time: CFTimeInterval)] = []
    private var displayLink: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Extend the trail. Points already in the trail keep ageing, so there is
    /// no explicit "end": once the finger lifts the trail drains by itself.
    func add(_ newPoints: [CGPoint]) {
        let now = CACurrentMediaTime()
        points += newPoints.map { ($0, now) }
        guard displayLink == nil else { return }
        // The link retains its target; `tick` invalidates it once the trail
        // has drained, which breaks the cycle.
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Drop the trail at once (the swipe was cancelled, not finished).
    func clear() {
        points = []
        tick()
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        points.removeAll { now - $0.time >= lifetime }
        if points.isEmpty {
            displayLink?.invalidate()
            displayLink = nil
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard points.count > 1, let context = UIGraphicsGetCurrentContext() else { return }
        let now = CACurrentMediaTime()
        // Opaque round-capped segments composited as one translucent layer, so
        // the overlapping caps at each joint don't darken into beads.
        context.setAlpha(colour.cgColor.alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setStrokeColor(colour.withAlphaComponent(1).cgColor)
        context.setLineCap(.round)
        for i in 1..<points.count {
            let life = 1 - (now - points[i - 1].time) / lifetime
            context.setLineWidth(headWidth * CGFloat(max(life, 0)))
            context.move(to: points[i - 1].point)
            context.addLine(to: points[i].point)
            context.strokePath()
        }
        context.endTransparencyLayer()
    }
}
