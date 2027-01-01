import SwiftUI

private typealias SettingsState<Value> = SwiftUI.State<Value>

struct SettingsView: View {
    enum Area: String, CaseIterable {
        case general = "generalSettings"
        case routine = "profile"
        case timer = "focusTitle"
        case tracking = "activityRecordingTitle"
        case shortcuts = "desktopKeys"
    }

    private struct Positions: PreferenceKey {
        static var defaultValue: [Area: CGRect] = [:]
        static func reduce(value: inout [Area: CGRect], nextValue: () -> [Area: CGRect]) {
            value.merge(nextValue(), uniquingKeysWith: { _, new in new })
        }
    }

    @SettingsState<Area> private var area: Area
    @ObservedObject var state: AppState
    let compact: Bool
    let initialArea: Area
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var palette: FocusPalette { FocusPalette(phase: state.timer.phase, dark: scheme == .dark, style: state.visualStyle) }

    init(state: AppState, compact: Bool = false, initialArea: Area = .general) {
        self.state = state
        self.compact = compact
        self.initialArea = initialArea
        _area = SettingsState(initialValue: initialArea)
    }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 680
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) :
                AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            ScrollViewReader { proxy in
                layout {
                    navigation(wide: wide, proxy: proxy)
                    GeometryReader { viewport in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 32) {
                                ForEach(Area.allCases, id: \.self) { item in
                                    VStack(alignment: .leading, spacing: 16) {
                                        Text(state.text(item.rawValue))
                                            .font(.system(size: 21, weight: .semibold))
                                            .accessibilityAddTraits(.isHeader)
                                        switch item {
                                        case .general: general
                                        case .routine:
                                            if state.dayError {StorageStatusView(state:state)}
                                            else {ProfileView(state:state,palette:palette)}
                                        case .timer: timer
                                        case .tracking: tracking
                                        case .shortcuts: shortcuts
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(GeometryReader { region in
                                        Color.clear.preference(key: Positions.self, value: [
                                            item: region.frame(in: .named("settingsScroll"))
                                        ])
                                    })
                                    .id(item)
                                }
                            }
                            .padding(.trailing, 8).padding(.bottom, 32)
                            .background(QuietScrollStyle())
                        }
                        .coordinateSpace(name: "settingsScroll")
                        .onPreferenceChange(Positions.self) { positions in
                            guard let last = positions[.shortcuts] else { return }
                            let atEnd = last.maxY + 32 <= viewport.size.height + 1
                            let current = Area.allCases.last { (positions[$0]?.minY ?? .infinity) <= 24 }
                            let next = atEnd ? Area.shortcuts : current ?? .general
                            if area != next { area = next }
                        }
                        .onAppear {
                            if initialArea != .general { proxy.scrollTo(initialArea, anchor: .top) }
                        }
                    }
                }
            }
            .padding(.leading, compact ? 16 : 24)
            .padding(.trailing, compact ? 8 : 16)
            .padding(.top, compact ? 12 : 20)
        }.background(palette.background)
    }

    @ViewBuilder private func navigation(wide: Bool, proxy: ScrollViewProxy) -> some View {
        let jump: (Area) -> Void = { item in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                proxy.scrollTo(item, anchor: .top)
            }
        }
        if wide {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Area.allCases, id: \.self) { item in
                    Button { jump(item) } label: {
                        Text(state.text(item.rawValue))
                            .font(.system(size: 14, weight: area == item ? .medium : .regular))
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                            .padding(.horizontal, 12).contentShape(Rectangle())
                            .foregroundStyle(area == item ? palette.accentLabel : palette.secondary)
                            .background(area == item ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(WorkspaceRowStyle(palette: palette)).accessibilityAddTraits(area == item ? .isSelected : [])
                }
            }.frame(width: 176)
        } else {
            Menu {
                ForEach(Area.allCases, id: \.self) { item in
                    Button { jump(item) } label: {
                        if area == item { Label(state.text(item.rawValue), systemImage: "checkmark") }
                        else { Text(state.text(item.rawValue)) }
                    }
                }
            } label: {
                Label(state.text("settingsSection"), systemImage: "list.bullet")
            }.fixedSize().controlSize(.large)
        }
    }

    @ViewBuilder private var general: some View {
        SettingsSection(title: state.text("appearance"), palette: palette) {
            SettingsPicker(title: state.text("visualStyle"), selection: $state.visualStyle) {
                ForEach(VisualStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Divider()
            SettingsPicker(title: state.text("desktopTheme"), selection: $state.theme) {
                ForEach([Theme.system, .light, .dark], id: \.self) { Text(state.text($0.rawValue)).tag($0) }
            }
            Divider()
            SettingsPicker(title: state.language == "ru" ? "Масштаб интерфейса" : "Interface scale",
                           selection: Binding(get: { state.interfaceScalePercent }, set: { state.setInterfaceScale($0) })) {
                ForEach(InterfaceZoomCommand.levels, id: \.self) { Text("\($0)%").tag($0) }
            }
            Divider()
            SettingsPicker(title: state.text("language"), selection: $state.language) {
                ForEach(AppLanguage.allCases, id: \.rawValue) { language in
                    Text(language.title).tag(language.rawValue)
                }
            }
        }
        SettingsSection(title: state.language == "ru" ? "Напоминания о занятиях" : "Activity reminders", palette: palette) {
            CalendarReminderSettings(state: state, palette: palette).padding(.vertical, 4)
        }
        SettingsSection(title: state.text("updates"), palette: palette) {
            VStack(alignment: .leading, spacing: 12) {
                Text(state.text("updatesDetail")).font(.callout).foregroundStyle(palette.secondary)
                if state.updates.installationIssue != nil {
                    Label(state.language=="ru" ? "Для обновления перенеси Focuselle в «Программы» и запусти оттуда." : "Move Focuselle into Applications and open that copy to update.",systemImage:"folder.badge.gearshape")
                        .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                }
                UpdateCheckButton(state: state, updates: state.updates)
            }.padding(.vertical, 8)
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 16) {
            KeyboardShortcutsGuide(state: state, palette: palette)
        }
    }

    @ViewBuilder private var timer: some View {
        SettingsSection(title: state.text("timerSettings"), palette: palette) {
            SettingsPicker(title: state.text("timerStyle"), selection: $state.timerFace) {
                ForEach(TimerFace.allCases, id: \.self) { Text($0.title(language: state.language)).tag($0) }
            }
            Divider()
            SettingsSwitch(title: state.text("autoAdvance"), isOn: $state.autoAdvance, palette:palette)
            Text(state.text("autoAdvanceDetail")).font(.callout).foregroundStyle(palette.secondary).padding(.bottom, 12)
            Divider()
            SettingsSwitch(title: state.text("transitionSounds"), isOn: $state.soundEnabled, palette:palette)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { soundButtons }.fixedSize()
                VStack(alignment: .leading, spacing: 8) { soundButtons }
            }.padding(.bottom, 8)
        }
        Text(state.text("sleepPolicy")).font(.callout).foregroundStyle(palette.secondary)
    }

    @ViewBuilder private var soundButtons: some View {
        Button(state.text("previewWorkSound")) { state.previewTransitionSound(for: .focus) }
        Button(state.text("previewBreakSound")) { state.previewTransitionSound(for: .shortBreak) }
    }

    @ViewBuilder private var tracking: some View {
        SettingsSection(palette: palette) {
            ActivityTrackingSettings(state: state, tracker: state.activity).padding(.bottom, 8)
        }
        SettingsSection(title: state.text("goalSites"), palette: palette) {
            BrowserSetupView(browser: state.browser, state: state).padding(.vertical, 8)
        }
        SettingsSection(title: state.text("activityNotificationsTitle"), palette: palette) {
            NotificationTestControls(state: state, tracker: state.activity).padding(.vertical, 8)
        }
    }
}

struct ShortcutKeycaps: View {
    let keys: String
    let palette: FocusPalette
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(String(key))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .frame(minWidth: 24, minHeight: 25)
                    .padding(.horizontal, 3)
                    .foregroundStyle(palette.ink)
                    .background(palette.elevated, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.border, lineWidth: 0.6))
            }
        }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel(keys)
    }
}

/// One reference surface, reachable from the profile, native navigation menu
/// and menu-bar popover. In-app keys follow the current reordered rail.
struct KeyboardShortcutsGuide: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    private var ru: Bool { state.language == "ru" }
    private func t(_ russian: String, _ english: String) -> String { ru ? russian : english }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSection(title: t("Из любого приложения", "From any app"), palette: palette) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "plus.circle").font(.system(size: 19, weight: .medium)).foregroundStyle(palette.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t("Быстро добавить занятие", "Quick add activity")).font(.headline)
                            Text(t("Даже когда Focuselle в фоне", "Even when Focuselle is in the background"))
                                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        ShortcutKeycaps(keys: "⌃⌥N", palette: palette)
                    }
                    Divider()
                    SettingsSwitch(title: t("Глобальное сочетание", "Enable global shortcut"),
                                   isOn: $state.quickCaptureShortcutEnabled, palette: palette)
                    if state.quickCaptureShortcutEnabled && !state.quickCaptureShortcutRegistered {
                        Label(t("Сочетание пока недоступно. Добавить занятие можно через меню Mac.",
                                "The shortcut is not available in this session. Use Add activity in the Mac menu."),
                              systemImage: "exclamationmark.circle")
                            .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.vertical, 10)
            }
            SettingsSection(title: t("Навигация", "Navigation"), palette: palette) {
                ForEach(state.navigationOrder + [.settings]) { screen in
                    shortcut(state.text(screen.titleKey), screen.shortcut(in: state.navigationOrder))
                    if screen != .settings { Divider() }
                }
            }
            SettingsSection(title: t("Действия в Focuselle", "While Focuselle is active"), palette: palette) {
                shortcut(state.text("desktopPlannerAdd"), "⌘N")
                Divider()
                shortcut(state.text("desktopCatalogSearch"), "⌘5")
                Divider()
                shortcut(state.text("calendar"), "⇧⌘P")
                Divider()
                shortcut(state.text("startPause"), "⇧⌘S")
                Divider()
                shortcut(t("Увеличить масштаб", "Zoom in"), "⌘+")
                Divider()
                shortcut(t("Уменьшить масштаб", "Zoom out"), "⌘-")
                Divider()
                shortcut(t("Масштаб 100%", "Actual size"), "⌘0")
            }
        }.accessibilityIdentifier("keyboard.shortcuts.guide")
    }

    private func shortcut(_ label: String, _ keys: String) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            ShortcutKeycaps(keys: keys, palette: palette)
        }.frame(minHeight: 43).accessibilityElement(children: .combine)
    }
}

struct SettingsSection<Content: View>: View {
    var title: String? = nil
    let palette: FocusPalette
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(size: 15, weight: .medium)).accessibilityAddTraits(.isHeader) }
            VStack(alignment: .leading, spacing: 0) { content }
                .controlSize(.regular)
                .padding(.horizontal, 16).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .workspacePanel(palette, radius: 10)
        }
    }
}

struct SettingsPicker<Selection: Hashable, Choices: View>: View {
    let title: String
    @Binding var selection: Selection
    @ViewBuilder let choices: Choices

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                Text(title).fixedSize()
                Spacer(minLength: 0)
                picker.fixedSize()
            }.frame(minWidth: 300)
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                picker.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 8)
        }.frame(minHeight: 44)
    }

    private var picker: some View {
        Picker(title, selection: $selection) { choices }
            .labelsHidden().pickerStyle(.menu).accessibilityLabel(title)
    }
}

struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool
    let palette: FocusPalette

    var body: some View {
        HStack(spacing: 16) {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).tint(palette.accent)
                .accessibilityLabel(title)
        }.frame(minHeight: 44)
    }
}

struct UpdateCheckButton: View {
    @ObservedObject var state: AppState
    @ObservedObject var updates: UpdateController

    var body: some View {
        Button(updates.installationIssue == nil ? state.text("checkForUpdates") : (state.language=="ru" ? "Как обновить приложение":"How to update")) { updates.checkForUpdates() }
            .disabled(updates.installationIssue==nil && !updates.canCheckForUpdates && updates.availableVersion == nil)
    }
}

struct SectionTabs<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    let palette: FocusPalette

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    let selected = selection == option.0
                    Button { selection = option.0 } label: {
                        Text(option.1).font(.system(size: 14, weight: selected ? .medium : .regular))
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4).frame(minHeight: 40).contentShape(Rectangle())
                            .foregroundStyle(selected ? palette.accentLabel : palette.secondary)
                            .overlay(alignment: .bottom) {
                                if selected { Rectangle().fill(palette.accent).frame(height: 2) }
                            }
                    }.buttonStyle(FocusPressStyle()).accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            Divider()
        }
    }
}

extension View {
    func workspacePanel(_ palette: FocusPalette, radius: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: palette.isClassic ? radius + 4 : radius, style: .continuous)
        return background(palette.panel, in: shape)
            .overlay(shape.strokeBorder(palette.isClassic ? .clear : palette.border).allowsHitTesting(false))
    }
}

struct WorkspaceActionStyle: ButtonStyle {
    let palette: FocusPalette
    var emphasized = false
    var minimumHeight: CGFloat = 36
    var rounded = false
    var compact = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 14, weight: emphasized && palette.isClassic ? .semibold : .medium))
            .padding(.horizontal, compact ? 8 : (!rounded && emphasized && palette.isClassic ? 20 : 12))
            .frame(minHeight: minimumHeight).contentShape(Rectangle())
            .foregroundStyle(emphasized ? palette.buttonInk : palette.ink)
            .background(emphasized ? palette.accent : (rounded ? palette.panel : palette.elevated),
                        in: rounded ? FocusControlShape(softRectangle: false) : palette.actionShape)
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.48)
    }
}

struct WorkspaceRowStyle: ButtonStyle {
    let palette: FocusPalette
    @SettingsState<Bool> private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if hovered || configuration.isPressed {
                    RoundedRectangle(cornerRadius: 8).fill(palette.ink.opacity(configuration.isPressed ? 0.1 : 0.05))
                }
            }
            .onHover { hovered = $0 }
    }
}

struct ActivityTrackingSettings: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSwitch(title: state.text("activityAlwaysTrack"), isOn: Binding(
                get: { tracker.trackingChoice == true },
                set: { tracker.setTrackingEnabled($0) }
            ),palette:palette).disabled(tracker.error)
            Text(state.text("activityAlwaysDetail")).font(.callout).foregroundStyle(.secondary)
            if tracker.strictProfileRunning {
                Text(state.language=="ru" ? "Отключение учёта также отключит защиту.":"Disabling tracking also disables protection.").font(.caption).foregroundStyle(palette.secondary)
            }
            DistractionSetupButton(state:state,tracker:tracker,palette:palette)
            if tracker.loginNeedsAttention {
                Text(state.text("activityLoginNeeded")).font(.caption).foregroundStyle(.secondary)
                Button(state.text("activityLoginSettings")) { tracker.openLoginSettings() }
            }
            if tracker.error {
                Text(state.text("activityStorageError")).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
