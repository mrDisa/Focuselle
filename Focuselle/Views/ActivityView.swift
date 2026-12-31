import AppKit
import SwiftUI
import UniformTypeIdentifiers
private typealias ActivityViewState<Value> = SwiftUI.State<Value>

struct ActivityView: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    @Environment(\.colorScheme) private var scheme
    @ActivityViewState<Bool> private var settingsOpen = false
    @ActivityViewState<Bool> private var consentOpen = false
    @ActivityViewState<Bool> private var dataOpen = false
    @ActivityViewState<Bool> private var confirmDelete = false
    @ActivityViewState<Bool> private var exportError = false
    @ActivityViewState<DataAction?> private var pendingDataAction = nil
    @ActivityViewState<LimitTarget?> private var limitTarget = nil
    @ActivityViewState<Int> private var limitMinutes = 30
    private struct LimitTarget: Identifiable { let id: String }
    private enum DataAction { case export, delete }
    private var palette: FocusPalette { FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle) }

    var body: some View {
        let range = state.reportRange
        let week = tracker.ledger.summary(dates: range.days, calendar: range.calendar)
        let summary = week.total
        let total = summary.applications.values.reduce(0, +)
        let recorded = week.entries.contains { $0.day != nil }
        return VStack(alignment: .leading, spacing: 22) {
            if state.hasPro {
                ProTimeReviewCard(state:state,tracker:tracker,palette:palette)
                ProAttentionCard(state:state,tracker:tracker,palette:palette,range:range)
            }
            recordingCard
            FocusProtectionCard(state:state,tracker:tracker,palette:palette)
            if !recorded && tracker.enabled {
                WorkspaceEmptyState(title: state.text("emptyAppsTitle"),
                                    detail: state.text("emptyAppsEnabled"),
                                    symbol: "app.dashed", palette: palette) {
                    if tracker.enabled && state.reportPeriod != .today {
                        Button(state.text("todayTitle")) { state.selectReportPeriod(.today) }
                            .buttonStyle(WorkspaceActionStyle(palette: palette))
                    }
                }
            }
            AppRestrictionsView(state: state, tracker: tracker)
            if recorded {
                summaryCard(summary, total: total)
                if range.count > 1 { weeklyBreakdown(week.entries) }
                if week.entries.contains(where: { $0.day == nil }) { Text(state.text("rangeActivityCoverage")).font(.caption).foregroundStyle(.secondary) }
                appsCard(summary, total: total)
            }
            notificationEntry
            HStack {
                Label(state.text("activityLocalCaption"), systemImage: "lock")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button(state.text("activityDataTitle")) { dataOpen = true }
                    .font(.system(size: 12, weight: .medium)).buttonStyle(.plain)
            }.padding(.horizontal, 4)
        }
        .foregroundStyle(palette.ink)
        .controlSize(.regular)
        .sheet(item: $limitTarget) { target in AppRestrictionEditor(state: state, tracker: tracker, bundleID: target.id) { limitTarget = nil } }
        .sheet(isPresented: $consentOpen) { ActivityConsentPrompt(state: state, tracker: tracker) }
        .sheet(isPresented: $settingsOpen) { notificationSheet }
        .sheet(isPresented: $dataOpen, onDismiss: {
            let action = pendingDataAction; pendingDataAction = nil
            switch action { case .export: export(); case .delete: confirmDelete = true; case nil: break }
        }) { dataSheet }
        .confirmationDialog(state.text("activityDeleteConfirm"), isPresented: $confirmDelete) {
            Button(state.text("activityDelete"), role: .destructive) { tracker.deleteHistory() }
            Button(state.text("activityCancel"), role: .cancel) {}
        }
        .alert(state.text("activityExportError"), isPresented: $exportError) { Button("OK", role: .cancel) {} }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(22).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius(20)))
            .overlay(RoundedRectangle(cornerRadius: palette.radius(20)).strokeBorder(palette.border))
    }
    private var recordingCard: some View {
        card {
            VStack(alignment: .leading, spacing: 14) {
                recordingTitle
                Text(state.text("activityAlwaysDetail"))
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if tracker.error { Text(state.text("activityStorageError")).font(.callout).foregroundStyle(.red) }
                if !tracker.enabled && !tracker.error {
                    Button(state.text("activityAccept")) { consentOpen = true }
                        .buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true))
                }
            }
        }
    }
    private var recordingTitle: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(state.text("activityRecordingTitle")).font(.system(size: 18, weight: .semibold, design: .rounded))
            HStack(spacing: 8) {
                Circle().fill(tracker.enabled ? palette.accent : Color.secondary.opacity(0.5)).frame(width: 6, height: 6)
                Text(state.text("activityStatus_" + tracker.status)).font(.system(size: 12)).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
    private func weeklyBreakdown(_ entries: [ActivityWeek.Entry]) -> some View {
        let maximum = entries.map(\.active).max() ?? 0
        return card {
            VStack(alignment: .leading, spacing: 12) {
                Text(state.text("activityByDay")).font(.headline)
                ForEach(entries) { entry in
                    Button {
                        state.selectReportRange(start: entry.date, end: entry.date)
                    } label: {
                        HStack(spacing: 12) {
                            Text(entry.date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated)))
                                .frame(minWidth: 58, alignment: .leading)
                            GeometryReader { geometry in
                                Capsule().fill(palette.border).overlay(alignment: .leading) {
                                    Capsule().fill(palette.accent)
                                        .frame(width: geometry.size.width * entry.active / max(1, maximum))
                                }
                            }.frame(height: 4).accessibilityHidden(true)
                            Text(entry.day == nil ? state.text("activityMissingDay") : time(entry.active))
                                .monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption2)
                        }.font(.callout).frame(minHeight: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func summaryCard(_ day: ActivityDay, total: Double) -> some View {
        card {
            VStack(alignment: .leading, spacing: 16) {
                Text(state.text("activityAppTime")).font(.system(size: 13)).foregroundStyle(.secondary)
                Text(Self.duration(total)).font(.system(size: 42, weight: .semibold, design: .rounded)).tracking(-1.5).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(state.language == "ru"
                     ? "Часы, минуты, секунды. Оценка по активному окну. Паузы, простой и пропуски не входят."
                     : "Hours, minutes, seconds. Estimated from the frontmost window. Pauses, idle time and gaps are excluded.")
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                if !day.applications.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 14) {
                        ForEach(ActivityCategory.allCases.filter { $0 != .unknown }, id: \.self) { category in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(state.text(category.textKey)).font(.system(size: 12)).foregroundStyle(.secondary)
                                Text(time(categoryTotal(category, in: day))).font(.system(size: 16, weight: .medium)).monospacedDigit()
                            }
                        }
                    }
                }
                Divider().overlay(palette.border)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { secondaryMetrics(day) }
                    VStack(alignment: .leading, spacing: 8) { secondaryMetrics(day) }
                }.font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private func secondaryMetrics(_ day: ActivityDay) -> some View {
        Text(state.text("activityIdle") + " · " + time(day.idle))
        Text(state.text("activitySwitches") + " · \(day.switches)")
        if day.unknown > 0 { Text(state.text("activityUnknown") + " · " + time(day.unknown)) }
    }
    private func appsCard(_ day: ActivityDay, total: Double) -> some View {
        let rows = day.applications.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        return card {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(state.text("activityAppsTitle")).font(.system(size: 18, weight: .semibold, design: .rounded))
                    Spacer()
                    Text("\(rows.count)").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if rows.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "app.dashed").font(.system(size: 28)).foregroundStyle(.secondary)
                        Text(state.text("activityNoAppsTitle")).font(.system(size: 15, weight: .medium))
                        Text(state.text(tracker.enabled ? "activityNoAppsEnabled" : "activityNoAppsPaused"))
                            .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 14)
                } else {
                    Text(state.text("activityCategoryHint")).font(.system(size: 12)).foregroundStyle(.secondary)
                    ForEach(rows, id: \.key) { row in
                        appRow(row, total: total)
                        if row.key != rows.last?.key { Divider().overlay(palette.border) }
                    }
                }
            }
        }
    }
    private func appRow(_ row: (key: String, value: Double), total: Double) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let url = Self.applicationURL(row.key) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 32, height: 32)
                } else { Image(systemName: "app").font(.system(size: 26)).frame(width: 32) }
                Text(Self.name(row.key)).font(.system(size: 15, weight: .medium)).lineLimit(1)
                Spacer(minLength: 8)
                Text(time(row.value)).font(.system(size: 14, weight: .medium)).monospacedDigit().lineLimit(1)
                Menu {
                    Button(state.text(tracker.ledger.reminderSettings.muted.contains(row.key) ? "activityUnmuteApp" : "activityMuteApp")) {
                        tracker.updateReminders {
                            if $0.muted.contains(row.key) { $0.muted.remove(row.key) } else { $0.muted.insert(row.key) }
                        }
                    }
                    Button(state.text("activityExclude")) { tracker.exclude(row.key) }
                } label: { Image(systemName: "ellipsis").frame(width: 30, height: 36) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(state.text("activityAppOptions"))
                    .accessibilityLabel(state.text("activityAppOptions") + " · " + Self.name(row.key))
            }
            HStack {
                Menu {
                    Button(state.text("activityAutomaticCategory")) { tracker.setCategory(.unknown, for: row.key) }
                    Divider()
                    ForEach(ActivityCategory.allCases.filter { $0 != .unknown }, id: \.self) { category in
                        Button { tracker.setCategory(category, for: row.key) } label: {
                            Label(state.text(category.textKey), systemImage: tracker.category(for: row.key) == category ? "checkmark.circle.fill" : "circle")
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text((tracker.ledger.categories[row.key] == nil ? state.text("activityAutomaticPrefix") : "") + state.text(tracker.category(for: row.key).textKey))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(minHeight: 32)
                        .background(palette.background, in: RoundedRectangle(cornerRadius: 8))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Spacer()
            }.padding(.leading, 44)
            Button {
                limitMinutes = tracker.ledger.dailyLimits[row.key] ?? 30
                limitTarget = LimitTarget(id: row.key)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(state.text("activityDailyLimit"), systemImage: "hourglass")
                    if let minutes = tracker.ledger.dailyLimits[row.key] {
                        let used = tracker.ledger.days[ActivityLedger.key(Date())]?.applications[row.key] ?? 0
                        Text(String(format: state.text("activityLimitRemaining"), locale: state.locale,
                                    Int(ceil(max(0, Double(minutes) * 60 - used) / 60)), minutes))
                            .foregroundStyle(.secondary)
                    }
                }.font(.caption).multilineTextAlignment(.leading)
            }.buttonStyle(.plain).padding(.leading, 44).disabled(tracker.error)
            GeometryReader { geometry in
                Capsule().fill(palette.border).overlay(alignment: .leading) {
                    Capsule().fill(palette.accent.opacity(0.7)).frame(width: geometry.size.width * row.value / max(1, total))
                }
            }.frame(height: 4).padding(.leading, 44)
        }.padding(.vertical, 3)
    }
    private var notificationEntry: some View {
        Button { settingsOpen = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "bell").font(.system(size: 22)).frame(width: 32)
                VStack(alignment: .leading, spacing: 5) {
                    Text(state.text("activityNotificationsTitle")).font(.system(size: 15, weight: .semibold))
                    Text(notificationSummary).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: palette.radius(16)))
                .overlay(RoundedRectangle(cornerRadius: palette.radius(16)).strokeBorder(palette.border))
        }.buttonStyle(FocusPressStyle()).disabled(!tracker.consented || tracker.error)
    }
    private var notificationSummary: String {
        if !tracker.ledger.reminderSettings.enabled { return state.text("activityNotificationsOff") }
        if tracker.notificationPermission != "allowed" { return state.text("activityNotificationAccessNeeded") }
        if let until = tracker.ledger.reminderSettings.snoozedUntil, until > Date() { return state.text("activitySnoozed") + " " + until.formatted(.dateTime.hour().minute()) }
        return String(format: state.text("activityNotificationsSummary"), locale: state.locale, tracker.ledger.reminderSettings.thresholdMinutes)
    }
    private var notificationSheet: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(state.text("activityNotificationsTitle")).font(.system(size: 24, weight: .semibold, design: .rounded))
            Text(state.text("activityNotificationsExplain")).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if tracker.notificationPermission == "allowed" {
                        Toggle(state.text("activityNotificationsToggle"), isOn: Binding(get: { tracker.ledger.reminderSettings.enabled }, set: { value in
                            tracker.updateReminders { $0.enabled = value }
                        })).toggleStyle(.switch).font(.system(size: 15, weight: .medium))
                    } else if tracker.notificationPermission == "denied" {
                        Button(state.text("activityOpenNotificationSettings")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }.controlSize(.large)
                    } else {
                        Button(state.text("activityNotificationsEnable")) {
                            tracker.updateReminders { $0.enabled = true }; tracker.requestNotifications()
                        }.buttonStyle(.borderedProminent).controlSize(.large).disabled(tracker.notificationPermission == "requesting")
                    }
                    Text(state.text("activityNotification_" + tracker.notificationPermission)).font(.system(size: 12)).foregroundStyle(.secondary)
                    if tracker.ledger.reminderSettings.enabled && tracker.notificationPermission == "allowed" {
                        Picker(state.text("activityReminderAfter"), selection: Binding(get: { tracker.ledger.reminderSettings.thresholdMinutes }, set: { value in tracker.updateReminders { $0.thresholdMinutes = value } })) {
                            ForEach(Array(Set([1,5,10,15,30,60,120,tracker.ledger.reminderSettings.thresholdMinutes])).sorted(), id: \.self) { Text("\($0) " + state.text("activityMinutes")).tag($0) }
                        }.frame(minHeight: 40)
                        DisclosureGroup(state.text("activityNotificationSchedule")) {
                            VStack(alignment: .leading, spacing: 16) {
                                Stepper(state.text("activityDailyMaximum") + ": \(tracker.ledger.reminderSettings.dailyMaximum)", value: Binding(get: { tracker.ledger.reminderSettings.dailyMaximum }, set: { value in tracker.updateReminders { $0.dailyMaximum = value } }), in: 1...10)
                                Picker(state.text("activityCooldown"), selection: Binding(get: { tracker.ledger.reminderSettings.cooldownMinutes }, set: { value in tracker.updateReminders { $0.cooldownMinutes = value } })) {
                                    ForEach([15,30,60], id: \.self) { Text("\($0) " + state.text("activityMinutes")).tag($0) }
                                }
                                Toggle(state.text("activityQuietHours"), isOn: Binding(get: { tracker.ledger.reminderSettings.quietHours }, set: { value in tracker.updateReminders { $0.quietHours = value } })).toggleStyle(.switch)
                                if tracker.ledger.reminderSettings.quietHours {
                                    HStack {
                                        Picker(state.text("activityQuietFrom"), selection: Binding(get: { tracker.ledger.reminderSettings.quietStart }, set: { value in tracker.updateReminders { $0.quietStart = value } })) { ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) } }
                                        Picker(state.text("activityQuietTo"), selection: Binding(get: { tracker.ledger.reminderSettings.quietEnd }, set: { value in tracker.updateReminders { $0.quietEnd = value } })) { ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) } }
                                    }
                                }
                            }.padding(.top, 16)
                        }
                        if let until = tracker.ledger.reminderSettings.snoozedUntil, until > Date() {
                            Button(state.text("activityResumeReminders")) { tracker.updateReminders { $0.snoozedUntil = nil } }.controlSize(.large)
                        } else { Button(state.text("activitySnooze")) { tracker.snoozeReminders() }.controlSize(.large) }
                    }
                    Divider()
                    NotificationTestControls(state: state, tracker: tracker)
                }.padding(.vertical, 4)
            }
            sheetDone { settingsOpen = false }
        }.padding(28).frame(width: 480, height: 540).background(palette.background).controlSize(.regular)
            .onAppear { tracker.checkNotificationPermission() }
    }
    private var dataSheet: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(state.text("activityDataTitle")).font(.system(size: 24, weight: .semibold, design: .rounded))
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(state.text("activityPrivacyDetail")).font(.system(size: 13)).foregroundStyle(.secondary)
                    if !tracker.ledger.excluded.isEmpty {
                        Text(state.text("activityExcluded")).font(.headline)
                        ForEach(tracker.ledger.excluded.sorted(), id: \.self) { id in
                            HStack { Text(Self.name(id)); Spacer(); Button(state.text("activityInclude")) { tracker.include(id) } }
                        }
                    }
                    Button(state.text("activityExport")) { pendingDataAction = .export; dataOpen = false }.controlSize(.large).disabled(tracker.ledger.days.isEmpty)
                    Button(state.text("activityDelete"), role: .destructive) { pendingDataAction = .delete; dataOpen = false }.controlSize(.large)
                }
            }
            sheetDone { dataOpen = false }
        }.padding(28).frame(width: 480, height: 520).background(palette.background).controlSize(.regular)
    }
    private func sheetDone(_ action: @escaping () -> Void) -> some View {
        HStack { Spacer(); Button(state.text("activityDone"), action: action).buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction) }
    }
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite,seconds>=0,seconds<Double(Int.max/2) else{return "—"}
        let seconds = Int(seconds)
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
    private func time(_ seconds: Double) -> String {
        guard seconds >= 60 else { return seconds > 0 ? state.text("activityUnderMinute") : "0 " + state.text("activityMinutes") }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current; calendar.locale = state.locale
        formatter.calendar = calendar; formatter.allowedUnits = [.hour, .minute]; formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds) ?? Self.duration(seconds)
    }
    private func categoryTotal(_ category: ActivityCategory, in day: ActivityDay) -> Double {
        day.applications.filter { tracker.category(for: $0.key) == category }.values.reduce(0, +)
    }
    static func name(_ id: String) -> String {
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName { return name }
        guard let url = applicationURL(id) else { return id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
    private static func applicationURL(_ id: String) -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        // Launch Services can be unavailable to a preview process. Verify any file fallback by ID.
        let component = String(id.split(separator: ".").last ?? "")
        for folder in ["/Applications", "/System/Applications", "/System/Library/CoreServices"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(component + ".app")
            if Bundle(url: url)?.bundleIdentifier == id { return url }
        }
        return nil
    }
    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "focuselle-activity.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(tracker.ledger.days).write(to: url, options: .atomic)
        } catch { exportError = true }
    }
}

struct ActivityMenuControls: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    var open: () -> Void
    var body: some View {
        VStack(spacing: 9) {
            Button { state.screen = .activity; open() } label: {
                Label(state.text("activity"), systemImage: "app.badge.clock")
            }
            Text(state.text("activityStatus_" + tracker.status)).font(.caption).foregroundStyle(.secondary)
            if let reminder = tracker.reminder {
                Text(String(format: state.text(reminder.bodyKey), locale: state.locale,
                            ActivityView.name(reminder.bundleID), max(1, Int(reminder.seconds / 60))))
                    .font(.caption).multilineTextAlignment(.center)
                Button(state.text("activitySnooze")) { tracker.snoozeReminders() }
            }
            if !tracker.ledger.dailyLimits.isEmpty || !tracker.ledger.allowedWindows.isEmpty {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let paused = tracker.ledger.restrictionsPausedUntil.map { $0 > context.date } == true
                    Button(state.text(paused ? "restrictionsResume" : "restrictionsPause")) {
                        tracker.pauseRestrictions(!paused)
                    }
                    if paused, let until = tracker.ledger.restrictionsPausedUntil {
                        Text(state.text("restrictionsPausedUntil") + " " + until.formatted(.dateTime.hour().minute()))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Button(state.text("settings")) { state.openSettings(); open() }

        }
    }
}


// Window geometry only: no window titles or screen contents are retained.
@MainActor
final class ActivityLimitShield {
    private var panels: [CGWindowID: LimitShieldPanel] = [:]
    private var target: String?
    private var timer: Timer?
    private let windowFrames: @MainActor (String) -> [CGWindowID: CGRect]
    private let frontmostID: @MainActor () -> String?
    private let runningName: @MainActor (String) -> String?
    private let takesKeyboardFocus: Bool

    init(windowFrames: @escaping @MainActor (String) -> [CGWindowID: CGRect] = ActivityLimitShield.applicationWindows,
         frontmostID: @escaping @MainActor () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
         runningName: @escaping @MainActor (String) -> String? = { id in
             NSRunningApplication.runningApplications(withBundleIdentifier: id)
                 .first { !$0.isTerminated && $0.bundleIdentifier == id }?.localizedName
         },
         takesKeyboardFocus: Bool = true) {
        self.runningName = runningName
        self.takesKeyboardFocus = takesKeyboardFocus
        self.windowFrames = windowFrames
        self.frontmostID = frontmostID
    }

    func present(id: String, state: AppState, openFocuselle: @escaping () -> Void) {
        if target != id {
            dismiss()
            target = id
        }
        update(id: id, state: state, openFocuselle: openFocuselle)
        if timer == nil, target != nil {
            let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self, weak state] _ in
                MainActor.assumeIsolated {
                    guard let self, let state else { return }
                    self.update(id: id, state: state, openFocuselle: openFocuselle)
                }
            }
            timer.tolerance = 0.03
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func update(id: String, state: AppState, openFocuselle: @escaping () -> Void) {
        // The nonactivating panel takes keyboard focus without bringing Focuselle forward.
        let front = frontmostID()
        if front != id {
            // A transient nil frontmost app is common during a window switch.
            // Hide immediately. Retry only while the same Pro rule is live.
            if state.activity.proShieldActive, state.activity.blockedAppID == id,
               state.activity.restrictionState(for: id, at: Date()).reason == .proProfile {
                panels.values.forEach { if $0.isVisible { $0.orderOut(nil) } }
            } else { dismiss() }
            return
        }
        // The Pro overlay is fail-open even between tracking polls: a stopped
        // session, expired entitlement or expired browser snapshot releases it.
        if state.activity.proShieldActive && !state.activity.restrictionState(for: id, at: Date()).isBlocked {
            dismiss()
            return
        }
        let frames = windowFrames(id).mapValues(Self.contentFrame)
        for key in Array(panels.keys) where frames[key] == nil {
            panels.removeValue(forKey: key)?.orderOut(nil)
        }
        for (key, frame) in frames {
            if let panel = panels[key] {
                if panel.frame != frame { panel.setFrame(frame, display: true) }
                continue
            }
            let panel = LimitShieldPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
            panel.identifier = NSUserInterfaceItemIdentifier("activity-limit-shield")
            panel.level = .normal
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.isOpaque = true
            panel.backgroundColor = .windowBackgroundColor
            panel.contentView = NSHostingView(rootView: ActivityLimitShieldView(
                state: state, tracker: state.activity, appName: runningName(id), bundleID: id, openFocuselle: openFocuselle))
            panels[key] = panel
        }
        for (key, panel) in panels { panel.order(.above, relativeTo: Int(key)) }
        if takesKeyboardFocus, !panels.isEmpty, front == id {
            if !panels.values.contains(where: { $0.isKeyWindow }) { panels.values.first?.makeKey() }
        }
    }

    static func applicationWindows(_ id: String) -> [CGWindowID: CGRect] {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier))
        guard !pids.isEmpty, let mainScreen = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                      kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var frames: [CGWindowID: CGRect] = [:]
        for window in windows {
            guard let pid = window[kCGWindowOwnerPID as String] as? Int32, pids.contains(pid),
                  let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let number = window[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width > 0, rect.height > 0 else { continue }
            frames[number] = appKitFrame(rect, mainScreenTop: mainScreen.frame.maxY)
        }
        return frames
    }

    static func contentFrame(_ frame: CGRect) -> CGRect {
        // Leave the native title bar and traffic-light controls available.
        CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: max(0, frame.height - 38))
    }

    static func appKitFrame(_ rect: CGRect, mainScreenTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainScreenTop - rect.maxY, width: rect.width, height: rect.height)
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        panels.values.forEach { $0.orderOut(nil) }
        panels.removeAll()
        target = nil
    }

    deinit { timer?.invalidate() }
}

private final class LimitShieldPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { }
}

struct ActivityLimitShieldView: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    let appName: String?
    let bundleID: String
    var openFocuselle: () -> Void
    @Environment(\.colorScheme) private var scheme

    static func title(_ name: String?, id: String, domain: String?, ru: Bool) -> String {
        if let domain, !domain.isEmpty { return domain }
        let fallback = ru ? "Приложение" : "Application"
        guard let value = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value.caseInsensitiveCompare(id) != .orderedSame,
              value.range(of: #"^[\w-]+(?:\.[\w-]+){2,}$"#, options: .regularExpression) == nil else { return fallback }
        return value
    }

    var body: some View {
        let palette = FocusPalette(phase: .focus, dark: scheme == .dark, style: state.visualStyle)
        let ru = state.language == "ru"
        let pro = tracker.proShieldActive && tracker.blockedAppID == bundleID
        let title = Self.title(appName, id: bundleID, domain: pro ? tracker.proBlockedDomain : nil, ru: ru)
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 10) {
                        Image(systemName: "lock.shield").font(.system(size: 27, weight: .medium))
                        Text(title).font(.system(size: 23, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        if pro {
                            Text(ru ? "Окно закрыто на время фокуса. На паузе защита снимается."
                                    : "This window is covered during focus. Pause to lift protection.")
                                .foregroundStyle(palette.secondary)
                        } else {
                            Text(state.text("restrictionsBlocked"))
                            if let window = tracker.ledger.allowedWindows[bundleID] {
                                Text(state.text("restrictionsAllowed") + " " + window.label)
                            }
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 10) {
                        AppRestrictionStatusView(state: state, tracker: tracker, bundleID: bundleID,
                                                 alignment: .center, shieldPalette: palette)
                        Button(action: openFocuselle) {
                            Text(state.text("activityShieldOpen")).frame(maxWidth: .infinity)
                        }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true, minimumHeight: 40))
                    }.frame(maxWidth: 320)
                }.multilineTextAlignment(.center).foregroundStyle(palette.ink)
                    .frame(maxWidth: 370).padding(20)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }.background(palette.background)
    }
}

struct ActivityConsentPrompt: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(state.text("activityConsentTitle")).font(.title2.weight(.medium)).accessibilityAddTraits(.isHeader)
            Text(state.text("activityAlwaysDetail")).font(.body)
            Text(state.text("activityConsentPrivacy")).font(.callout).foregroundStyle(.secondary)
            HStack {
                Button(state.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("activityAccept")) {
                    tracker.setTrackingEnabled(true)
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(tracker.error)
            }
        }.padding(24).frame(minWidth: 300, idealWidth: 440, maxWidth: 440)
    }
}


struct NotificationTestControls: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(state.text(tracker.notificationTestState == "pending" ? "activityNotificationTest_pending" : "activityTestNotification")) {
                tracker.testNotification()
            }.buttonStyle(.bordered).disabled(tracker.notificationTestState == "pending")
            if let result = tracker.notificationTestState {
                Text(state.text("activityNotificationTest_" + result)).font(.caption).foregroundStyle(.secondary)
            }
            if let error = tracker.notificationTestError { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            if tracker.notificationTestState != nil {
                Text(state.text("notificationSharingHint")).font(.caption).foregroundStyle(.secondary)
            }
            Group {
                Button(state.text("activityOpenNotificationSettings")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }.buttonStyle(.bordered)
            }
        }.onAppear { tracker.checkNotificationPermission() }
    }
}

// The shield and Activity rows explain the same decision that the tracker enforces.
struct AppRestrictionStatusView: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    let bundleID: String
    var alignment: HorizontalAlignment = .leading
    var shieldPalette: FocusPalette?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let decision = tracker.restrictionState(for: bundleID, at: context.date)
            VStack(alignment: alignment, spacing: 8) {
                Label(decision.reason == .proProfile ? (state.language == "ru" ? "Профиль защиты Pro" : "Pro protection profile") : state.text(decision.reason.textKey),
                      systemImage: decision.isBlocked ? "lock.fill" : "lock.open")
                    .font(.caption).foregroundStyle(shieldPalette?.secondary ?? Color.primary)
                if let until = decision.until {
                    let key = decision.isBlocked ? "restrictionsBlockedUntil" : decision.reason == .paused ? "restrictionsPausedUntil" : "restrictionsAllowedUntil"
                    Text(state.text(key) + " " + until.formatted(.dateTime.weekday(.abbreviated).hour().minute().locale(state.locale)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if decision.reason == .proProfile && tracker.strictProfileRunning {
                    Text(state.language == "ru" ? "Строгий режим · без исключений" : "Strict mode · no exceptions")
                        .font(.caption).foregroundStyle(shieldPalette?.secondary ?? Color.secondary)
                } else if decision.isBlocked || decision.reason == .temporaryException {
                    let domain = tracker.proBlockedDomain
                    let ru = state.language == "ru"
                    let target = domain == nil ? (ru ? "приложение" : "app") : (ru ? "сайт" : "site")
                    let label = decision.reason == .proProfile
                        ? (ru ? "Разрешить \(target) на 10 минут" : "Allow this \(target) for 10 minutes")
                        : state.text(decision.reason == .temporaryException ? "restrictionsEndException" : "restrictionsAllowTenMinutes")
                    let perform = {
                        guard tracker.restrictionState(for: bundleID, at: Date()).reason == decision.reason,
                              decision.reason != .proProfile || domain == tracker.proBlockedDomain else { return }
                        tracker.allowTemporarily(decision.reason != .temporaryException, for: bundleID)
                    }
                    if let palette = shieldPalette {
                        Button(action: perform) {
                            Text(decision.reason == .temporaryException ? state.text("restrictionsEndException")
                                     : (ru ? "Разрешить на 10 минут" : "Allow for 10 minutes")).frame(maxWidth: .infinity)
                        }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 40))
                    } else {
                        Button(label, action: perform).buttonStyle(.bordered)
                    }
                }
            }
        }
    }
}

struct AppRestrictionsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    @ActivityViewState<String?> private var editing = nil
    private var ids: [String] { Set(tracker.ledger.dailyLimits.keys).union(tracker.ledger.allowedWindows.keys).sorted { ActivityView.name($0) < ActivityView.name($1) } }
    private var paused: Bool { tracker.ledger.restrictionsPausedUntil.map { $0 > Date() } == true }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(state.text("restrictionsToday")).font(.headline)
                Spacer()
                Button(state.text("addTask")) { chooseApp() }
            }
            Text(state.text("restrictionsExplain")).font(.caption).foregroundStyle(.secondary)
            if ids.isEmpty { Text(state.text("restrictionsEmpty")).font(.callout).foregroundStyle(.secondary) }
            ForEach(ids, id: \.self) { id in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(ActivityView.name(id)).font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Button(state.text("editGoal")) { editing = id }
                    }
                    let used = Int(ceil((tracker.ledger.days[ActivityLedger.key(Date())]?.applications[id] ?? 0) / 60))
                    if let limit = tracker.ledger.dailyLimits[id] {
                        Text(String(format: state.text("restrictionsBudget"), locale: state.locale, used, limit, max(0, limit - used)))
                            .font(.caption).monospacedDigit()
                        ProgressView(value: Double(min(used, limit)), total: Double(limit))
                    }
                    if let window = tracker.ledger.allowedWindows[id] {
                        Label(state.text("restrictionsAllowed") + " " + window.label, systemImage: "clock")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    AppRestrictionStatusView(state: state, tracker: tracker, bundleID: id)
                    Divider()
                }
            }
            if !ids.isEmpty {
                Button(state.text(paused ? "restrictionsResume" : "restrictionsPause")) { tracker.pauseRestrictions(!paused) }
                    .buttonStyle(.bordered)
                if let until = tracker.ledger.restrictionsPausedUntil, paused {
                    Text(state.text("restrictionsPausedUntil") + " " + until.formatted(.dateTime.hour().minute())).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(20).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
            .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                if let id = editing { AppRestrictionEditor(state: state, tracker: tracker, bundleID: id) { editing = nil } }
            }
    }
    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
              !ActivityTracker.protectedAppIDs.contains(id), !tracker.ledger.excluded.contains(id) else { return }
        editing = id
    }
}

struct AppRestrictionEditor: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    var bundleID: String
    var onDone: () -> Void
    @ActivityViewState<Bool> private var budgetEnabled = true
    @ActivityViewState<Int> private var minutes = 30
    @ActivityViewState<Bool> private var scheduleEnabled = false
    @ActivityViewState<Date> private var start = Date()
    @ActivityViewState<Date> private var end = Date()
    private func minute(_ date: Date) -> Int { Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(ActivityView.name(bundleID)).font(.title2.weight(.medium)).accessibilityAddTraits(.isHeader)
            Text(state.text("restrictionsExplain")).font(.callout).foregroundStyle(.secondary)
            Toggle(state.text("activityDailyLimit"), isOn: $budgetEnabled)
            if budgetEnabled {
                HStack {
                    TextField(state.text("minutes"), value: $minutes, format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder).frame(width: 80)
                        .accessibilityLabel(state.text("activityDailyLimit") + " · " + state.text("minutes"))
                    Text(state.text("minutes"))
                }
            }
            Toggle(state.text("restrictionsWindow"), isOn: $scheduleEnabled)
            if scheduleEnabled {
                HStack {
                    DatePicker(state.text("rangeFrom"), selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker(state.text("rangeTo"), selection: $end, displayedComponents: .hourAndMinute)
                }.datePickerStyle(.field)
                Text(state.text("restrictionsWindowHelp")).font(.caption).foregroundStyle(.secondary)
            }
            Text(state.text("restrictionsLocalOnly")).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(state.text("activityRemoveLimit")) { tracker.setRestriction(minutes: nil, window: nil, for: bundleID); onDone() }
                Spacer()
                Button(state.text("cancel"), action: onDone).keyboardShortcut(.cancelAction)
                Button(state.text("saveTask")) {
                    tracker.setRestriction(minutes: budgetEnabled ? minutes : nil,
                                           window: scheduleEnabled ? AppAllowedWindow(startMinute: minute(start), endMinute: minute(end)) : nil, for: bundleID)
                    onDone()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled((budgetEnabled && !(1...1440).contains(minutes)) || (scheduleEnabled && minute(start) == minute(end)))
            }
        }.padding(24).frame(width: 440)
            .onAppear {
                minutes = tracker.ledger.dailyLimits[bundleID] ?? 30
                budgetEnabled = tracker.ledger.dailyLimits[bundleID] != nil || tracker.ledger.allowedWindows[bundleID] == nil
                let window = tracker.ledger.allowedWindows[bundleID]
                scheduleEnabled = window != nil
                start = Calendar.current.date(bySettingHour: (window?.startMinute ?? 540) / 60, minute: (window?.startMinute ?? 540) % 60, second: 0, of: Date())!
                end = Calendar.current.date(bySettingHour: (window?.endMinute ?? 1080) / 60, minute: (window?.endMinute ?? 1080) % 60, second: 0, of: Date())!
            }
    }
}
