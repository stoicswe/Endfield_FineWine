// Sends scroll events to one process only, over the point (x, y) of the screen (top-left
// origin): wheel-events <pid> <x> <y>. Needs the Accessibility permission for whatever runs it.
// What it sends, with a pause after each part, and what runtime patch 0115 makes of it:
//   1. three clicks of a wheel with clicks, each the size macOS gives a quick turn (8 lines):
//      three steps of +120;
//   2. a trackpad gesture of 100 points upward in ten events (began, changed..., ended):
//      +360 in all, in steps of 120;
//   3. that gesture's momentum, 300 points in thirty events: nothing.
import CoreGraphics
import Foundation
let args = CommandLine.arguments
let pid = pid_t(args[1])!, at = CGPoint(x: Double(args[2])!, y: Double(args[3])!)

func post(_ e: CGEvent) { e.location = at; e.postToPid(pid); usleep(16000) }

// CGScrollPhase values (the field holds these, not NSEventPhase).
let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4

for _ in 0..<3 {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 8, wheel2: 0, wheel3: 0)!
    e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 8)
    post(e)
    usleep(150000)
}
usleep(1500000)

for i in 0..<10 {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 10, wheel2: 0, wheel3: 0)!
    e.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: 10)
    e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? began : changed)
    post(e)
}
let end = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0)!
end.setIntegerValueField(.scrollWheelEventScrollPhase, value: ended)
post(end)

for i in 0..<30 {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 10, wheel2: 0, wheel3: 0)!
    e.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: 10)
    e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: i == 0 ? 1 : (i == 29 ? 3 : 2))
    post(e)
}
