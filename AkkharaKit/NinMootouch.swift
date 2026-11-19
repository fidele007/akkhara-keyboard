//
//  NinMootouch.swift
//  AkkharaKit
//
//  One finger contact as Nintype's Mootouch records it (research/nintype-port-spec.md, "Touch
//  recording", "Visit points", "Release", "Slowness", "Dampening", "Finger collisions").
//  Driven by NinReplay: record() per touch event (moves cut into 4 px steps), update() per
//  60 Hz frame, markReleased() on lift. Force presses ("twerks") are not modelled: our touches
//  carry no force, as on devices without 3D Touch.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

final class NinTouch {
    let board: NinBoard
    let id: Int
    var points: [NinPoint] = []        // +0x2d0 visit points
    var keyPoints: [NinPoint] = []     // +0x2e8 key-change points
    var discarded: [NinPoint] = []     // +0x2f? unimportant points dropped on release
    var samples: [(t: Double, p: CGPoint)] = []   // +0x328 raw samples
    var hand = 0                       // +0x140
    var island = -1                    // +0x130
    var startedWithSearch = false      // +0x141
    var index = 0                      // +0x118

    var start = 0.0                    // +0x150
    var end = 0.0                      // +0x168
    var released = false               // +0x158
    var startPos = CGPoint.zero        // +0x180
    var current = CGPoint.zero         // +0x188
    var lag = CGPoint.zero             // +0x194 (chase 0.2)
    var smooth = CGPoint.zero          // +0x1b4 (chase 0.67)
    // Each chase is two-stage (MTDC chase @+0x184): the middle value chases the finger, the position the middle.
    var lagMid = CGPoint.zero          // +0x1a4
    var smoothMid = CGPoint.zero       // +0x1c4
    /// +0x1d4: a 3D chase that starts 5 key widths above the board at touch-down and settles to it;
    /// stationary dwell counts only while it barely moves (so not while it is still landing).
    var land = (x: CGFloat(0), y: CGFloat(0), z: CGFloat(0)), landMid = (x: CGFloat(0), y: CGFloat(0), z: CGFloat(0))
    var moved = false                  // +0x318 bit 52
    var totalUnits: Float = 0          // +0x178
    var keyUnits: Float = 0            // +0x17c
    var currentKey = -1

    // speed window (pushPixMovementFrame)
    private var frames: [(dt: Float, pxps: Float)] = []
    private var recInit = false
    private var recPos = CGPoint.zero
    private var recTime = 0.0
    private var spdNow: Float = 0      // +0x2a0
    private var top: Float = 0         // +0x298
    private var progress: Float = 0    // +0x2b0
    private var stopOpen = false       // +0x2bd
    private var runOpen = false        // +0x2be
    private var runStart = 0.0         // +0x2c0
    private var runID = 0              // +0x2c8
    private var sharpStop = false      // +0x2bc

    // per frame (update)
    private var frameSpeed: Float = 0  // +0x204
    private var lagDist: Float = 0     // +0x210
    private var lagChase: Float = 0    // +0x208
    private var decel = false          // +0x214

    var now = 0.0                      // __recordtime
    var dts = 1.0 / 60                 // __recorddts
    var dtf: Float { Float(dts * 60) } // __recorddtf

    init(board: NinBoard, id: Int) { self.board = board; self.id = id }

    /// RoenGL's UI scale (+0x248), which multiplies Nintype's touch thresholds (14 px between points,
    /// 4.2 / 9.8 px corner tests, 40 px tap travel). See NinBoard.uiScale.
    var u: Float { board.uiScale }

    // MARK: record

    func record(_ sample: CGPoint, fromUpdate: Bool) {
        var slowStop = false
        if !recInit {
            recPos = sample; recTime = now; recInit = true
        } else {
            let m = Float(abs(sample.x - recPos.x) + abs(sample.y - recPos.y))
            let dt = Float(now - recTime)
            if dt > 0.001 {
                frames.append((dt, Float(Int(m / dt))))
                if frames.count > 50 { frames.removeFirst(frames.count - 50) }
                let (spd, _) = oldMovements(after: -1, window: 0.05)
                if let last = keyPoints.last { last.minSpeed = min(last.minSpeed, spd) }
                let (old, oldDur) = oldMovements(after: 0.05, window: 0.09)
                spdNow = spd
                let f = dt / 0.02
                top += (spd - top) * (1 - powf(1 - (spd <= top ? 0.7 : 0.4), f))
                if old >= 900 || spd <= old + 400 || spd <= old * 1.8 || oldDur <= 0.01 {
                    if old > spd { stopOpen = false }
                } else if !stopOpen && progress < 0.15 {
                    if let q = pointClosest(to: now - 0.085) {
                        q.flags |= 0x28
                        slowStop = q === points.last
                    }
                    stopOpen = true
                }
                if old < spd { progress = 0 }
                if old <= 1000 || spd >= old * 0.52 {
                    if runOpen, now - runStart > 0.04 { runOpen = false }
                } else {
                    if !runOpen { runOpen = true; runStart = now; runID += 1 }
                    if let q = pointClosest(to: now - 0.025) {
                        q.flags |= 0x48
                        q.runID = runID
                        q.ratio = min(q.ratio, spd / old)
                        progress = 1
                    }
                }
                if spd < 140, spd < top * 0.25 {
                    slowStop = true
                    sharpStop = true
                    progress = 1
                }
                recPos = sample; recTime = now
            }
        }
        let keyChanged = updateCurrentKey(sample)
        end = now
        current = sample
        if points.isEmpty {
            startPos = sample; lag = sample; smooth = sample; lagMid = sample; smoothMid = sample
            land = (sample.x, sample.y, CGFloat(board.keyW) * -5); landMid = (sample.x, sample.y, 0)
        }
        driftKeyPoint()
        if keyChanged { pushPoint(keyChange: true) }
        if points.isEmpty {
            let p = pushPoint(keyChange: false)
            p.flags |= 0x1800
            return
        }
        if points.count == 1 {
            if hypot(points[0].anchor.x - sample.x, points[0].anchor.y - sample.y) >= CGFloat(14 * u) {
                let p = pushPoint(keyChange: false)
                p.determineDirection(prev: points[points.count - 2])
            }
            return
        }
        let L = points[points.count - 1], Q = points[points.count - 2].p
        let a = hypot(L.anchor.x - Q.x, L.anchor.y - Q.y)
        let b = hypot(L.p.x - Q.x, L.p.y - Q.y)
        let c = hypot(L.far.x - Q.x, L.far.y - Q.y)
        let dv = CGVector(dx: sample.x - Q.x, dy: sample.y - Q.y)
        let d = hypot(dv.dx, dv.dy)
        let dir = unit(L.anchor.x - Q.x, L.anchor.y - Q.y)
        let off = Float(dv.dy * dir.dx - dv.dx * dir.dy)   // imag(dv * conj(dir))
        let k = max(L.age / -0.28 + 1.7, 0.45)
        let e = Float(hypot(current.x - lag.x, current.y - lag.y))
        if d < a - 3 { L.flags |= 0x100 }
        if slowStop { L.flags |= a > 5.6 ? 0x98 : 0x18 }
        if e < 22.4 * u && decel { L.flags |= 0x80 }
        if abs(off) < 9.8 * k * u && c < d { L.far = sample }
        let p: NinPoint
        if 4.2 * k * u <= abs(off) || b >= d || L.flags & 0x80 != 0 {
            if L.flags & 0x100 == 0, hypot(L.p.x - sample.x, L.p.y - sample.y) < CGFloat(14 * k * u) { return }
            let v = CGVector(dx: L.far.x - L.p.x, dy: L.far.y - L.p.y)
            if Float(hypot(v.dx, v.dy)) > 0.1 * u {
                let s1 = unit(sample.x - L.p.x, sample.y - L.p.y), s2 = unit(v.dx, v.dy)
                if s1.dx * s2.dx + s1.dy * s2.dy < 0 { L.p = L.far }
            }
            p = pushPoint(keyChange: false)
        } else {
            p = L
            L.p = sample
            L.pTime = now
            updateLastAccuracy()
        }
        if let i = points.firstIndex(where: { $0 === p }), i > 0 { p.determineDirection(prev: points[i - 1]) }
    }

    /// getOldPixMovementsAfterFor: mean px/s over `window` seconds of frames, skipping the most recent `after`.
    private func oldMovements(after: Float, window: Float) -> (Float, Float) {
        var skipped: Float = 0, dur: Double = 0, sum: Double = 0
        for fr in frames.reversed() {
            if skipped <= after { skipped += fr.dt; continue }
            dur += Double(fr.dt); sum += Double(fr.dt * fr.pxps)
            if Double(window) < dur { break }
        }
        guard dur >= 0.001 else { return (0, 0) }
        let w = max(Double(window), dur)
        return (Float(sum / w), Float(w))
    }

    /// findPointClosestToTime_WhileRecording.
    private func pointClosest(to t: Double) -> NinPoint? {
        guard !points.isEmpty else { return nil }
        var best: NinPoint?, bestD = Float(9999), turn: Float = 0
        var i = points.count - 1
        while i >= 0 {
            let q = points[i]
            let ref = i == points.count - 1 ? end : q.focusEnd
            let dd = Float(abs(t - ref))
            if best == nil || dd < bestD { best = q; bestD = dd }
            if i >= 2, i < points.count - 1 {
                q.syncAngle(prev: points[i - 1], next: points[i + 1])
                turn += q.angle
                if turn > 20 { break }
            }
            i -= 1
        }
        return best
    }

    private func updateCurrentKey(_ p: CGPoint) -> Bool {
        let k = board.keyAt(p)
        defer { currentKey = k }
        return k != currentKey && k >= 0
    }

    private func driftKeyPoint() {
        guard let ck = keyPoints.last, ck.key >= 0 else { return }
        let c = board.keyCentres[ck.key]
        if hypot(current.x - c.x, current.y - c.y) < hypot(ck.p.x - c.x, ck.p.y - c.y) {
            ck.p = current; ck.winEnd = now; ck.winStart = now; ck.focusStart = now
        }
    }

    // MARK: pushPointEx

    @discardableResult
    func pushPoint(keyChange: Bool) -> NinPoint {
        var prevBase = current
        if let last = (keyChange ? keyPoints : points).last {
            prevBase = last.p
            last.exit = lag
            last.focusEnd = now
            last.flags &= ~0x1000
        }
        let p = NinPoint(touch: self)
        p.minSpeed = spdNow
        p.anchor = current; p.p = current; p.far = current
        let first = (keyChange ? keyPoints : points).isEmpty
        p.entry = first ? current : lag; p.exit = p.entry      // a list's first point starts at the finger
        p.base = first ? current : prevBase
        p.winEnd = now; p.winStart = now; p.focusStart = now; p.pTime = now
        p.flags |= 0x1000
        p.key = currentKey
        p.hand = hand
        if keyChange { p.flags |= 0x2000 }
        if keyChange { keyPoints.append(p) } else { points.append(p) }
        if !keyChange { updateLastAccuracy() }
        let list = keyChange ? keyPoints : points
        if list.count >= 2 {
            let q = list[list.count - 2]
            if list.count > 2 { q.syncAngle(prev: list[list.count - 3], next: list[list.count - 1]) }
            if q.focusStart < 0 { q.focusStart = q.focusEnd }
            q.syncScores()
            q.syncLeadPoints()
            if keyChange { genTraversal(q) }
        }
        return p
    }

    private func updateLastAccuracy() {
        guard let L = points.last else { return }
        if points.count == 1 { L.radius = 67; return }
        if L.flags & 0x100 != 0 { return }
        let r = ninSgnPow(lagDist * 0.03125, 0.6) * 32
        L.radius = max(min(L.radius, r), 44)
    }

    // MARK: update (per frame)

    func update() {
        if !moved {
            if points.count >= 2 || Float(hypot(startPos.x - current.x, startPos.y - current.y)) > board.keyW * 0.3 { moved = true }
        }
        record(current, fromUpdate: true)
        let prevSmooth = smooth
        let f67 = CGFloat(1 - powf(0.33, dtf)), f20 = CGFloat(1 - powf(0.8, dtf))
        smooth = CGPoint(x: smooth.x + (smoothMid.x - smooth.x) * f67, y: smooth.y + (smoothMid.y - smooth.y) * f67)
        smoothMid = CGPoint(x: smoothMid.x + (current.x - smoothMid.x) * f67, y: smoothMid.y + (current.y - smoothMid.y) * f67)
        let prevLand = land
        land = (land.x + (landMid.x - land.x) * f67, land.y + (landMid.y - land.y) * f67, land.z + (landMid.z - land.z) * f67)
        landMid = (landMid.x + (current.x - landMid.x) * f67, landMid.y + (current.y - landMid.y) * f67, landMid.z * (1 - f67))
        let landMoved = Float(sqrt(pow(land.x - prevLand.x, 2) + pow(land.y - prevLand.y, 2) + pow(land.z - prevLand.z, 2)))
        lag = CGPoint(x: lag.x + (lagMid.x - lag.x) * f20, y: lag.y + (lagMid.y - lag.y) * f20)
        lagMid = CGPoint(x: lagMid.x + (current.x - lagMid.x) * f20, y: lagMid.y + (current.y - lagMid.y) * f20)
        frameSpeed = Float(hypot(smooth.x - prevSmooth.x, smooth.y - prevSmooth.y))
        let prevChase = lagChase
        lagDist = Float(hypot(lag.x - current.x, lag.y - current.y))
        lagChase += (lagDist - lagChase) * (1 - powf(0.2, dtf))
        decel = lagChase < prevChase
        if let L = points.last {
            L.age += Float(dts)
            if landMoved < board.keyW * 0.012 { L.stillDwell += Float(dts) }
            let slow = max((2.5 - frameSpeed) / 2.5, 0)
            if (slow > 0.25) != L.slowNow {
                L.slowNow = slow > 0.25
                if slow > 0.25 { L.focusStart = now }
            }
            L.dwell += Float(dts) * slow
        }
        updateLastAccuracy()
    }

    // MARK: traversals (Moopad::genTraversal / addTraversal)

    static let speedForgive = NinCurve([(0.5, 1), (0.7, 0.95), (1, 0.9), (1.5, 0.8), (2, 0.7), (3, 0.65)])
    static let dwellSharpen = NinCurve([(0, 1), (0.1, 1.15), (0.2, 1.3), (0.33, 1.9), (0.5, 3)])

    private func xForgiven(_ key: CGPoint, _ pt: CGPoint, moving: Bool, heading: CGVector, f: Float) -> Float {
        var vx = Float(pt.x - key.x), vy = Float(pt.y - key.y)
        if moving {
            if abs(f - 1) > 0.01 {
                let along = Float(heading.dx) * vx + Float(heading.dy) * vy
                vx -= (1 - f) * along * Float(heading.dx)
                vy -= (1 - f) * along * Float(heading.dy)
            }
            vx /= 1.3
        }
        let dz = board.keyH * 0.3
        if vy > 0 { vy -= min(vy, dz) } else { vy += min(-vy, dz) }
        return hypotf(vx, vy)
    }

    func genTraversal(_ p: NinPoint) {
        p.travs.removeAll()
        p.travCache.removeAll()
        if !p.isKeyChange {
            if p.important { for k in board.keyCentres.indices { addTraversal(p, k) } }
        } else if p.key >= 0 {
            addTraversal(p, p.key)
        }
        p.travs.sort { $0.score < $1.score }
    }

    private func addTraversal(_ p: NinPoint, _ k: Int) {
        let key = board.keyCentres[k]
        let f: Float = p.important ? NinTouch.speedForgive(p.speed) : 1
        let heading = p.leadDir
        let moving = p.important
        let mid1 = CGPoint(x: p.base.x + 0.8 * (p.p.x - p.base.x), y: p.base.y + 0.8 * (p.p.y - p.base.y))
        let mid2 = CGPoint(x: p.base.x + 1.15 * (p.p.x - p.base.x), y: p.base.y + 1.15 * (p.p.y - p.base.y))
        let d0 = xForgiven(key, p.p, moving: moving, heading: heading, f: f)
        let d1 = xForgiven(key, mid1, moving: moving, heading: heading, f: f)
        let d2 = xForgiven(key, mid2, moving: moving, heading: heading, f: f)
        var best = d0
        if d1 < d0 { best = d0 * 0.3 + d1 * 0.7 }
        if d2 < d0 { best = d0 * 0.3 + d2 * 0.7 }
        var mult: Float = 1
        if p.important {
            let d3 = xForgiven(key, p.anchor, moving: true, heading: heading, f: f)
            if d3 < best { best = best * 0.5 + d3 * 0.5 }
            mult = p.flags & 0x1800 == 0x1800 ? 0.77 : 1   // only a touch's first point while it is also the last
        }
        let d4 = xForgiven(key, p.lead1, moving: p.important, heading: heading, f: f)
        let dist = mult * min(best, d4)
        if dist >= 160 { return }
        var s: Float
        if !p.isKeyChange {
            s = max(0, (p.radius - dist) / p.radius)
            if p.stillDwell > 0.06 { s = powf(s, NinTouch.dwellSharpen(p.stillDwell - 0.06)) }
            s *= p.importance
            if s <= 0.1 { return }
        } else {
            let ux = Float(key.x - p.p.x) / board.keyW, uy = Float(key.y - p.p.y) / board.keyH
            s = max(1.5, 4.5 * max(0, 1 - hypotf(ux, uy)))
        }
        p.travs.append(NinTrav(key: k, pos: key, score: s))
    }

    func doGenTraversals() {
        for p in points {
            genTraversal(p)
            p.normalizeTravs(to: 6)
        }
    }

    // MARK: tap test, letter count

    func isSimpleTap() -> Bool {
        guard let first = points.first else { return true }
        if board.unitDist(startPos, current) > u * 1.2 { return false }
        var k0 = -1
        for (i, p) in points.enumerated() {
            if i == 0 {
                if p.dl > 0.1 { return false }
                k0 = p.key
            } else if p.key != k0 { return false }
        }
        let dur = Float(end - start)
        // last.p is the release position (markReleased), but the cleanup can drop that point; use current.
        return Float(hypot(first.anchor.x - current.x, first.anchor.y - current.y)) < NinTouch.tapCurve(dur) * u * 40
    }
    static let tapCurve = NinCurve([(0.07, 1), (0.1, 0.5), (0.15, 0.3), (0.2, 0.1)])

    func predictCharCount() -> Float { points.reduce(0) { $0 + $1.estimateCharCount() } }

    func averagePos() -> CGPoint {
        guard !points.isEmpty else { return current }
        let s = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.p.x, y: $0.y + $1.p.y) }
        return CGPoint(x: s.x / CGFloat(points.count), y: s.y / CGFloat(points.count))
    }

    func overlaps(_ o: NinTouch, slack: Double) -> Bool { start < o.end + slack && o.start < end + slack }
    func overlapsWith(_ o: NinTouch) -> Bool { start < o.end && o.start < end }

    // MARK: finger collisions (called from Moopad::registerSittingTouch as a released touch joins the word)

    /// checkFingerCollisionDetachmentPointsFromAnotherTouch: this touch's first point is where the finger came
    /// off another one's path rather than a letter when one of `other`'s points lies within 3 key units behind
    /// it (against the first leg, cos > 0.64) 0.02 ... 0.15 s earlier, or `other`'s last point lies straight
    /// behind it (cos > 0.965) and this touch began 0 ... 0.1 s after that point's window. Flags it 0x400.
    @discardableResult
    func checkFingerCollisionDetachment(from other: NinTouch) -> Bool {
        guard other !== self, points.count >= 2, points[0].flags & 0x200 != 0 else { return false }
        let first = points[0], P = first.p
        let back = unit(P.x - points[1].p.x, P.y - points[1].p.y)
        func hit() -> Bool { first.flags |= 0x400; first.syncScores(); return true }
        for q in other.points {
            let d = CGVector(dx: q.p.x - P.x, dy: q.p.y - P.y)
            guard Float(hypot(d.dx, d.dy)) < board.unitKey * 3 else { continue }
            let dt = first.focusStart - q.focusStart
            if dt < 0.15, dt > 0.02, dot(back, unit(d.dx, d.dy)) > 0.64 { return hit() }
        }
        if let last = other.points.last {
            let d = unit(last.p.x - P.x, last.p.y - P.y)
            let dt = first.focusStart - last.winStart
            if dot(d, back) > 0.965, dt >= 0, dt < 0.1 { return hit() }
        }
        return false
    }

    /// checkLastTouchFingerCollisionAgainst: this (released) touch's last point, a brief one (flags 0x600 ==
    /// 0x200), was dragged toward where the next finger lands when that contact is within 45 degrees of the
    /// last leg and 0 ... 0.24 s after this touch ended. Flags it 0x400.
    @discardableResult
    func checkLastTouchFingerCollision(against pos: CGPoint, at t: Double) -> Bool {
        guard points.count >= 2, let L = points.last, L.flags & 0x600 == 0x200 else { return false }
        let prev = points[points.count - 2]
        let leg = CGVector(dx: L.p.x - prev.p.x, dy: L.p.y - prev.p.y), to = CGVector(dx: pos.x - L.p.x, dy: pos.y - L.p.y)
        let a1 = atan2(leg.dy, leg.dx), a2 = atan2(to.dy, to.dx)
        var deg = abs(a2 - a1) * 180 / .pi
        if deg > 180 { deg = 360 - deg }
        guard deg <= 45, t - end >= 0, t - end <= 0.24 else { return false }
        L.flags |= 0x400; L.syncScores()
        return true
    }

    private func dot(_ a: CGVector, _ b: CGVector) -> Float { Float(a.dx * b.dx + a.dy * b.dy) }

    // MARK: release (markReleased)

    func markReleased() {
        end = now
        released = true
        finalizeSlowness()
        for (list, isKey) in [(points, false), (keyPoints, true)] {
            if let L = list.last {
                L.p = current; L.far = current      // +0x154 and +0x15c; the anchor (+0x14c) stays
                L.exit = lag
                L.focusEnd = now
                if L.focusStart < 0 { L.focusStart = L.focusEnd }
                L.syncScores(); L.syncLeadPoints()
                if isKey { genTraversal(L) }
            }
            for p in list { p.syncScores() }
        }
        refineTimingFromSamples()
        // insertArtificialVisitationPointsAndGetRidOfUnimportantPoints
        let all = points
        points = all.filter { $0.important }
        discarded = all.filter { !$0.important }
        points.last?.flags |= 0x1000
        var px: Float = 0, un: Float = 0
        var prev: NinPoint?
        for p in points {
            if let prev {
                px += Float(hypot(p.p.x - prev.p.x, p.p.y - prev.p.y)); un += board.unitDist(p.p, prev.p)
                p.pathPx = px; p.pathUnits = un
            }
            p.syncStatesOnRelease(prev: prev, board: board)
            prev = p
        }
        totalUnits = un
        syncDampening()
        for i in points.indices.dropFirst() { points[i].syncRoughness(prev: points[i - 1]) }
        doGenTraversals()
        var kp: Float = 0, ku: Float = 0
        // A key-change point's focus moves to when it was last placed (+0x198), the old one kept as previous.
        for k in keyPoints { k.focusPrev = k.focusStart; k.focusStart = k.pTime }
        for i in keyPoints.indices.dropFirst() {
            kp += Float(hypot(keyPoints[i].p.x - keyPoints[i - 1].p.x, keyPoints[i].p.y - keyPoints[i - 1].p.y))
            ku += board.unitDist(keyPoints[i].p, keyPoints[i - 1].p)
            keyPoints[i].pathPx = kp; keyPoints[i].pathUnits = ku
        }
        keyUnits = ku
    }

    /// markReleased step 4: refine each important point's focus times from the raw samples.
    private func refineTimingFromSamples() {
        let n = samples.count
        var carry = 0
        var prevP: CGPoint?
        for p in points where p.important {
            var rr: Float = 28
            if let pp = prevP { rr = min(Float(hypot(p.p.x - pp.x, p.p.y - pp.y)) * 0.5, 28) }
            var inRun = false
            var lastD = Float.greatestFiniteMagnitude
            var i = carry
            var broke = false
            while i < n {
                let d = Float(hypot(samples[i].p.x - p.p.x, samples[i].p.y - p.p.y))
                if inRun {
                    p.lastSample = i
                    carry = i
                    if d > lastD || d < 5 { broke = true; break }
                    lastD = d
                } else if d < rr {
                    if p.firstSample == -1 { p.firstSample = i }
                    let closerToPrev = prevP.map { Float(hypot($0.x - samples[i].p.x, $0.y - samples[i].p.y)) < d } ?? false
                    if !closerToPrev {
                        p.focusPrev = p.focusStart
                        p.focusStart = samples[i].t
                        p.lastSample = i
                        inRun = true
                        lastD = d
                    }
                }
                i += 1
            }
            if carry < n, !broke { carry = n }   // the scan ran out: later points search no further (as Nintype)
            prevP = p.p
        }
        for p in points where p.important {
            let lo = max(p.firstSample, 0)
            let hi = min(p.lastSample + 15, n - 1)
            guard lo <= hi else { continue }
            var best = Float(99999)
            for j in lo ... hi {
                let d = Float(hypot(samples[j].p.x - p.p.x, samples[j].p.y - p.p.y))
                if j <= p.lastSample, d < best {
                    best = d; p.nearestSample = j; p.winStart = samples[j].t; p.winEnd = samples[j].t
                }
                if d < best + 2.5 { p.winEnd = samples[j].t }
            }
            p.focusStart = max(p.focusStart, p.winStart - 0.04)
        }
    }

    // MARK: finalizeSlownessDetection

    static let slowTurn = NinCurve([(0.76, 1), (0.6, 0.6), (0.4, 0.2), (0.2, -4)])
    static let slowPath = NinCurve([(0.6, 2), (1, 1), (1.2, 0.3), (1.6, 0.2)])
    static let slowTime = NinCurve([(0.03, 2), (0.05, 1), (0.1, 0.5), (0.15, 0.3), (0.2, 0.15), (0.35, -0.5)])

    private func finalizeSlowness() {
        var byRun: [Int: NinPoint] = [:]
        for p in points where p.flags & 0x40 != 0 {
            if let q = byRun[p.runID] {
                if q.ratio < p.ratio { p.flags &= ~0x40; continue } else { q.flags &= ~0x40 }
            }
            byRun[p.runID] = p
        }
        let s = board.unitKey
        var L: Float = 0, lSlow: Float = -999, tSlow: Float = -999   // no slowdown yet: far away in path and time
        var dirSlow = CGVector.zero
        var prev: NinPoint?
        for p in points {
            var step: Float = 9999, tSince: Float = 0, dir = CGVector.zero
            if let prev {
                step = Float(hypot(p.p.x - prev.p.x, p.p.y - prev.p.y))
                L += step
                dir = unit(p.p.x - prev.p.x, p.p.y - prev.p.y)
                tSince = Float(p.focusEnd - start) - tSlow
            }
            if p.flags & 0x40 != 0 { dirSlow = dir; tSlow = Float(p.focusEnd - start); lSlow = L }
            let since = L - lSlow
            // A slow point close to the previous one stays slow unless it came within 0.05 s of the last
            // slowdown, or barely dwelt after a long dwell there.
            if p.flags & 0x10 != 0, let prev, step < 0.7 * s {
                if tSince < 0.05 || (step < 0.6 * s && prev.flags & 0x1800 == 0 && prev.stillDwell > 0.11
                                     && p.stillDwell < prev.stillDwell * 0.2) { p.flags &= ~0x10 }
            }
            if since < 1.6 * s, p.flags & 0x20 != 0 {
                var killed = true
                if !(tSince < 0.05) && !(since < 0.6 * s) {
                    let score = NinTouch.slowTurn(Float(dir.dx * dirSlow.dx + dir.dy * dirSlow.dy)) + NinTouch.slowPath(since / s) + NinTouch.slowTime(tSince)
                    killed = score > 1.9
                }
                if killed { p.flags &= ~0x20 }
            }
            prev = p
        }
        for p in points { if p.flags & 0x70 != 0 { p.flags |= 0x8 } else { p.flags &= ~0x8 } }
    }

    // MARK: syncDampeningState

    static let dC1 = NinCurve([(0.4, 0), (1, 0.3), (1.2, 0.8), (1.34, 1)])
    static let dC2 = NinCurve([(0.01, 0), (0.05, 0.2), (0.08, 0.8), (0.1, 1)])
    static let dC3 = NinCurve([(0.02, 0.05), (0.04, 0.2), (0.08, 0.5), (0.12, 0.75), (0.15, 1)])
    static let dC4 = NinCurve([(1, 6), (0.66, 1.5), (0.33, 1.1), (0, 1), (-0.5, 0.7), (-1, 0.5)])
    static let dC5 = NinCurve([(0, 1), (0.02, 0.98), (0.04, 0.96), (0.07, 0.67), (0.1, 0.4), (0.2, 0.1), (0.3, 0)])
    static let dC6 = NinCurve([(0, 1), (0.5, 0.95), (1, 0.85), (1.15, 0.5), (1.5, 0.15), (1.75, 0)])
    static let dC7 = NinCurve([(0, 0.4), (0.5, 0.75), (1, 0.89), (1.3, 0.96)])
    static let dC8 = NinCurve([(0.02, 1.9), (0.04, 1.3), (0.055, 1), (0.07, 0.8), (0.1, 0.5), (0.13, 0.25), (0.15, 0.01)])
    static let dC9 = NinCurve([(0.06, 7), (0.08, 3), (0.1, 1), (0.3, 0.5)])

    private func syncDampening() {
        var firstDone = false
        let dur = Float(end - start)
        for i in points.indices.dropFirst() {
            let q = points[i - 1], p = points[i]
            if !firstDone, q.flags & 0x800 != 0 {
                q.w490 = NinTouch.dC1(board.unitDist(q.p, p.p) / u) * NinTouch.dC2(Float(p.focusStart - q.focusStart))
                firstDone = true
            }
            let L = Float(hypot(p.p.x - q.p.x, p.p.y - q.p.y)) / board.unitKey
            let d1 = unit(q.lead1.x - q.p.x, q.lead1.y - q.p.y), d2 = unit(p.lead1.x - p.p.x, p.lead1.y - p.p.y)
            let turn = Float(d1.dx * d2.dx + d1.dy * d2.dy)
            var dt = Float(abs(p.winStart - q.winEnd))        // from the previous point's window end (+0x1b8)
            var k: Float = 1
            // A stroke from its first point straight to its last (byte +0x2cd bits 3 and 4: 0x800 then 0x1000).
            let stopToSlow = q.flags & 0x800 != 0 && p.flags & 0x1000 != 0
            if stopToSlow { dt = min(dt, dur - 0.04); k = NinTouch.dC3(dur) }
            let t = q.flags & 0x800 != 0 ? 1 : NinTouch.dC4(turn)
            let a = NinTouch.dC5(2 * dt)
            let b = NinTouch.dC6(L * k * (q.flags & 0x400 != 0 ? 0.5 : 1) / u)
            var w = powf(max(0, 1 - a * b), t)
            if p.flags & 0x10 != 0 { w = w * 0.5 + 0.5 }
            q.w498 = w; p.w494 = w
            let vx = Float(p.p.x - q.p.x) / board.keyW, vy = Float(p.p.y - q.p.y) / (board.keyH * 4)
            let m = NinTouch.dC7(k * hypotf(vx, vy) / u)
            var e = NinTouch.dC8(dt)
            if stopToSlow { e *= NinTouch.dC9(dur) }
            let v = powf(m, e)
            q.w4a0 = v; p.w49c = v
        }
    }

    // MARK: visitation (syncVisitationPoint)

    func syncVisitation() {
        for ck in keyPoints {
            ck.owner = importantClosest(to: ck)
            guard let o = ck.owner else { continue }
            ck.syncCoverage(board.clamp(o.p), board.clamp(o.anchor), board: board)
            if let t = ck.travs.first { o.associateCK(t) }
        }
        for p in points { p.syncCoverage(board.clamp(p.p), board.clamp(p.anchor), board: board) }
    }

    /// findImportantPointClosestTo: the 60 / 40 distance / time rule between consecutive important points.
    func importantClosest(to p: NinPoint) -> NinPoint? {
        var best: NinPoint?
        // Placement times (+0x198) pick the two important points around the key change; then 60 % distance,
        // 40 % focus-start time decide between them.
        for q in points where q.important {
            guard let b = best else {
                best = q
                if p.pTime < q.pTime + 0.01 { return q }
                continue
            }
            if p.pTime >= q.pTime + 0.01 { best = q; continue }
            let d1 = Float(hypot(p.p.x - b.p.x, p.p.y - b.p.y)), d2 = Float(hypot(p.p.x - q.p.x, p.p.y - q.p.y))
            let t1 = Float(abs(p.focusStart - b.focusStart)), t2 = Float(abs(p.focusStart - q.focusStart))
            let share = 0.6 * d1 / max(d1 + d2, 0.0001) + 0.4 * t1 / max(t1 + t2, 0.0001)
            return share < 0.5 ? b : q
        }
        return best
    }
}
