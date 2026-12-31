import Foundation

enum KeyKind: Hashable, Sendable {
    case character(String)
    case space
    case enter
    case delete
    case shift
    case page(KeyPage)
    case nextKeyboard
}

enum KeyPage: Sendable {
    case letters
    case numbers
    case symbols
}

struct PlacedKey: Hashable, Sendable {
    let kind: KeyKind
    let frame: CGRect
}

/// Where the keys go, matching the iPhone's own US keyboard.
struct KeyLayout: Equatable {
    static let gap: CGFloat = 6
    static let margin: CGFloat = 3

    private(set) var rows: [[PlacedKey]] = []
    private let rowHeight: CGFloat

    var keys: [PlacedKey] { rows.flatMap(\.self) }

    /// `extras` are keys beside the space bar, such as @ for an email field.
    init(page: KeyPage, extras: [String] = [], showsGlobe: Bool = false, size: CGSize) {
        rowHeight = size.height / 4
        let gap = Self.gap
        let unit = (size.width - 2 * Self.margin - 9 * gap) / 10
        guard unit > 0 else { return }
        let rowGap = rowHeight * 0.22
        let height = rowHeight

        func place(_ keys: [(KeyKind, CGFloat)], row: Int, from start: CGFloat) -> [PlacedKey] {
            var x = start
            return keys.map { kind, width in
                defer { x += width + gap }
                return PlacedKey(kind: kind, frame: CGRect(
                    x: x, y: CGFloat(row) * height + rowGap / 2, width: width, height: height - rowGap))
            }
        }
        /// A row of characters in the middle of the keyboard.
        func centered(_ characters: String, row: Int, width: CGFloat) -> [PlacedKey] {
            let count = CGFloat(characters.count)
            let total = count * width + (count - 1) * gap
            return place(characters.map { (.character(String($0)), width) }, row: row, from: (size.width - total) / 2)
        }

        let content = Self.content(page)
        let side = unit * 1.33
        let third = centered(content.third, row: 2, width: page == .letters ? unit : unit * 1.4 + gap * 0.4)
        rows = [
            centered(content.first, row: 0, width: unit),
            centered(content.second, row: 1, width: unit),
            place([(content.left, side)], row: 2, from: Self.margin) + third
                + place([(.delete, side)], row: 2, from: size.width - Self.margin - side),
        ]

        var bottom: [(KeyKind, CGFloat)] = [(.page(page == .letters ? .numbers : .letters), unit * 1.33)]
        if showsGlobe { bottom.append((.nextKeyboard, unit * 1.33)) }
        let end = unit * 2.4
        let used = bottom.map(\.1).reduce(0, +) + end + CGFloat(extras.count) * unit
        let gaps = CGFloat(bottom.count + extras.count + 1) * gap
        bottom.append((.space, size.width - 2 * Self.margin - used - gaps))
        bottom += extras.map { (.character($0), unit) }
        bottom.append((.enter, end))
        rows.append(place(bottom, row: 3, from: Self.margin))
    }

    /// The nearest key, so a tap between keys still types something.
    func key(at point: CGPoint) -> PlacedKey? {
        guard !rows.isEmpty else { return nil }
        let row = rows[min(rows.count - 1, max(0, Int(point.y / rowHeight)))]
        return row.min { distance($0, point.x) < distance($1, point.x) }
    }

    private func distance(_ key: PlacedKey, _ x: CGFloat) -> CGFloat {
        max(key.frame.minX - x, x - key.frame.maxX, 0)
    }

    private struct Content {
        let first: String
        let second: String
        let left: KeyKind
        let third: String
    }

    private static func content(_ page: KeyPage) -> Content {
        switch page {
        case .letters: Content(first: "qwertyuiop", second: "asdfghjkl", left: .shift, third: "zxcvbnm")
        case .numbers: Content(first: "1234567890", second: "-/:;()$&@\"", left: .page(.symbols), third: ".,?!'")
        case .symbols: Content(first: "[]{}#%^*+=", second: "_\\|~<>\u{20AC}\u{A3}\u{A5}\u{2022}",
                               left: .page(.numbers), third: ".,?!'")
        }
    }
}
