// Skriver vinduene som tilhører prosessen «Skjold» (navn, størrelse, lag), så jobbloggen viser om vinduet kom opp.
import CoreGraphics
import Foundation

let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
var found = 0
for w in list where (w[kCGWindowOwnerName as String] as? String) == "Skjold" {
    let name = w[kCGWindowName as String] as? String ?? "(uten navn)"
    let bounds = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let layer = w[kCGWindowLayer as String] as? Int ?? -1
    let onscreen = w[kCGWindowIsOnscreen as String] as? Bool ?? false
    let width = bounds["Width"] as? Double ?? 0
    let height = bounds["Height"] as? Double ?? 0
    print("VINDU: «\(name)» \(Int(width))x\(Int(height)) lag \(layer) synlig \(onscreen)")
    found += 1
}
print("VINDUER: \(found)")
