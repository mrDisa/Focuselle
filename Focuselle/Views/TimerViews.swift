import SwiftUI

struct FocusPalette {
    var phase: FocusTimer.Phase
    var dark: Bool
    var style: VisualStyle = .focuselle
    // Classic is stored under the original "focuselle" identifier.
    var isClassic: Bool { style == .focuselle }
    var daySelection: Color { accent }
    var accent: Color {
        switch style {
        case .focuselle:
            return Color(hex: dark ? 0xFFFFFF : 0x111111)
        case .classic:
            return Color(hex: phase == .focus
                ? (dark ? 0x86A591 : 0x42634F)
                : (dark ? 0x8DAEA2 : 0x426D60))
        case .midnight:
            return Color(hex: dark ? 0x58A6FF : 0x0969DA)
        }
    }

    var highlight: Color {
        switch style {
        case .focuselle:
            return Color(hex: dark ? 0xFFFFFF : 0x111111)
        case .classic:
            return Color(hex: dark
                ? (phase == .focus ? 0x2E4D3B : 0x304F45)
                : (phase == .focus ? 0xD3E0D4 : 0xD0DFD8))
        case .midnight:
            return Color(hex: dark ? 0x1F6FEB : 0x0969DA)
        }
    }

    var buttonInk: Color {
        switch style {
        case .focuselle:
            return Color(hex: dark ? 0x090909 : 0xFFFFFF)
        case .classic:
            return Color(hex: dark ? 0x15231C : 0xFFFFFF)
        case .midnight:
            return Color(hex: dark ? 0x0D1117 : 0xFFFFFF)
        }
    }

    var selectionInk: Color {
        if style == .midnight {
            return Color(hex: dark ? 0x0D1117 : 0xFFFFFF)
        }
        return buttonInk
    }

    var ink: Color {
        switch style {
        case .focuselle:
            return Color(hex: dark ? 0xFAFAFA : 0x111111)
        case .classic:
            return Color(hex: dark ? 0xF0F2F0 : 0x27352D)
        case .midnight:
            return Color(hex: dark ? 0xE6EDF3 : 0x1F2328)
        }
    }

    var background: Color {
        switch style {
        case .focuselle:
            return Color(hex: dark ? 0x000000 : 0xF3F3F3)
        case .classic:
            return Color(hex: dark ? 0x101112 : 0xF5F6F3)
        case .midnight:
            return Color(hex: dark ? 0x0D1117 : 0xF6F8FA)
        }
    }

    var panel: Color {
        switch style {
        case .focuselle:
            return Color(hex: dark ? 0x161616 : 0xFFFFFF)
        case .classic:
            return Color(hex: dark ? 0x191B1C : 0xEEF0EB)
        case .midnight:
            return Color(hex: dark ? 0x161B22 : 0xFFFFFF)
        }
    }

    var navigationBackground: Color {
        switch style {
        case .focuselle: return Color(hex: dark ? 0x090909 : 0xEBEBEB)
        case .classic, .midnight: return background
        }
    }

    var surface: Color {
        switch style {
        case .focuselle, .midnight:
            return panel
        case .classic:
            return Color.primary.opacity(dark ? 0.035 : 0.025)
        }
    }

    var border: Color {
        switch style {
        case .focuselle:
            return Color(hex: dark ? 0x303030 : 0xE0E0E0)
        case .classic:
            return Color.primary.opacity(dark ? 0.08 : 0.07)
        case .midnight:
            return Color(hex: dark ? 0x30363D : 0xD0D7DE)
        }
    }

    var secondary: Color {
        isClassic ? Color(hex: dark ? 0xB5B5B5 : 0x525252) : Color(hex: dark ? 0xB7BAB8 : 0x545956)
    }
    var muted: Color {
        isClassic ? Color(hex: dark ? 0x999999 : 0x606060) : Color(hex: dark ? 0xA1A6A3 : 0x646964)
    }
    var elevated: Color { ink.opacity(0.06) }
    var selected: Color { accent.opacity(0.12) }
    var hover: Color { ink.opacity(0.05) }
    var success: Color { accent }
    var warning: Color { Color(hex: dark ? 0xF2C680 : 0x895617) }
    var error: Color { Color(hex: dark ? 0xFFABA7 : 0xAE3530) }
    func radius(_ original: CGFloat) -> CGFloat { isClassic ? original : min(original, 12) }
    var actionShape: FocusControlShape { FocusControlShape(softRectangle: !isClassic) }
}

struct FocusControlShape: InsettableShape {
    var softRectangle: Bool
    var insetAmount: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        if softRectangle { return RoundedRectangle(cornerRadius: 8, style: .continuous).inset(by: insetAmount).path(in: rect) }
        return Capsule().inset(by: insetAmount).path(in: rect)
    }
    func inset(by amount: CGFloat) -> Self {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

extension Animation {
    static func focuselle(_ seconds: Double) -> Animation {
        .timingCurve(0.22, 1, 0.36, 1, duration: seconds)
    }
}

struct FocusPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .focuselle(0.14), value: configuration.isPressed)
    }
}

struct FocusDial: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    var body: some View {
        ZStack {
            switch state.timerFace {
            case .ring: classicFace.transition(.opacity)
            case .scale: editorialFace.transition(.opacity)
            case .minimal: minimalFace.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .focuselle(0.26), value: state.timerFace)
        .frame(width: 326, height: 326)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.text(state.phaseTitle))
        .accessibilityValue(Text(Duration.seconds(Int(state.timer.remaining.rounded(.up))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(state.locale))))
    }


    private var progressValue: CGFloat {
        CGFloat(max(0, min(1, state.progress)))
    }

    private var sharedFace: some View {
        ZStack {
            HStack(spacing: 6) {
                if !palette.isClassic {
                    Circle().fill(palette.accent).frame(width: 5, height: 5)
                }

                Text(state.text(
                    state.timer.remaining == 0
                    ? "completed" : state.phaseTitle
                ))
                .font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(palette.secondary)
            .position(x: 163, y: state.timerFace == .scale ? 119 : 96)

            Text(state.digits)
                .font(.system(size: state.timerFace == .minimal ? 86 : 70,
                              weight: .medium,
                              design: .rounded))
                .monospacedDigit()
                .tracking(-2)
                .foregroundStyle(palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: state.timerFace == .minimal ? 266 : 218, height: 102)
                .contentTransition(.identity)
                .position(x: 163, y: state.timerFace == .scale ? 180 : 163)


        }
        .frame(width: 326, height: 326)
    }

    private var editorialFace: some View {
        ZStack {
            // The scale reads from zero at the left to the full interval at the right.
            Canvas { context, _ in
                let center = CGPoint(x: 163, y: 185)
                let radius: CGFloat = 135
                let count = 60
                func point(_ fraction: CGFloat, _ distance: CGFloat) -> CGPoint {
                    let radians = (150 + fraction * 240) * .pi / 180
                    return CGPoint(x: center.x + cos(radians) * distance, y: center.y + sin(radians) * distance)
                }
                for index in 0...count {
                    let fraction = CGFloat(index) / CGFloat(count)
                    let major = index.isMultiple(of: 5)
                    let filled = fraction <= progressValue && progressValue > 0
                    var tick = Path()
                    tick.move(to: point(fraction, radius - (major ? 18 : 10)))
                    tick.addLine(to: point(fraction, radius))
                    context.stroke(tick, with: .color(filled ? palette.accent.opacity(major ? 1 : 0.62) : palette.ink.opacity(0.16)),
                                   style: StrokeStyle(lineWidth: major ? 3 : 2, lineCap: .round))
                }
                let marker = point(progressValue, radius + 10)
                let pointer = Path(ellipseIn: CGRect(x: marker.x - 4, y: marker.y - 4, width: 8, height: 8))
                context.stroke(pointer, with: .color(palette.accent), lineWidth: 2.5)
            }
            sharedFace
            HStack {
                Text("0")
                Spacer()
                Text(state.minutes(Int(state.timer.duration / 60)))
            }
            .font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(palette.secondary)
            .frame(width: 232).position(x: 163, y: 273)
        }
    }

    private var minimalFace: some View {
        ZStack {
            sharedFace

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.accent.opacity(0.12))

                Capsule()
                    .fill(palette.accent)
                    .frame(width: 132 * progressValue)
            }
            .frame(width: 132, height: 3)
            .position(x: 163, y: 266)
        }
    }

    private var classicFace: some View {
        ZStack {
            Circle()
                .fill(palette.surface)
                .overlay(
                    Circle().strokeBorder(
                        Color.white.opacity(0.06)
                    )
                )
                .padding(12)

            Circle()
                .stroke(
                    palette.accent.opacity(0.10),
                    lineWidth: 6
                )
                .padding(25)

            Circle()
                .trim(from: 0, to: progressValue)
                .stroke(
                    palette.accent,
                    style: StrokeStyle(
                        lineWidth: 6,
                        lineCap: .round
                    )
                )
                .rotationEffect(.degrees(-90))
                .padding(25)

            Circle().fill(palette.panel).frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(palette.accent, lineWidth: 3))
                .offset(y: -138).rotationEffect(.degrees(360 * progressValue))
            sharedFace
            Text(state.minutes(Int(state.timer.duration / 60)))
                .font(.system(size: 15, weight: .medium)).foregroundStyle(palette.secondary)
                .monospacedDigit().position(x: 163, y: 230)
        }
    }
}

struct TimerTransport: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    var stacked = false
    var body: some View {
        if stacked {
            VStack(spacing: 8) { actions }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }.fixedSize()
                VStack(spacing: 8) { actions }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        let done = state.timer.remaining == 0
        if !done || state.autoAdvance {
            Button { state.toggleTimer() } label: {
                Text(state.text(state.transportTitle)).fixedSize().frame(maxWidth: stacked ? .infinity : nil)
            }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true, minimumHeight: 40))
                .disabled(!state.storageReady)
        }
        if state.hasOpenInterval {
            Button { state.finishInterval() } label: {
                Text(state.text(done ? "doneAction" : "finishFocusShort")).fixedSize().frame(maxWidth: stacked ? .infinity : nil)
            }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: done && !state.autoAdvance, minimumHeight: 40))
                .disabled(!state.storageReady)
                .help(state.text(state.timer.phase == .focus ? "focusEndHelp" : "finishBreak"))
                .accessibilityLabel(state.text(done ? "doneAction" : state.timer.phase == .focus ? "finishFocusSession" : "finishBreak"))
        }
    }
}

struct MiniTimerView: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    var body: some View {
        VStack(spacing: 17) {
            Text(state.text(state.timer.remaining == 0 ? "completed" : state.phaseTitle))
                .font(.caption).foregroundStyle(.secondary)
            Text(state.digits).font(.system(size: 43, weight: .medium, design: .monospaced)).monospacedDigit()
            TimerTransport(state: state)
            if state.storageError != nil {
                Button(state.text("retryStorage")) { state.retryStorage() }.font(.caption)
                    .help(state.text("storageErrorTitle"))
            }
        }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                palette.background
            }
            .tint(palette.accent)
            .preferredColorScheme(state.theme.scheme)
            .environment(\.locale, state.locale)
    }
}

struct MenuContent: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var state: AppState
    var showMain: () -> Void
    var showMini: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Text("Focuselle").font(.headline)
            MiniTimerView(state: state).frame(height: 190)
            Divider()
            Button(state.text("openFocuselle")) {
                openWindow(id: "main")
                showMain()
            }
            Button(state.text("miniTimer"), action: showMini)
            Divider()
            ActivityMenuControls(state: state, tracker: state.activity) {
                openWindow(id: "main")
                showMain()
            }
            Divider()
            Button(state.text("quit")) { NSApplication.shared.terminate(nil) }
        }.buttonStyle(.plain).padding(18).frame(width: 280)
            .preferredColorScheme(state.theme.scheme)
    }
}
