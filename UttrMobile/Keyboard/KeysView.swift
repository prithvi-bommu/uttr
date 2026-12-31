import SwiftUI
import UIKit

/// The QWERTY keys. SwiftUI draws them; one UIKit view underneath the fingers
/// handles touches, so fast typing with two thumbs does not lose letters.
struct KeysView: View {
    let typing: TypingModel

    var body: some View {
        GeometryReader { proxy in
            let layout = typing.layout(in: proxy.size)
            ZStack(alignment: .topLeading) {
                ForEach(layout.keys, id: \.kind) { key in
                    KeyCap(key: key, typing: typing)
                        .frame(width: key.frame.width, height: key.frame.height)
                        .offset(x: key.frame.minX, y: key.frame.minY)
                }
                ForEach(layout.keys.filter(showsBalloon), id: \.kind) { key in
                    balloon(key, width: proxy.size.width)
                }
                TouchSurface(layout: layout, typing: typing)
            }
        }
    }

    private func showsBalloon(_ key: PlacedKey) -> Bool {
        if case .character = key.kind { typing.pressed.contains(key.kind) } else { false }
    }

    /// The pressed letter, larger, above the finger.
    @ViewBuilder private func balloon(_ key: PlacedKey, width: CGFloat) -> some View {
        if case .character(let character) = key.kind {
            let size = CGSize(width: key.frame.width + 18, height: key.frame.height + 8)
            Text(typing.label(character))
                .font(.system(size: 32))
                .frame(width: size.width, height: size.height)
                .background {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(KeyboardColors.balloon)
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                }
                .offset(
                    x: min(max(2, key.frame.midX - size.width / 2), width - size.width - 2),
                    y: key.frame.minY - size.height - 2)
                .accessibilityHidden(true)
        }
    }
}

private struct KeyCap: View {
    let key: PlacedKey
    let typing: TypingModel

    private var isPressed: Bool { typing.pressed.contains(key.kind) }

    var body: some View {
        face
            .foregroundStyle(isAction ? .white : .primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 6).fill(color).shadow(color: .black.opacity(0.28), radius: 0, y: 1)
            }
            .accessibilityElement()
            .accessibilityLabel(spokenName)
            .accessibilityAddTraits(.isKeyboardKey)
            .accessibilityAction { typing.tap(key.kind) }
    }

    @ViewBuilder private var face: some View {
        switch key.kind {
        case .character(let character): Text(typing.label(character)).font(.system(size: 23))
        case .space: Text("space").font(.callout)
        case .enter: Text(typing.traits.returnLabel).font(.callout).lineLimit(1).minimumScaleFactor(0.7)
        case .delete: Image(systemName: isPressed ? "delete.left.fill" : "delete.left").font(.body)
        case .shift: Image(systemName: shiftSymbol).font(.body)
        case .page(let page): Text(Self.label(page)).font(.callout).lineLimit(1).minimumScaleFactor(0.7)
        case .nextKeyboard: Image(systemName: "globe").font(.body)
        }
    }

    private var isAction: Bool { key.kind == .enter && typing.traits.returnLabel != "return" }

    private var color: Color {
        switch key.kind {
        case .character: KeyboardColors.key
        case .space: isPressed ? KeyboardColors.function : KeyboardColors.key
        case .enter where isAction: .blue
        case .shift where typing.shift != .off: KeyboardColors.key
        default: isPressed ? KeyboardColors.key : KeyboardColors.function
        }
    }

    private var shiftSymbol: String {
        switch typing.shift {
        case .off: "shift"
        case .on: "shift.fill"
        case .locked: "capslock.fill"
        }
    }

    private static func label(_ page: KeyPage) -> String {
        switch page {
        case .letters: "ABC"
        case .numbers: "123"
        case .symbols: "#+="
        }
    }

    private var spokenName: String {
        switch key.kind {
        case .character(let character): Self.spokenNames[character] ?? typing.label(character)
        case .space: "space"
        case .enter: typing.traits.returnLabel
        case .delete: "delete"
        case .shift: typing.shift == .locked ? "caps lock on" : typing.shift == .on ? "shift on" : "shift"
        case .page(.letters): "letters"
        case .page(.numbers): "numbers"
        case .page(.symbols): "symbols"
        case .nextKeyboard: "next keyboard"
        }
    }

    private static let spokenNames = [
        ".": "period", ",": "comma", "?": "question mark", "!": "exclamation mark",
        "'": "apostrophe", "-": "hyphen", "@": "at sign", "\"": "quotation mark",
        "/": "slash", ":": "colon", ";": "semicolon", "(": "left parenthesis", ")": "right parenthesis",
        "\u{2022}": "bullet", "~": "tilde", "^": "caret", "|": "vertical bar", "\\": "backslash", "_": "underscore",
    ]
}

private struct TouchSurface: UIViewRepresentable {
    let layout: KeyLayout
    let typing: TypingModel

    func makeUIView(context: Context) -> KeyTouchView {
        let view = KeyTouchView()
        view.isMultipleTouchEnabled = true
        // iOS ignores touches on fully clear parts of a keyboard.
        view.backgroundColor = UIColor(white: 1, alpha: 0.005)
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: KeyTouchView, context: Context) {
        view.layout = layout
        view.typing = typing
    }

    static func dismantleUIView(_ view: KeyTouchView, coordinator: ()) { view.typing?.releaseAll() }
}

/// A second finger going down types the first finger's key right away, so
/// letters come out in the order they were pressed.
private final class KeyTouchView: UIView {
    var layout: KeyLayout?
    weak var typing: TypingModel?
    private var active: [UITouch: KeyKind] = [:]

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            for (earlier, kind) in active where !Self.isHeld(kind) {
                active[earlier] = nil
                typing?.up(kind)
            }
            // Typing the earlier key can change the page, so ask afresh.
            guard let kind = (typing?.layout(in: bounds.size) ?? layout)?.key(at: touch.location(in: self))?.kind
            else { continue }
            active[touch] = kind
            UIDevice.current.playInputClick()
            typing?.down(kind)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let kind = active[touch], case .character = kind,
                  let next = layout?.key(at: touch.location(in: self))?.kind, next != kind,
                  case .character = next else { continue }
            typing?.lifted(kind)
            typing?.highlight(next)
            active[touch] = next
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if let kind = active.removeValue(forKey: touch) { typing?.up(kind) }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if let kind = active.removeValue(forKey: touch) { typing?.lifted(kind) }
        }
    }

    /// Already did their work when the finger went down.
    private static func isHeld(_ kind: KeyKind) -> Bool {
        switch kind {
        case .shift, .page, .delete: true
        default: false
        }
    }
}

/// Lets `playInputClick` make the keyboard sound, if it is on in Settings.
extension UIInputView: @retroactive UIInputViewAudioFeedback {
    public var enableInputClicksWhenVisible: Bool { true }
}
