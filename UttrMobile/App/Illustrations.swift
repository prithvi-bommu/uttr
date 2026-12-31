import SwiftUI

/// Three voices crossing, under the logo on the welcome screen.
struct VoiceWaves: View {
    private struct Strand {
        let cycles: Double
        let height: Double
        let phase: Double
        let color: Color
    }

    private static let strands = [
        Strand(cycles: 2.1, height: 25, phase: 3.1, color: Theme.hills[1]),
        Strand(cycles: 3.8, height: 21, phase: 1.7, color: Theme.figure),
        Strand(cycles: 2.8, height: 30, phase: 0, color: Theme.voice),
    ]

    var body: some View {
        Moving { time in
            Canvas { context, size in
                for (index, strand) in Self.strands.enumerated() {
                    var path = Path()
                    for x in stride(from: 2, through: size.width - 2, by: 3) {
                        let part = x / size.width
                        let drift = time * (3 - Double(index) * 0.5)
                        let angle = part * 2 * Double.pi * strand.cycles - drift + strand.phase
                        let y = size.height / 2 + sin(angle) * strand.height * sin(Double.pi * part)
                        let point = CGPoint(x: x, y: y)
                        if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    context.line(path, strand.color, width: 4)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A key whose teeth are sound bars. A check or cross appears in its ring.
struct KeyArt: View {
    let check: KeyCheck
    var scale = 1.0

    private static let teeth = [46.0, 70, 54, 74, 42]
    private var isBusy: Bool { check == .checking }

    var body: some View {
        Moving(restingTime: 0.5) { time in
            Canvas { context, _ in
                context.translateBy(x: 0, y: sin(time * 0.8) * 4)
                for (index, length) in Self.teeth.enumerated() {
                    let beat = sin(time * (isBusy ? 13 : 3.5) - Double(index) * 0.9)
                    let height = length * (0.78 + 0.22 * beat)
                    let tooth = CGRect(x: 150 + Double(index) * 24, y: 80, width: 17, height: height)
                    context.fill(Path(roundedRect: tooth, cornerRadius: 8.5), with: .color(Theme.voice))
                }
                context.line(
                    from: CGPoint(x: 118, y: 80), to: CGPoint(x: 272, y: 80), Theme.figure, width: 26)
                let ring = Path(ellipseIn: CGRect(x: 32, y: 38, width: 84, height: 84))
                context.fill(ring, with: .color(Theme.sky))
                context.stroke(ring, with: .color(Theme.figure), lineWidth: 26)
            }
        }
        .overlay(alignment: .topLeading) {
            badge.frame(width: 50, height: 50).offset(x: 49, y: 55)
        }
        .frame(width: 310, height: 164)
        .scaleEffect(scale)
        .frame(width: 310 * scale, height: 164 * scale)
        .keyframeAnimator(initialValue: 0.0, trigger: check == .rejected) { view, offset in
            view.offset(x: check == .rejected ? offset : 0)
        } keyframes: { _ in
            KeyframeTrack {
                for offset in [-9.0, 9, -9, 9, 0] { LinearKeyframe(offset, duration: 0.09) }
            }
        }
        .animation(.spring(duration: 0.45, bounce: 0.5), value: check)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var badge: some View {
        switch check {
        case .saved: Badge(symbol: "checkmark", color: Theme.good).transition(.scale)
        case .rejected: Badge(symbol: "xmark", color: Theme.badFill).transition(.scale)
        default: EmptyView()
        }
    }
}

struct Badge: View {
    let symbol: String
    let color: Color

    var body: some View {
        Circle().fill(color).overlay {
            Image(systemName: symbol).font(.system(size: 22, weight: .heavy)).foregroundStyle(.white)
        }
    }
}

/// The icon's microphone, swaying while sound ripples out. Still and silent
/// when the microphone is off.
struct MicrophoneArt: View {
    let isOn: Bool

    var body: some View {
        Moving { time in
            Canvas { context, size in
                let scale = size.height / 318
                let center = size.width / 2
                if isOn {
                    context.sound(
                        around: CGPoint(x: center, y: 98 * scale), gap: 34 * scale,
                        reach: [55, 85, 115].map { $0 * scale }, width: 10 * scale, time: time)
                }
                context.translateBy(x: center, y: size.height)
                context.rotate(by: .degrees(isOn ? sin(time * 0.9) * 3 : 0))
                context.translateBy(x: 0, y: -size.height)
                context.scaleBy(x: 1.18 * scale, y: 1.18 * scale)
                context.microphone(Theme.figure, grille: Theme.sky)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A small iPhone on which a finger turns on the two switches, over and over.
struct SwitchesArt: View {
    private static let loop = 6.0

    var body: some View {
        Moving(restingTime: 5) { time in
            let now = time.truncatingRemainder(dividingBy: Self.loop)
            Canvas { context, size in
                // On a smaller phone, shrink so that both switches show.
                let scale = min(1, size.height / 205)
                context.translateBy(x: size.width / 2 * (1 - scale), y: 0)
                context.scaleBy(x: scale, y: scale)
                let phone = CGRect(x: 6, y: 4, width: 278, height: size.height / scale + 60)
                context.fill(Path(roundedRect: phone, cornerRadius: 40), with: .color(Theme.figure))
                context.fill(
                    Path(roundedRect: phone.insetBy(dx: 10, dy: 10), cornerRadius: 31), with: .color(Theme.background))
                label("Keyboards", bold: true, x: 36, y: 50, in: context)
                context.fill(
                    Path(roundedRect: CGRect(x: 28, y: 76, width: 234, height: 122), cornerRadius: 16),
                    with: .color(Theme.card))
                context.fill(Path(CGRect(x: 44, y: 136.5, width: 218, height: 1)), with: .color(Theme.line))
                label("Uttr", x: 44, y: 107, in: context)
                label("Allow Full Access", x: 44, y: 168, in: context)
                toggle(y: 92, on: Self.ease(now, from: 1.2, to: 1.45), in: context)
                toggle(y: 153, on: Self.ease(now, from: 2.9, to: 3.15), in: context)
                finger(at: now, in: context)
            }
        }
        .frame(width: 290)
        .accessibilityElement()
        .accessibilityLabel("In Settings, under Keyboards, turn on Uttr, then Allow Full Access.")
    }

    /// 0 before `start`, 1 after `end`, smooth between.
    private static func ease(_ time: Double, from start: Double, to end: Double) -> Double {
        WaveMorph.smoothstep((time - start) / (end - start))
    }

    private func label(_ text: String, bold: Bool = false, x: Double, y: Double, in context: GraphicsContext) {
        let text = Text(text).font(.system(size: bold ? 21 : 16, weight: bold ? .bold : .regular))
            .foregroundStyle(Theme.ink)
        context.draw(text, at: CGPoint(x: x, y: y), anchor: .leading)
    }

    private func toggle(y: Double, on: Double, in context: GraphicsContext) {
        let track = Path(roundedRect: CGRect(x: 196, y: y, width: 50, height: 30), cornerRadius: 15)
        context.fill(track, with: .color(Theme.switchOff))
        context.fill(track, with: .color(Theme.good.opacity(on)))
        let knob = CGRect(x: 198.5 + 20 * on, y: y + 2.5, width: 25, height: 25)
        context.fill(Path(ellipseIn: knob), with: .color(.white))
    }

    private func finger(at now: Double, in context: GraphicsContext) {
        let arrives = Self.ease(now, from: 0, to: 0.7)
        let opacity = arrives * (1 - Self.ease(now, from: 3.4, to: 4))
        guard opacity > 0 else { return }
        let presses = [1.2, 2.9].map { max(0, 1 - abs(now - $0) / 0.25) }
        let radius = 21 * (1 - 0.25 * (presses.max() ?? 0))
        let y = 107 + 70 * (1 - arrives) + 61 * Self.ease(now, from: 1.7, to: 2.5)
        let circle = Path(ellipseIn: CGRect(x: 231 - radius, y: y - radius, width: radius * 2, height: radius * 2))
        context.fill(circle, with: .color(Theme.voice.opacity(0.35 * opacity)))
        context.stroke(circle, with: .color(Theme.voice.opacity(opacity)), lineWidth: 4)
    }
}

/// The two microphones on the home screen: singing when Uttr is ready, sunk
/// behind the hills when something is missing.
struct DuetArt: View {
    let isAwake: Bool

    var body: some View {
        Moving { time in
            Canvas { context, size in
                let left = size.width - 138
                // Awake, only the heads show above the first hill.
                let top = isAwake ? size.height - 205 : 62
                if isAwake {
                    context.sound(
                        around: CGPoint(x: left + 30, y: top + 50), gap: 54, reach: [16, 36], width: 7, time: time)
                }
                for (index, x) in [left, left + 60].enumerated() {
                    var microphone = context
                    let bob = isAwake
                        ? sin(time * (index == 0 ? 3.4 : 2.8) + Double(index)) * 5.5 : sin(time * 0.9) * 2 + 4
                    microphone.translateBy(x: x, y: top + bob)
                    microphone.scaleBy(x: 0.62, y: 0.62)
                    microphone.microphone(Theme.figure, grille: Theme.sky)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The check mark and its burst when the first dictation arrives.
struct Celebration: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    var body: some View {
        ZStack {
            ForEach(0..<8) { index in
                Capsule().fill(Theme.voice)
                    .frame(width: 5, height: 11)
                    .offset(y: isShown || reduceMotion ? -27 : -8)
                    .rotationEffect(.degrees(Double(index) * 45))
            }
            Badge(symbol: "checkmark", color: Theme.good).frame(width: 36, height: 36)
        }
        .frame(width: 66, height: 66)
        .scaleEffect(isShown || reduceMotion ? 1 : 0)
        .onAppear { withAnimation(.spring(duration: 0.6, bounce: 0.5).delay(0.5)) { isShown = true } }
        .accessibilityHidden(true)
    }
}

/// Shows the two ways to press the microphone button.
struct PressArt: View {
    let isHold: Bool

    var body: some View {
        Moving(restingTime: isHold ? 1.8 : 1) { time in
            let loop = isHold ? 3.2 : 2.4
            let part = time.truncatingRemainder(dividingBy: loop) / loop
            let grow = WaveMorph.smoothstep((part - 0.15) / (isHold ? 0.6 : 0.45))
            let fade = 1 - WaveMorph.smoothstep((part - (isHold ? 0.75 : 0.4)) / 0.2)
            let pressed = isHold ? part > 0.15 && part < 0.8 : part > 0.15 && part < 0.3
            ZStack {
                Circle().stroke(Theme.voice, lineWidth: 3)
                    .scaleEffect(0.5 + 0.5 * grow)
                    .opacity(part < 0.15 ? 0 : fade)
                Circle().fill(Theme.voice)
                    .frame(width: 22, height: 22)
                    .scaleEffect(pressed ? 0.75 : 1)
                    .animation(.snappy(duration: 0.2), value: pressed)
            }
        }
        .frame(width: 40, height: 40)
        .padding(3)
        .accessibilityHidden(true)
    }
}
