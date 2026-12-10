// Moves the mouse over one process's window only, without moving the Mac's cursor:
// mouse-moves <pid> <x> <y> <count>. Mouse-moved events from (x, y) to the right, 4 points at a
// time, every 10 ms, posted to that process. macOS gives them to the program as mouse events but
// not to GameController, which reads the mouse itself (tests/runtime/raw-mouse.c).
import CoreGraphics
import Foundation
let args = CommandLine.arguments
let pid = pid_t(args[1])!, x = Double(args[2])!, y = Double(args[3])!, count = Int(args[4])!
for i in 0..<count {
    let point = CGPoint(x: x + Double(i % 50) * 4, y: y)
    let e = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)!
    e.setIntegerValueField(.mouseEventDeltaX, value: i % 50 == 0 ? -196 : 4)
    e.setIntegerValueField(.mouseEventDeltaY, value: 0)
    e.postToPid(pid)
    usleep(10000)
}
