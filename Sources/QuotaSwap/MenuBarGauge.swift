import AppKit

/// The menu bar label: one row per usage window with its name, the percentage used and a
/// small bar. The tick on the bar marks how much of the window has passed, so the time left
/// reads off the bar; the exact reset time is in the menu.
enum MenuBarGauge {
    struct Line {
        let title: String
        let used: Double?  // percent
        let elapsed: Double?  // 0...1, nil before the window starts
    }

    enum Level { case normal, fast, full }

    static func lines(_ usage: Usage, now: Date = Date()) -> [Line] {
        func line(_ title: String, _ window: UsageWindow?, _ length: TimeInterval) -> Line {
            Line(title: title, used: window?.utilization,
                 elapsed: elapsedFraction(resetsAt: window?.resetsAt, length: length, now: now))
        }
        return [line("5h", usage.fiveHour, 5 * 3600), line("Wk", usage.sevenDay, 7 * 86400)]
    }

    /// Full at 100%; fast when usage runs more than 5 points ahead of the clock, as in the menu.
    static func level(_ line: Line) -> Level {
        guard let used = line.used else { return .normal }
        if used >= 100 { return .full }
        return Pace(usedPercent: used, elapsed: line.elapsed) == .over ? .fast : .normal
    }

    static func accessibilityText(_ lines: [Line]) -> String {
        lines.map { "\($0.title == "Wk" ? "Week" : $0.title) \(percent($0.used)) used" }.joined(separator: ", ")
    }

    // Layout, in points.
    static let height: CGFloat = 22
    static let rowHeight: CGFloat = 10.5
    static let gap: CGFloat = 4
    static let barWidth: CGFloat = 24
    static let barHeight: CGFloat = 3.5
    static let tickSize = NSSize(width: 1.2, height: 7.5)
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)

    /// A template image while nothing needs attention, so the menu bar tints it like its other
    /// items. With a warning color it can't be a template, so it picks black or white from the
    /// appearance it is drawn in.
    static func image(_ lines: [Line]) -> NSImage {
        let labelWidth = lines.map { textWidth($0.title) }.max() ?? 0
        let percentWidth = textWidth("100%")
        let barX = ceil(labelWidth + gap + percentWidth + gap)
        let size = NSSize(width: barX + barWidth, height: height)
        let template = lines.allSatisfy { level($0) == .normal }

        let image = NSImage(size: size, flipped: true) { _ in
            let dark = !template && NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let fg: NSColor = dark ? .white : .black
            let top = (height - rowHeight * CGFloat(lines.count)) / 2
            for (i, line) in lines.enumerated() {
                let mid = top + rowHeight * (CGFloat(i) + 0.5)
                let color = self.color(level(line), dark: dark) ?? fg
                draw(line.title, x: 0, mid: mid, color: fg.withAlphaComponent(0.6))
                let text = percent(line.used)
                draw(text, x: barX - gap - textWidth(text), mid: mid, color: color)

                let bar = NSRect(x: barX, y: mid - barHeight / 2, width: barWidth, height: barHeight)
                fg.withAlphaComponent(dark ? 0.28 : 0.22).setFill()
                NSBezierPath(roundedRect: bar, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
                if let used = line.used, used > 0 {
                    var fill = bar
                    fill.size.width = max(barHeight, barWidth * min(used, 100) / 100)
                    color.setFill()
                    NSBezierPath(roundedRect: fill, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
                }
                if let elapsed = line.elapsed {
                    let x = min(max(barX + barWidth * elapsed - tickSize.width / 2, barX), barX + barWidth - tickSize.width)
                    fg.setFill()
                    NSRect(x: x, y: mid - tickSize.height / 2, width: tickSize.width, height: tickSize.height).fill()
                }
            }
            return true
        }
        image.isTemplate = template
        image.cacheMode = .never  // redraw for the appearance it lands in
        return image
    }

    private static func color(_ level: Level, dark: Bool) -> NSColor? {
        switch level {
        case .normal: return nil
        case .fast: return dark ? NSColor(srgbRed: 1, green: 0.624, blue: 0.039, alpha: 1)  // #FF9F0A
                                : NSColor(srgbRed: 0.698, green: 0.314, blue: 0, alpha: 1)  // #B25000
        case .full: return dark ? NSColor(srgbRed: 1, green: 0.271, blue: 0.227, alpha: 1)  // #FF453A
                                : NSColor(srgbRed: 0.843, green: 0, blue: 0.082, alpha: 1)  // #D70015
        }
    }

    private static func textWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Draws text with its digits centered on `mid` (in the image's flipped coordinates).
    private static func draw(_ text: String, x: CGFloat, mid: CGFloat, color: NSColor) {
        let baseline = mid + font.capHeight / 2
        (text as NSString).draw(at: NSPoint(x: x, y: baseline - font.ascender),
                                withAttributes: [.font: font, .foregroundColor: color])
    }
}
