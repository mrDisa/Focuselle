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
            return Color(hex: dark ? 0x3D63A6 : 0x284E8C)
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
            return Color(hex: dark ? 0x274470 : 0xD5DFEF)
        }
    }

    var buttonInk: Color {
        switch style {
        case .focuselle:
            return Color(hex: dark ? 0x090909 : 0xFFFFFF)
        case .classic:
            return Color(hex: dark ? 0x15231C : 0xFFFFFF)
        case .midnight:
            return Color(hex: 0xFFFFFF)
        }
    }

    var selectionInk: Color {
        if style == .midnight {
            return Color(hex: 0xFFFFFF)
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
            return Color(hex: dark ? 0x010409 : 0xF6F8FA)
        }
    }

    var panel: Color {
        switch style {
        case .focuselle:
            return Color(hex: dark ? 0x161616 : 0xFFFFFF)
        case .classic:
            return Color(hex: dark ? 0x191B1C : 0xEEF0EB)
        case .midnight:
            return Color(hex: dark ? 0x0D1117 : 0xFFFFFF)
        }
    }

    var navigationBackground: Color {
        switch style {
        case .focuselle: return Color(hex: dark ? 0x090909 : 0xEBEBEB)
        case .classic: return background
        case .midnight: return Color(hex: dark ? 0x010409 : 0xF6F8FA)
        }
    }

    /// Keep a distinct native titlebar above the dark navigation rail.
    /// The Classic design uses the previous charcoal window chrome.
    var windowChrome: Color {
        switch style {
        case .focuselle: return Color(hex: dark ? 0x202020 : 0xEBEBEB)
        case .classic: return Color(hex: dark ? 0x202223 : 0xEEF0EB)
        case .midnight: return panel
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
            return Color(hex: dark ? 0x21262D : 0xD0D7DE)
        }
    }

    var secondary: Color {
        if style == .midnight { return Color(hex: dark ? 0x8B949E : 0x57606A) }
        return isClassic ? Color(hex: dark ? 0xB5B5B5 : 0x525252) : Color(hex: dark ? 0xB7BAB8 : 0x545956)
    }
    var muted: Color {
        if style == .midnight { return Color(hex: dark ? 0x848D97 : 0x59636E) }
        return isClassic ? Color(hex: dark ? 0x999999 : 0x606060) : Color(hex: dark ? 0xA1A6A3 : 0x646964)
    }
    var elevated: Color { style == .midnight && dark ? Color(hex:0x161B22) : ink.opacity(0.06) }
    var selected: Color { style == .midnight && dark ? Color(hex:0x192A47) : accent.opacity(0.12) }
    var accentLabel: Color { style == .midnight && dark ? ink : accent }
    var hover: Color { style == .midnight && dark ? Color(hex:0x161B22) : ink.opacity(0.05) }
    var success: Color { accent }
    // Graph marks use the chosen theme, while text keeps its readable ink.
    var chartInk: Color { isClassic ? ink : accent }
    var chartSecondary: Color { isClassic ? secondary : chartTone(0.55) }
    /// Midnight uses opaque stepped navy values to keep low series visible on
    /// its near-black canvas. Other themes preserve their established tonal ramp.
    func chartTone(_ strength: Double) -> Color {
        guard style == .midnight && dark else { return chartInk.opacity(strength) }
        if strength >= 0.8 { return chartInk }
        if strength >= 0.45 { return Color(hex:0x304F85) }
        if strength >= 0.23 { return Color(hex:0x233B65) }
        return Color(hex:0x192A47)
    }
    /// All chart surfaces and the corresponding swatches share these exact colors.
    func activitySeries(_ category: ActivityCategory) -> Color {
        switch category {
        case .helpful: return chartTone(0.92)
        case .distracting: return chartTone(0.52)
        case .neutral: return chartTone(0.28)
        case .unknown: return style == .midnight && dark ? Color(hex:0x364052):border
        }
    }
    // Navy contribution ramp follows Midnight's darker surfaces.
    func midnightContribution(_ level:Int)->Color {
        let shades:[UInt32] = dark
            ? [0x161B22,0x172B48,0x203B67,0x304F85,0x3D63A6]
            : [0xEAEFF5,0xC7D1E2,0x8E9FC0,0x5873A0,0x284E8C]
        return Color(hex:shades[min(shades.count-1,max(0,level))])
    }
    var warning: Color { Color(hex: dark ? 0xF2C680 : 0x895617) }
    var error: Color { Color(hex: dark ? 0xFFABA7 : 0xAE3530) }
    func radius(_ original: CGFloat) -> CGFloat { isClassic ? original : min(original, 12) }
    var actionShape: FocusControlShape { FocusControlShape(softRectangle: !isClassic) }
}

/// The native AppKit linear progress control can turn neutral gray in an
/// inactive window. Draw the determinate bar with the selected Focuselle
/// palette, retaining the native progress representation for accessibility.
struct ThemeProgressBar: View {
    let value: Double
    var total: Double = 1
    let palette: FocusPalette
    var height: CGFloat = 8
    private var fraction: Double {
        guard value.isFinite,total.isFinite,total>0 else { return 0 }
        return max(0,min(1,value/total))
    }
    var body: some View {
        GeometryReader { geo in
            Capsule().fill(palette.ink.opacity(0.10))
                .overlay(alignment:.leading) {
                    Capsule().fill(palette.chartInk).frame(width:geo.size.width*fraction)
                }
        }.frame(height:height)
            .accessibilityRepresentation { ProgressView(value:fraction) }
    }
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

// A short native-feeling entrance for presented content. Keep it local
// to the actual new page/panel, never the ticking timer or entire window.
private struct FocusellePanelEntrance:ViewModifier {
    private typealias PanelState<Value> = SwiftUI.State<Value>
    @PanelState private var appeared=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content:Content)->some View {
        content.opacity(reduceMotion || appeared ? 1:0)
            .offset(y:reduceMotion || appeared ? 0:6)
            .animation(reduceMotion ? nil:.focuselle(0.20),value:appeared)
            .task {
                await Task.yield()
                guard !Task.isCancelled else{return}
                appeared=true
            }
            .onDisappear{appeared=false}
    }
}
extension View {
    func focusellePanelEntrance()->some View {modifier(FocusellePanelEntrance())}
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

// Sweep clockwise from twelve o'clock, keeping the unfilled wave visible.
struct WaveProgressMask: View, Animatable {
    var fraction: Double
    let dimOpacity: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        let dim = Color.white.opacity(dimOpacity)
        AngularGradient(stops: [
            .init(color: .white, location: 0),
            .init(color: .white, location: fraction),
            .init(color: dim, location: fraction),
            .init(color: dim, location: 1)
        ], center: .center, startAngle: .degrees(-90), endAngle: .degrees(270))
    }
}

// Keep the wave moving before Start, independently of the timer's checkpoints.
struct FocusWave: View {
    private typealias WaveState<Value> = SwiftUI.State<Value>
    let color: Color
    let wide: Bool
    let paused: Bool
    var cycle: TimeInterval = 8
    var lineWidth: CGFloat = 0.8
    @WaveState<Date> private var origin = Date()
    @WaveState<TimeInterval> private var frozenTime: TimeInterval = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { tick in
            contours(at: paused ? frozenTime : tick.date.timeIntervalSince(origin))
        }
        .onChange(of: paused) { _, stopped in
            if stopped {
                frozenTime = Date().timeIntervalSince(origin)
            } else {
                origin = Date().addingTimeInterval(-frozenTime)
            }
        }
    }

    private func contours(at time: TimeInterval) -> some View {
        Canvas { context, size in
            let phase = time * 2 * .pi / cycle
            let unit = size.height / (wide ? 338 : 326)
            let extraWidth = max(0, (size.width - size.height) / (2 * unit))
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: unit, y: unit)
            for layer in 0...23 {
                let t = Double(layer) / 23
                var contour = Path()
                for step in 0..<180 {
                    let angle = Double(step) * .pi / 90
                    let twist = angle * 3 + phase + t * 3.8
                    let ripple = 9 * sin(twist) + 3 * cos(5 * angle - phase + t * 2)
                    let radius = (wide ? 150.0 : 143.0) + ripple + 12 * (t - 0.5)
                    let stretch = extraWidth * (0.42 + 0.54 * t)
                    let point = CGPoint(x: (radius + stretch) * cos(angle), y: radius * sin(angle))
                    if step == 0 { contour.move(to: point) } else { contour.addLine(to: point) }
                }
                contour.closeSubpath()
                context.stroke(contour, with: .color(color.opacity(0.13 + 0.22 * t)), lineWidth: lineWidth)
            }
        }
    }
}

/// Reserve room for the subject, transport, and setup control before sizing
/// the clock. This is measured in logical points, including at a custom zoom.
struct FocusStageLayout {
    static func diameter(width: CGFloat, height: CGFloat, compact: Bool) -> CGFloat {
        let cap: CGFloat = compact ? 224 : 392
        let reserve: CGFloat = compact ? 220 : 254
        let sidePadding: CGFloat = compact ? 44 : 64
        let preferred = compact ? cap : max(290, height * 0.55)
        return max(96, min(cap, preferred, width - sidePadding, height - reserve))
    }
}

struct FocusDial: View {
    @ObservedObject var state: AppState
    let diameter: CGFloat
    // Size the glyphs at layout time instead of scaling a rendered text layer.
    private var scale: CGFloat { diameter / 326 }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    var body: some View {
        ZStack {
            switch state.timerFace {
            case .ring: classicFace.transition(.opacity)
            case .scale: waveFace.transition(.opacity)
            case .minimal: minimalFace.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .focuselle(0.26), value: state.timerFace)
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.text(state.phaseTitle))
        .accessibilityHint(state.hasOpenInterval ? state.text(state.intervalStatus) : "")
        .accessibilityValue(Text(Duration.seconds(state.timer.displaySeconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(state.locale))))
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

                Text(state.text(state.hasOpenInterval ? state.intervalStatus : state.phaseTitle))
                .font(.system(size: (15 * scale).rounded(), weight: .medium))
            }
            .foregroundStyle(palette.secondary)
            .position(x: diameter / 2, y: (state.timerFace == .scale ? 108 : 96) * scale)

            Text(state.digits)
                .font(state.timerFace == .scale
                      ? .system(size: (76 * scale).rounded(), weight: .light, design: .rounded)
                      : .system(size: ((state.timerFace == .ring ? 70 : 86) * scale).rounded(), weight: .medium, design: .rounded))
                .monospacedDigit()
                .tracking((state.timerFace == .scale ? -1 : -2) * scale)
                .foregroundStyle(palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: (state.timerFace == .minimal ? 266 : (state.timerFace == .scale ? 230 : 218)) * scale, height: 102 * scale)
                .contentTransition(.identity)
                .position(x: diameter / 2, y: (state.timerFace == .scale ? 169 : 163) * scale)


        }
        .frame(width: diameter, height: diameter)
    }

    private var waveFace: some View {
        ZStack {
            FocusWave(color: palette.accent, wide: false,
                      paused: reduceMotion || (state.hasProgress && !state.timer.isRunning))
                .mask { WaveProgressMask(fraction: progressValue, dimOpacity: 0.18) }
            sharedFace
        }.frame(width: diameter, height: diameter)
    }

    private var minimalFace: some View {
        ZStack {
            sharedFace

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.accent.opacity(0.12))

                Capsule()
                    .fill(palette.accent)
                    .frame(width: 132 * scale * progressValue)
            }
            .frame(width: 132 * scale, height: 3 * scale)
            .position(x: diameter / 2, y: 266 * scale)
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
                .padding(12 * scale)

            Circle()
                .stroke(
                    palette.accent.opacity(0.10),
                    lineWidth: 6 * scale
                )
                .padding(25 * scale)

            Circle()
                .trim(from: 0, to: progressValue)
                .stroke(
                    palette.accent,
                    style: StrokeStyle(
                        lineWidth: 6 * scale,
                        lineCap: .round
                    )
                )
                .rotationEffect(.degrees(-90))
                .padding(25 * scale)

            Circle().fill(palette.panel).frame(width: 14 * scale, height: 14 * scale)
                .overlay(Circle().strokeBorder(palette.accent, lineWidth: 3 * scale))
                .offset(y: -138 * scale).rotationEffect(.degrees(360 * progressValue))
            sharedFace
            Text(state.minutes(Int(state.timer.duration / 60)))
                .font(.system(size: (15 * scale).rounded(), weight: .medium)).foregroundStyle(palette.secondary)
                .monospacedDigit().position(x: diameter / 2, y: 230 * scale)
        }
    }
}

struct TimerTransport: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    enum Layout { case standard, focus, compact, menu }
    var layout: Layout = .standard

    private func transportStyle(emphasized: Bool) -> WorkspaceActionStyle {
        WorkspaceActionStyle(palette: palette, emphasized: emphasized,
                             minimumHeight: layout == .menu ? 32 : (layout == .standard ? 40 : 44),
                             rounded: layout != .standard, compact: layout == .compact || layout == .menu)
    }

    var body: some View {
        if layout != .standard && layout != .menu {
            actions
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }.fixedSize()
                VStack(spacing: 8) { actions }
            }
        }
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 7) {
            if layout != .standard && layout != .menu {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
            }
            Text(title).fixedSize()
        }.frame(minWidth: layout == .standard || layout == .menu ? nil : (layout == .compact ? 94 : 116))
    }

    @ViewBuilder private var actions: some View {
        let done = state.timer.remaining == 0
        if !done || state.autoAdvance {
            Button { state.toggleTimer() } label: {
                actionLabel(state.text(state.transportTitle), icon: state.timer.isRunning ? "pause.fill" : "play.fill")
            }.buttonStyle(transportStyle(emphasized: true))
                .disabled(!state.canToggleTimer)
        }
        if state.hasOpenInterval {
            Button { state.finishInterval() } label: {
                actionLabel(state.text(done ? "doneAction" : "finishFocusShort"), icon: done ? "checkmark" : "stop.fill")
            }.buttonStyle(transportStyle(emphasized: done && !state.autoAdvance))
                .disabled(!state.storageReady)
                .help(state.text(state.timer.phase == .focus ? "focusEndHelp" : "finishBreak"))
                .accessibilityLabel(state.text(done ? "doneAction" : state.timer.phase == .focus ? "finishFocusSession" : "finishBreak"))
        }
    }
}

struct MenuTimerView: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }
    var body: some View {
        VStack(spacing: 9) {
            if !state.hasOpenInterval,let active=state.day.active {
                Text(state.title(active.item)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .lineLimit(2).multilineTextAlignment(.center).help(state.title(active.item))
                TimelineView(.periodic(from:.now,by:1)) {tick in
                    let countdown=ActivityCountdown(end:active.end,now:tick.date)
                    Text(countdown.digits).font(.system(size:32,weight:.medium)).monospacedDigit()
                    if countdown.timeUp {Text(state.text(countdown.statusKey)).font(.caption).foregroundStyle(palette.secondary)}
                }
                Button {state.finishActivity(expectedID: active.id)} label:{Label(state.text("activityFinishAction"),systemImage:"checkmark")}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:32))
                    .disabled(state.dayError)
            } else {
            Text(state.menuIntervalCaption)
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .lineLimit(2).multilineTextAlignment(.center).help(state.menuIntervalCaption)
                .frame(maxWidth:.infinity)
            Text(state.digits).font(.system(size: 32, weight: .medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.72)
            TimerTransport(state: state, layout: .menu)
            }
            if state.storageError != nil {
                Button(state.text("retryStorage")) { state.retryStorage() }.font(.caption)
                    .help(state.text("storageErrorTitle"))
            }
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(palette.ink.opacity(0.10)).allowsHitTesting(false))
            .tint(palette.accent)
            .preferredColorScheme(state.resolvedColorScheme)
            .environment(\.colorScheme, state.resolvedColorScheme)
            .environment(\.locale, state.locale)
    }
}

@MainActor
final class DailyMenuPresentation: ObservableObject {
    @Published var captureDate: Date?
    @Published var hotKeyAvailable = false
    @Published var captureUntimed = true
    func beginCapture(now: Date = .now, untimed: Bool = true) {
        // Keep a draft if the same day's popover was dismissed inadvertently.
        if let captureDate, Calendar.current.isDate(captureDate, inSameDayAs: now) { return }
        captureUntimed = untimed
        captureDate = now
    }
    func closeCapture() { captureDate = nil }
}

struct MenuContent: View {
    private typealias MenuState<T> = SwiftUI.State<T>
    @ObservedObject var state: AppState
    @ObservedObject var dailyMenu: DailyMenuPresentation
    var showMain: () -> Void
    @Environment(\.colorScheme) private var scheme
    @MenuState private var moveUndo: CalendarMoveUndo?
    @MenuState private var moveWorkspace: UUID?
    @MenuState private var message: String?
    private var ru: Bool { state.language == "ru" }
    private var palette: FocusPalette { .init(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        Group {
            if let date = dailyMenu.captureDate, state.canRequestNewActivity {
                capture(date)
            } else {
                VStack(spacing: 10) {
                    MenuTimerView(state: state).frame(minHeight: 124, idealHeight: 152, maxHeight: state.storageError == nil ? 152 : 194)
                    Divider()
                    if state.canRequestNewActivity {
                        TimelineView(.periodic(from: .now, by: 30)) { tick in
                            nextActivity(now: tick.date)
                        }
                        HStack(spacing: 5) {
                            Button { message = nil; dailyMenu.beginCapture() } label: {
                                HStack {
                                    Image(systemName: "plus.circle").font(.body.weight(.medium))
                                    Text(ru ? "Добавить занятие" : "Add activity").font(.callout.weight(.medium)).lineLimit(1)
                                    Spacer(minLength: 2)
                                    if dailyMenu.hotKeyAvailable { Text("⌃⌥N").font(.caption2).foregroundStyle(palette.secondary) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32, compact: true))
                                .accessibilityIdentifier("menu.quickCapture")
                                .help(ru ? "Добавить на сегодня без времени" : "Add to today without a time")
                            Button { message = nil; dailyMenu.beginCapture(untimed: false) } label: {
                                Image(systemName: "calendar.badge.plus")
                                    .frame(width: 20)
                            }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 32, compact: true))
                                .disabled(PlannerCalendarGeometry.manualGaps(state.day, date: .now, now: .now).isEmpty)
                                .accessibilityLabel(ru ? "Добавить на время" : "Add with time")
                                .help(ru ? "Создать занятие с временем" : "Create a timed activity")
                        }
                        if let message {
                            HStack {
                                Text(message).font(.caption).foregroundStyle(palette.secondary)
                                Spacer(minLength: 3)
                                if let undo = moveUndo, let workspace = moveWorkspace {
                                    Button(ru ? "Отменить" : "Undo") {
                                        if let restored = undo.restoring(in: state.day, now: .now),
                                           state.commitCalendarEdit(restored, workspace: workspace) {
                                            self.message = ru ? "Перенос отменён" : "Move undone"
                                        } else { self.message = ru ? "Отмена недоступна: расписание изменилось" : "Cannot undo: schedule changed" }
                                        moveUndo = nil; moveWorkspace = nil
                                    }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 25, compact: true))
                                }
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                        Divider()
                    }
                    Button(state.text("openFocuselle")) { showMain() }
                    if state.canNavigateWorkspace {
                        Button {
                            state.openSettings(.shortcuts); showMain()
                        } label: {
                            Label(state.text("desktopKeys"), systemImage: "keyboard")
                                .font(.callout).foregroundStyle(palette.secondary)
                        }.accessibilityIdentifier("menu.shortcuts")
                    }
                    Divider()
                    ActivityMenuControls(state: state, tracker: state.activity) { showMain() }
                    Divider()
                    Button(state.text("quit")) { NSApplication.shared.terminate(nil) }
                }.buttonStyle(.plain).padding(12).frame(width: 285)
            }
        }
        .foregroundStyle(palette.ink)
        .background(palette.panel)
        .preferredColorScheme(state.resolvedColorScheme)
        .environment(\.colorScheme, state.resolvedColorScheme)
        .environment(\.locale, state.locale)
        .onChange(of: state.proWorkspaceGeneration) { _, _ in
            dailyMenu.closeCapture(); moveUndo = nil; moveWorkspace = nil; message = nil
        }
        .onChange(of: state.canRequestNewActivity) { _, ready in if !ready { dailyMenu.closeCapture() } }
        .onExitCommand { dailyMenu.closeCapture() }
        .task(id: message) {
            guard message != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            message = nil; moveUndo = nil; moveWorkspace = nil
        }
    }

    private func capture(_ date: Date) -> some View {
        let now = Date()
        let nextSlot = PlannerCalendarGeometry.manualGaps(state.day, date: date, now: now).first { $0.count >= 1 }?.lowerBound
        let minute = nextSlot ?? 0
        return VStack(spacing: 0) {
            // The very same calendar quick editor preserves category suggestions,
            // recurring entries, account scope, validation and storage behavior.
            CalendarQuickEditor(state: state, date: date, initialMinute: minute,
                                palette: palette, untimed: dailyMenu.captureUntimed) { plan in
                message = (ru ? "Добавлено · " : "Added · ") + state.title(plan.item)
            }
            .id(dailyMenu.captureUntimed)
            .focuselleExternalDismiss { dailyMenu.closeCapture() }
            // The chosen mode stays stable for the lifetime of the draft.
        }.background(palette.panel)
    }

    @ViewBuilder private func nextActivity(now: Date) -> some View {
        if let plan = DailyMenuPlan.next(in: state.day, now: now) {
            let date = LocalDay.date(plan.day) ?? now
            let today = Calendar.current.isDate(date, inSameDayAs: now)
            let stamp = (today ? (ru ? "Сегодня" : "Today") : date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated).day().month(.abbreviated)))
            let time = plan.startMinute.map(plannedTime) ?? ""
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    state.openPlanner(); state.plannerDate = date; state.highlightedPlanID = plan.id
                    showMain()
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "calendar").font(.body).foregroundStyle(palette.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text((ru ? "Дальше · " : "Next · ") + stamp + " · " + time)
                                .font(.caption).foregroundStyle(palette.secondary).monospacedDigit()
                            Text(state.title(plan.item)).font(.callout.weight(.medium)).lineLimit(2)
                        }
                        Spacer(minLength: 3)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.secondary)
                    }.padding(9).contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette: palette)).help(ru ? "Открыть в календаре" : "Open in calendar")
                if today {
                    let destination = DailyMenuPlan.tomorrow(plan, in: state.day, now: now)
                    let stamp = state.proWorkspaceGeneration
                    Button {
                        let liveNow = Date()
                        guard let moved = DailyMenuPlan.tomorrow(plan, in: state.day, now: liveNow),
                              state.saveCalendarPlan(moved, replacing: plan, dayLimit: 1440, workspace: stamp, now: liveNow) else {
                            message = ru ? "Расписание изменилось. Проверь календарь." : "Schedule changed. Check calendar."
                            return
                        }
                        moveUndo = CalendarMoveUndo(original: plan, moved: moved); moveWorkspace = stamp
                        message = ru ? "Перенесено на завтра · " + time : "Moved to tomorrow · " + time
                    } label: {
                        Label((ru ? "На завтра · " : "Tomorrow · ") + time, systemImage: "arrow.forward.circle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 29, compact: true))
                        .disabled(destination == nil)
                        .help(destination == nil ? (ru ? "Это время завтра занято, выберите другое в календаре" : "Tomorrow is busy at this time; pick another in Calendar") : (ru ? "Перенести на то же время завтра" : "Move to the same time tomorrow"))
                }
            }.foregroundStyle(palette.ink)
        } else {
            HStack {
                Image(systemName: "calendar").foregroundStyle(palette.secondary)
                Text(ru ? "Ближайших занятий по времени нет" : "No upcoming scheduled activities").font(.caption).foregroundStyle(palette.secondary)
                Spacer(minLength: 0)
            }.padding(.horizontal, 7)
        }
    }
}
