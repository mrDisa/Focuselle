import AppKit
import Foundation
import SwiftUI

@main
struct AppearanceTests {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let suite = "dev.focuselle.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: temporary)
        }
        defaults.set("dark", forKey: "theme")
        defaults.set("ru", forKey: "language")
        let bundle = Bundle(path: ProcessInfo.processInfo.environment["FOCUS_BUILD_APP"] ?? root.appendingPathComponent(".build/Focuselle.app").path)!
        try testWelcome(bundle: bundle, temporary: temporary)
        let state = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("test.sqlite"), resourceBundle: bundle)
        precondition(Screen.navigation == [.home, .planner, .activity, .focus])
        precondition(Screen.navigation.map(\.shortcut) == ["⌘1", "⌘2", "⌘3", "⌘4"])
        // All 24 permutations: the shortcut always corresponds to the rail slot.
        for first in Screen.navigation {
            for second in Screen.navigation where second != first {
                for third in Screen.navigation where third != first && third != second {
                    let fourth = Screen.navigation.first { ![first, second, third].contains($0) }!
                    let order = [first, second, third, fourth]
                    precondition(order.map { $0.shortcut(in: order) } == ["⌘1", "⌘2", "⌘3", "⌘4"])
                    precondition(Screen.settings.shortcut(in: order) == "⌘,")
                }
            }
        }
        precondition(Screen.navigationOrder(nil) == [.home,.planner,.activity,.focus])
        precondition(Screen.navigationOrder(["home","planner","focus","activity"]) == [.home,.planner,.focus,.activity])
        precondition(Screen.navigationOrder(["activity","focus","activity","settings","unknown"]) == [.activity,.focus,.home,.planner])
        precondition(Screen.navigationDestination(.home,displacement:73,rowHeight:48,in:Screen.navigation)==2)
        precondition(Screen.navigationDestination(.activity,displacement:-999,rowHeight:48,in:Screen.navigation)==0)
        precondition(Screen.navigationDestination(.home,displacement:.infinity,rowHeight:48,in:Screen.navigation)==nil)
        state.moveNavigation(.activity,to:0)
        precondition(state.navigationOrder == [.activity,.home,.planner,.focus])
        state.moveNavigation(.settings,to:0)
        precondition(state.navigationOrder == [.activity,.home,.planner,.focus])
        precondition(defaults.stringArray(forKey:"navigationOrder.v1")==["activity","home","planner","focus"])
        precondition(Screen.activity.shortcut(in: state.navigationOrder) == "⌘1")
        precondition(Screen.home.shortcut(in: state.navigationOrder) == "⌘2")
        precondition(Screen.planner.shortcut(in: state.navigationOrder) == "⌘3")
        precondition(Screen.focus.shortcut(in: state.navigationOrder) == "⌘4")

        precondition(Screen.settings.shortcut == "⌘,")
        state.openPlanner(catalog: true)
        precondition(state.screen == .planner && state.plannerCatalogOpen)
        state.openPlanner()
        precondition(!state.plannerCatalogOpen)
        state.screen = .home
        precondition(state.theme == .dark && state.language == "ru", "Keep existing mode and language")
        // Toggle only this fixture process's appearance, never macOS Settings.
        // Confirm the System choice follows both modes across all visual styles
        // and keeps its stored selection instead of persisting an override.
        let originalAppearance = NSApplication.shared.appearance
        for dark in [false, true] {
            NSApplication.shared.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            state.refreshSystemAppearance()
            let expected: ColorScheme = dark ? .dark : .light
            for style in VisualStyle.allCases {
                state.visualStyle = style
                state.theme = .system
                precondition(state.resolvedColorScheme == expected && defaults.string(forKey:"theme") == "system")
                state.theme = dark ? .light : .dark
                precondition(state.resolvedColorScheme != expected)
                state.theme = .system
                precondition(state.resolvedColorScheme == expected)
            }
        }
        NSApplication.shared.appearance = originalAppearance
        state.refreshSystemAppearance()
        state.theme = .dark
        state.visualStyle = .focuselle
        precondition(state.visualStyle == .focuselle, "Landing style is the new default")
        state.visualStyle = .classic
        precondition(defaults.string(forKey: "visualStyle") == "classic")
        state.visualStyle = .focuselle
        precondition(defaults.string(forKey: "visualStyle") == "focuselle")
        defaults.set("olive", forKey: "visualStyle")
        let migrated = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("migration.sqlite"), resourceBundle: bundle)
        precondition(migrated.visualStyle == .classic, "Retain selections from the earlier theme name")
        for dark in [false, true] {
            for style in VisualStyle.allCases {
                for phase in [FocusTimer.Phase.focus, .shortBreak, .longBreak] {
                    let colors = FocusPalette(phase: phase, dark: dark, style: style)
                    precondition(contrast(colors.buttonInk, colors.accent) >= 4.5)
                    precondition(contrast(colors.secondary, colors.background) >= 4.5)
                    precondition(contrast(colors.muted, colors.background) >= 4.5)
                    for item in state.catalog.items {
                        precondition(NSColor(item.tint(colors)).usingColorSpace(.sRGB)==NSColor(colors.isClassic ? colors.ink:colors.accent).usingColorSpace(.sRGB),
                            "Every activity icon follows its theme, independent of category")
                    }
                    if style == .midnight {
                        precondition(matches(colors.accent,dark ? 0x3D63A6:0x284E8C))
                        precondition(matches(colors.success,dark ? 0x3D63A6:0x284E8C))
                    }
                    if style == .midnight && dark {
                        precondition(matches(colors.midnightContribution(0),0x161B22) && matches(colors.midnightContribution(1),0x172B48) && matches(colors.midnightContribution(4),0x3D63A6))
                        precondition(matches(colors.chartInk,0x3D63A6) && matches(colors.buttonInk,0xFFFFFF) && matches(colors.selectionInk,0xFFFFFF))
                        precondition(matches(colors.background,0x010409) && matches(colors.panel,0x0D1117))
                        precondition(matches(colors.navigationBackground,0x010409) && matches(colors.elevated,0x161B22) && matches(colors.border,0x21262D))
                        precondition(contrast(colors.secondary,colors.panel)>=4.5 && contrast(colors.muted,colors.panel)>=4.5)
                        precondition(contrast(colors.buttonInk,colors.accent)>=4.5)
                        precondition(contrast(colors.accent,colors.panel)>=3)
                        precondition(matches(colors.activitySeries(.helpful),0x3D63A6))
                        precondition(matches(colors.activitySeries(.distracting),0x304F85))
                        precondition(matches(colors.activitySeries(.neutral),0x233B65))
                    }
                }
            }
            let reference = FocusPalette(phase: .focus, dark: dark, style: .classic)
            precondition(matches(reference.accent, dark ? 0x86A591 : 0x42634F))
            precondition(matches(reference.highlight, dark ? 0x2E4D3B : 0xD3E0D4))
            precondition(matches(reference.background, dark ? 0x101112 : 0xF5F6F3))
            precondition(matches(reference.ink, dark ? 0xF0F2F0 : 0x27352D))
            for phase in [FocusTimer.Phase.focus, .shortBreak, .longBreak] {
                let paper = FocusPalette(phase: phase, dark: dark, style: .focuselle)
                precondition(matches(paper.accent, dark ? 0xFFFFFF : 0x111111))
                precondition(matches(paper.chartInk, dark ? 0xFAFAFA : 0x111111))
                precondition(matches(paper.panel, dark ? 0x161616 : 0xFFFFFF))
                precondition(contrast(paper.secondary, paper.panel) >= 4.5)
                precondition(contrast(paper.muted, paper.panel) >= 4.5)
                precondition(contrast(paper.daySelection, paper.panel) >= 3)
                let classicColors = [paper.accent, paper.background, paper.panel, paper.navigationBackground,
                                     paper.ink, paper.secondary, paper.muted, paper.border, paper.daySelection,
                                     paper.success, paper.highlight, paper.buttonInk] + state.catalog.items.map { $0.tint(paper) }
                for color in classicColors {
                    let rgb = NSColor(color).usingColorSpace(.sRGB)!
                    precondition(abs(rgb.redComponent - rgb.greenComponent) < 0.001 &&
                                 abs(rgb.blueComponent - rgb.greenComponent) < 0.001,
                                 "Classic surfaces, activity icons and progress indicators must stay neutral")
                }
                precondition(matches(paper.background, dark ? 0x000000 : 0xF3F3F3))
            }
        }
        state.day.scenario = "easy"
        state.day.configured = true
        state.day.interests = ["fun"]
        let symbols = state.catalog.items.map(\.symbolName)
        precondition(Set(symbols).count == symbols.count)
        for symbol in symbols + ["square.and.pencil", "arrow.triangle.2.circlepath"] {
            precondition(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "Missing symbol: \(symbol)")
        }
        let date = Calendar.current.startOfDay(for: .now)
        var limits = DayBook()
        limits.endHour = 24
        let legacy = try JSONEncoder().encode(limits)
        limits = try JSONDecoder().decode(DayBook.self, from: legacy)
        let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: date)!
        precondition(limits.dayEnd(date) == nextDay)
        let mobileJSON = """
        {"format":"focuselle-plan-1","plans":[{"id":"trip1","day":"2026-12-16","startMinute":900,
        "item":{"id":"book1","name":"Поездка","category":"work","energy":1,"minutes":20,"resource":"none"}}]}
        """
        let transfer = try SharedPlan.read(Data(mobileJSON.utf8))
        let preview = try transfer.preview(for: DayBook(), catalog: state.catalog, today: "2026-12-16")
        let alert = state.planImportAlert(preview)
        precondition(alert.messageText == "Можно добавить · 1" && alert.informativeText.contains("15:00  Поездка"))
        precondition(alert.buttons.count == 2 && alert.buttons.last?.keyEquivalent == "\u{1b}")
        let imported = preview.applying(to: DayBook())
        var conflict = transfer.plans[0]
        conflict.id = "trip2"
        let again = try SharedPlan(plans: transfer.plans + [conflict])
            .preview(for: imported, catalog: state.catalog, today: "2026-12-16")
        precondition(again.additions.isEmpty && again.duplicates == 1 && again.conflicts == 1)
        precondition(imported.own.count == 1 && imported.activityPlans == transfer.plans && imported.history.isEmpty)
        state.language = "en"
        let unchanged = state.planImportAlert(again)
        precondition(unchanged.buttons.count == 1 && unchanged.messageText == "No new activities")
        state.language = "ru"
        var habits = limits
        let reading = state.catalog.items[0]
        habits.setHabit(reading.id, enabled: true)
        habits.setHabit(reading.id, enabled: true)
        habits.toggleHabitCheck(reading.id, on: date)
        habits = try JSONDecoder().decode(DayBook.self, from: JSONEncoder().encode(habits))
        precondition(habits.habitIDs == [reading.id] && habits.history.isEmpty && habits.plans(on: date).isEmpty)
        precondition(habits.habitDays(since: date)[reading.id] == [LocalDay.string(date)])
        habits.toggleHabitCheck(reading.id, on: date)
        precondition(habits.habitDays(since: date)[reading.id]?.isEmpty == true)
        let habitPlan = ActivityPlan(item: reading, day: LocalDay.string(date))
        precondition(habits.savePlan(habitPlan) && habits.recordPlan(habitPlan.id, minutes: 15, goalID: "reading", now: date))
        precondition(habits.habitDays(since: date)[reading.id] == [LocalDay.string(date)])
        precondition(habits.habitDays(since: nextDay)[reading.id]?.isEmpty != false)
        habits.setHabit(reading.id, enabled: false)
        precondition(habits.habitIDs == [] && habits.history.count == 1 && habits.history.first?.planID == habitPlan.id)
        limits.dayEndMinutes = 0
        precondition(limits.dayEnd(date) == nextDay && limits.dayEndMinutes == 1440)
        var lastSlot = ActivityPlan(item: state.catalog.items[0], day: LocalDay.string(date), startMinute: 1430)
        lastSlot.item.minutes = 10
        precondition(limits.canSchedule(lastSlot))
        lastSlot.startMinute = 1431
        precondition(!limits.canSchedule(lastSlot))
        limits.dayEndMinutes = 23 * 60 + 35
        precondition(limits.availableStart(on: date, minutes: 10, after: 1405) == 1405)
        precondition(limits.availableStart(on: date, minutes: 10, after: 1406) == nil)
        let persisted = try JSONDecoder().decode(DayBook.self, from: JSONEncoder().encode(limits))
        precondition(persisted.dayEndMinutes == 1415 && persisted.endHour == 23 && persisted.endMinute == 35)
        limits.dayEndMinutes = 30
        precondition(limits.dayEnd(date) == date.addingTimeInterval(1800))
        let morning = Calendar.current.startOfDay(for: Date()).addingTimeInterval(9 * 3600)
        state.day.setWindow(360, now: morning)
        state.day.energy = 0
        var renewal = state.day
        renewal.setWindow(60, now: morning)
        let later = morning.addingTimeInterval(61 * 60)
        precondition(renewal.remaining(later) == 0)
        renewal.setWindow(renewal.window, now: later)
        precondition(renewal.remaining(later) == 60, "Applying the same duration starts a new window")
        let evening = renewal.dayEnd(later).addingTimeInterval(-15 * 60)
        renewal.setWindow(60, now: evening)
        precondition(renewal.remaining(evening) == 15 && renewal.remaining(evening.addingTimeInterval(16 * 60)) == 0)
        let basic = state.day.candidates(state.pastimes, now: morning)
        precondition(basic.allSatisfy { $0.resource == "none" && $0.energy == 0 })
        state.day.resources = ["screen"]
        let movie = state.day.candidates(state.pastimes, now: morning).first { $0.minutes == 120 }!
        let plan = state.day.suggestedPlan(state.day.candidates(state.pastimes, now: morning), now: morning)
        precondition(Set(plan.map { $0.category }).count == plan.count && plan.first == movie)
        state.day.begin(movie, now: morning)
        precondition(state.day.history.isEmpty && state.day.active?.item.id == movie.id)
        state.day.finish(morning.addingTimeInterval(45 * 60))
        precondition(state.day.history.count == 1 && state.day.remaining(morning.addingTimeInterval(45 * 60)) == 315)
        state.day.queue = [movie]
        precondition(state.day.schedule(morning.addingTimeInterval(300 * 60)).isEmpty)
        state.visualStyle = .midnight
        state.timerFace = .minimal
        let reopened = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("test.sqlite"), resourceBundle: bundle)
        precondition(reopened.day.configured && reopened.day.scenario == "easy" && reopened.day.history.count == 1)
        precondition(reopened.day.interests == ["fun"] && reopened.day.resources == ["screen"])
        precondition(reopened.day.window == 360)
        precondition(reopened.visualStyle == .midnight && reopened.timerFace == .minimal, "Retain Midnight and independent timer face")
        precondition(reopened.navigationOrder == [.activity,.home,.planner,.focus], "Keep the reordered rail after relaunch")
        precondition(reopened.navigationOrder.map { $0.shortcut(in: reopened.navigationOrder) } == ["⌘1", "⌘2", "⌘3", "⌘4"])

        precondition(matches(FocusPalette(phase: .focus, dark: true, style: .midnight).background, 0x010409))
        state.saveCustomPreset(work: 42, rest: 7)
        let custom = state.presets.first { $0.focusMinutes == 42 && $0.shortBreakMinutes == 7 }!
        state.saveCustomPreset(work: 43, rest: 8, editingID: custom.id)
        precondition(state.presets.filter { $0.id == custom.id }.count == 1)
        precondition(state.workMinutes == 43 && state.restMinutes == 8, "Edited preset must be applied")
        state.saveCustomPreset(work: 0, rest: 8)
        precondition(state.workMinutes == 43, "Reject invalid custom duration")
        state.removeCustomPreset(state.presets.first { $0.id == custom.id }!)
        precondition(!state.presets.contains { $0.id == custom.id })
        precondition(state.workMinutes == 25 && state.restMinutes == 5, "Deleting active preset returns to default")
        precondition(AppLanguage.preferred(["zh-CN"]) == "zh-Hans")
        precondition(AppLanguage.preferred(["pt-PT"]) == "pt-BR")
        precondition(AppLanguage.preferred(["ja-JP"]) == "ja")
        precondition(AppLanguage.preferred(["it-IT", "fr-FR"]) == "fr")
        precondition(AppLanguage.preferred(["unknown"]) == "en")
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Focuselle/Resources/Localizable.xcstrings"))) as! [String: Any]
        let entries = catalog["strings"] as! [String: Any]
        let infoLanguages = Set(bundle.object(forInfoDictionaryKey: "CFBundleLocalizations") as! [String])
        precondition(infoLanguages == Set(AppLanguage.allCases.map(\.rawValue)))
        for language in AppLanguage.allCases {
            state.language = language.rawValue
            for key in entries.keys {
                let value = state.text(key)
                precondition(!value.isEmpty && value != key, "Missing \(language.rawValue) / \(key)")
            }
        }
        state.language = "missing"
        precondition(state.text("start") == "Start", "English fallback")
        print("Appearance/localization: saved preferences, locale matching and \(entries.count) strings × \(AppLanguage.allCases.count) languages passed")
    }
    @MainActor static func testWelcome(bundle: Bundle, temporary: URL) throws {
        let suite = "dev.focuselle.welcome." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = temporary.appendingPathComponent("welcome.sqlite")
        func open() -> AppState { AppState(defaults: defaults, storageURL: url, resourceBundle: bundle) }
        let first = open()
        precondition(first.showsOnboarding && !first.activity.enabled)
        let state = open()
        precondition(state.showsOnboarding, "Interrupted setup must survive day-book migration")
        var skipped = WelcomeDraft(day: state.day)
        skipped.interests = ["work"]
        skipped.window = 5
        skipped.goal.title = "Discard"
        skipped.habits = ["move1"]
        for _ in 0..<(WelcomeStep.allCases.count-1) { skipped.skip(day: state.day) }
        precondition(skipped.step == .preview && skipped.interests.isEmpty && skipped.window == state.day.window)
        precondition(skipped.goalTitle.isEmpty && skipped.habits.isEmpty)
        state.closeOnboarding()
        precondition(!open().showsOnboarding && state.goals.isEmpty && state.day.habitIDs == nil)
        var draft = WelcomeDraft(day: state.day)
        draft.interests = ["move"]
        draft.endMinutes = 1320
        draft.window = 15
        draft.goal.title = " Walk "
        draft.toggleHabit("move1")
        draft.toggleHabit("learn1")
        draft.planned.insert("move1")
        draft.linked.insert("move1")
        precondition(draft.suggestions(state.pastimes).first?.category == "move")
        precondition(!state.finishOnboarding(draft) && state.day.plans(on: .now).isEmpty)
        draft.step = .preview
        precondition(state.finishOnboarding(draft))
        let saved = open()
        precondition(!saved.showsOnboarding && saved.day.configured && saved.day.interests == ["move"])
        precondition(saved.day.dayEndMinutes == 1320 && saved.day.window == 15)
        precondition(saved.day.habitIDs == ["move1", "learn1"] && saved.day.history.isEmpty)
        precondition(saved.goals.count == 1 && saved.goals.first?.title == "Walk")
        precondition(saved.day.goalAssignments == ["move1": draft.goal.id])
        precondition(saved.day.plans(on: .now).map { $0.item.id } == ["move1"])
        var repeatSetup = WelcomeDraft(day: saved.day)
        repeatSetup.step = .preview
        repeatSetup.planned.insert("move1")
        precondition(saved.finishOnboarding(repeatSetup) && saved.day.plans(on: .now).count == 1)
        defaults.removeObject(forKey: "onboardingPending")
        precondition(!open().showsOnboarding)
        defaults.set(try JSONEncoder().encode(DayBook()), forKey: "dayBook.v1")
        let old = AppState(defaults: defaults, storageURL: temporary.appendingPathComponent("old.sqlite"), resourceBundle: bundle)
        precondition(!old.showsOnboarding, "Existing profiles must not see setup on update")
    }

    @MainActor static func contrast(_ first: Color, _ second: Color) -> Double {
        func luminance(_ color: Color) -> Double {
            let rgb = NSColor(color).usingColorSpace(.sRGB)!
            func linear(_ value: CGFloat) -> Double {
                value <= 0.04045 ? Double(value / 12.92) : pow(Double((value + 0.055) / 1.055), 2.4)
            }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        }
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @MainActor static func matches(_ color: Color, _ hex: UInt32) -> Bool {
        let actual = NSColor(color).usingColorSpace(.sRGB)!
        let expected = NSColor(Color(hex: hex)).usingColorSpace(.sRGB)!
        return abs(actual.redComponent - expected.redComponent) < 0.0001 && abs(actual.greenComponent - expected.greenComponent) < 0.0001 && abs(actual.blueComponent - expected.blueComponent) < 0.0001
    }
}
