import AppKit
let output = CommandLine.arguments[1]
let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()
NSColor(calibratedRed: 0.08, green: 0.13, blue: 0.18, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 220, yRadius: 220).fill()
let rows = [".......##.......", "......#AA#......", ".......##.......", "....########....", "...#BBBBBBBB#...", "..#BBCCCCCCBB#..", "..#BC......CB#..", "..#BC.E..E.CB#..", "..#BC......CB#..", "..#BCCCCCCCCB#..", "...#BBBBBBBB#...", "....##BB##......", "...#ABBBBA#.....", "...###..###....."]
for (y, row) in rows.enumerated() {
    for (x, code) in row.enumerated() {
        let color: NSColor
        switch code {
        case "#": color = NSColor(calibratedRed: 0.04, green: 0.09, blue: 0.12, alpha: 1)
        case "A", "E": color = .systemMint
        case "B": color = NSColor(calibratedRed: 0.25, green: 0.57, blue: 0.62, alpha: 1)
        case "C": color = NSColor(calibratedRed: 0.67, green: 0.90, blue: 0.89, alpha: 1)
        default: continue
        }
        color.setFill(); NSRect(x: 128 + x * 48, y: 824 - y * 48, width: 48, height: 48).fill()
    }
}
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
