// onscreen.swift: lists the windows that are on screen right now (in the active Space), one per
// line: "<pid> <width>x<height> layer <n> <owner name>". Reads window information only; needs no
// screen-recording permission for sizes and owners.
// Usage: swift onscreen.swift [--all] [pid…]   (only those processes' windows when pids are given;
// --all lists windows in other Spaces too, marked "off")
import CoreGraphics
import Foundation

let all = CommandLine.arguments.contains("--all")
let wanted = Set(CommandLine.arguments.dropFirst().compactMap { Int($0) })
let options: CGWindowListOption = all ? [.optionAll, .excludeDesktopElements] : [.optionOnScreenOnly, .excludeDesktopElements]
let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
for window in list {
    let pid = window[kCGWindowOwnerPID as String] as? Int ?? 0
    if !wanted.isEmpty && !wanted.contains(pid) { continue }
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    let layer = window[kCGWindowLayer as String] as? Int ?? 0
    let owner = window[kCGWindowOwnerName as String] as? String ?? "?"
    let on = window[kCGWindowIsOnscreen as String] as? Bool ?? false
    print("\(pid) \(Int(bounds["Width"] ?? 0))x\(Int(bounds["Height"] ?? 0)) layer \(layer) \(owner)\(all && !on ? " off" : "")")
}
