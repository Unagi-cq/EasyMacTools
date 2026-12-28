import Foundation

enum SwitcherCardSize: String, CaseIterable, Identifiable {
    case low, medium, high

    var id: Self { self }
    var title: String {
        switch self {
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }

    func width(showsPreviews: Bool) -> CGFloat {
        switch self {
        case .low: return showsPreviews ? 182 : 152
        case .medium: return showsPreviews ? 270 : 211
        case .high: return showsPreviews ? 410 : 280
        }
    }

    var compactHeight: CGFloat {
        switch self {
        case .low: return 80
        case .medium: return 86
        case .high: return 94
        }
    }
}

enum SwitcherTitles {
    // The longest shared prefix of any distinct title occurs with a sorted neighbor.
    static func abbreviated(_ titles: [String]) -> [String: String] {
        let sorted = Set(titles).sorted()
        var offsets: [String: Int] = [:]
        for (left, right) in zip(sorted, sorted.dropFirst()) {
            let count = zip(left, right).prefix { $0 == $1 }.count
            guard count >= 3 else { continue }
            for title in [left, right] where count > offsets[title, default: 0] {
                offsets[title] = count
            }
        }
        return offsets.reduce(into: [:]) { result, item in
            let suffix = item.key.dropFirst(item.value)
            if !suffix.isEmpty { result[item.key] = "…" + suffix }
        }
    }
}

struct SwitcherPanelLayout: Equatable {
    static let shadowInset: CGFloat = 7
    static let gridPadding: CGFloat = 12
    static let cardSpacing: CGFloat = 9
    static let cardPadding: CGFloat = 10
    static let titleHeight: CGFloat = 30
    static let titleSpacing: CGFloat = 8

    let selectionHeight: CGFloat
    let panelSize: CGSize
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let previewHeight: CGFloat
    let columnCount: Int
    let rowCount: Int
    let visibleRows: Int
    let showsPreviews: Bool

    var scrolls: Bool { visibleRows < rowCount }

    init(visibleSize: CGSize, windowCount: Int, showsPreviews: Bool, size: SwitcherCardSize = .medium) {
        self.showsPreviews = showsPreviews
        let edge = 2 * (Self.shadowInset + Self.gridPadding)
        let availableWidth = max(1, min(1700, visibleSize.width - 44) - edge)
        let totalHeight = max(1, visibleSize.height - 44 - edge)
        let footer: CGFloat = size == .low && windowCount > 1 && totalHeight >= 150 ? 44 : 0
        selectionHeight = footer
        let availableHeight = totalHeight - footer
        let count = max(1, windowCount)
        let gap = Self.cardSpacing
        let preferredWidth = size.width(showsPreviews: showsPreviews)
        let titleAndInsets = Self.titleHeight + 2 * Self.cardPadding + Self.titleSpacing

        func columns(fitting width: CGFloat) -> Int {
            min(count, max(1, Int((availableWidth + gap) / (width + gap))))
        }

        func measure(columns: Int) -> (width: CGFloat, height: CGFloat, preview: CGFloat, rows: Int, visible: Int) {
            let gaps = CGFloat(columns - 1) * gap
            let width = max(1, min(preferredWidth, floor((availableWidth - gaps) / CGFloat(columns))))
            let preview = showsPreviews && windowCount > 0
                ? max(1, min(floor((width - 2 * Self.cardPadding) * 0.62), availableHeight - titleAndInsets))
                : 0
            let height = preview > 0 ? titleAndInsets + preview : min(availableHeight, size.compactHeight)
            let rows = (count - 1) / columns + 1
            let visible = min(rows, max(1, Int((availableHeight + gap) / (height + gap))))
            return (width, height, preview, rows, visible)
        }

        // Preserve the chosen size where possible. Use extra columns if a
        // modest reduction can fit the entire list on the current display.
        var columnCount = columns(fitting: preferredWidth)
        var measured = measure(columns: columnCount)
        if measured.visible < measured.rows {
            let maximum = columns(fitting: preferredWidth * 0.70)
            var best = measured.visible * columnCount
            for previousCount in columnCount..<maximum {
                let candidate = previousCount + 1
                let alternative = measure(columns: candidate)
                if alternative.visible == alternative.rows || alternative.visible * candidate > best {
                    columnCount = candidate
                    measured = alternative
                    best = alternative.visible * candidate
                }
                if measured.visible == measured.rows { break }
            }
        }

        self.columnCount = columnCount
        cardWidth = measured.width
        cardHeight = measured.height
        previewHeight = measured.preview
        rowCount = measured.rows
        visibleRows = measured.visible
        panelSize = CGSize(width: cardWidth * CGFloat(columnCount) + gap * CGFloat(columnCount - 1) + edge,
                           height: cardHeight * CGFloat(visibleRows) + gap * CGFloat(visibleRows - 1) + edge + footer)
    }
}
