import SwiftUI
import AppKit

/// The same controls in onboarding and Settings. Opening the view never grants
/// permission; only selecting a lead time or pressing the explicit button does.
struct CalendarReminderSettings: View {
    @ObservedObject var state: AppState
    @ObservedObject private var reminders: CalendarReminderController
    let palette: FocusPalette
    var compact = false
    private var ru: Bool { state.language == "ru" }

    init(state: AppState, palette: FocusPalette, compact: Bool = false) {
        self.state = state; self.palette = palette; self.compact = compact
        reminders = state.calendarReminders
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsPicker(title: ru ? "Напоминать" : "Remind me", selection: Binding(
                get: { reminders.preferences.lead }, set: { reminders.chooseLead($0) })) {
                    ForEach(CalendarReminderLead.allCases, id: \.self) { lead in
                        Text(lead.title(russian: ru)).tag(lead)
                    }
                }
            Text(ru ? "Для занятий со временем начала; отдельный интервал можно выбрать в карточке занятия. В уведомлении есть кнопка отложить на 5 мин." :
                "For timed activities; customize each activity in its editor. Snooze a reminder for five minutes from its notification.")
                .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            if compact {notificationPreview}
            if reminders.preferences.lead != .off {
                Divider()
                SettingsSwitch(title: ru ? "Показывать название занятия" : "Show activity name", isOn: Binding(
                    get: { reminders.preferences.revealNames }, set: { reminders.chooseNameVisibility($0) }),palette:palette)
                if !compact { Text(ru ? "Скрывает название в Центре уведомлений и на экране блокировки." : "Hides the name in Notification Center and on the lock screen.").font(.caption).foregroundStyle(palette.secondary) }
                permissionStatus
                if reminders.scheduleError {
                    Label(ru ? "Часть напоминаний не удалось запланировать. Попробуйте ещё раз." : "Some reminders couldn’t be scheduled. Try again.", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(ru ? "Повторить" : "Retry") { reminders.refresh() }
                        .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 28))
                }
            }
        }.padding(.vertical, 4)
    }

    private var notificationPreview:some View {
        let enabled=reminders.preferences.lead != .off
        return VStack(alignment:.leading,spacing:9) {
            HStack(spacing:10) {
                Image(systemName:enabled ? "bell.fill":"bell.slash")
                    .font(.system(size:19,weight:.medium)).frame(width:36,height:36)
                    .background(palette.elevated,in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:4) {
                    Text(enabled ? (ru ? "Пример уведомления":"Example notification") : (ru ? "Напоминания выключены":"Reminders off"))
                        .font(.caption).foregroundStyle(palette.secondary)
                    Text(enabled ? (reminders.preferences.revealNames ? (ru ? "Монтаж ролика":"Edit a video"):(ru ? "Запланированное занятие":"Scheduled activity")) : (ru ? "Включи их в любой момент":"Enable them whenever you need"))
                        .font(.system(size:14,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                    if enabled {Text(ru ? "Начало по плану: 15:00":"Scheduled for 15:00").font(.caption).foregroundStyle(palette.secondary)}
                }
                Spacer(minLength:0)
            }
            if enabled {
                Text(ru ? "Напомнить через 5 мин":"Snooze 5 min")
                    .font(.caption.weight(.medium)).padding(.horizontal,9).padding(.vertical,5)
                    .background(palette.elevated,in:RoundedRectangle(cornerRadius:6))
            }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:14)
         .accessibilityElement(children:.combine).accessibilityLabel(ru ? "Пример напоминания":"Reminder preview")
    }

    @ViewBuilder private var permissionStatus: some View {
        switch reminders.permission {
        case .preview:
            Text(ru ? "Системное разрешение можно выдать в установленном приложении." : "System permission is available in the installed app.").font(.caption).foregroundStyle(palette.secondary)
        case .checking:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(ru ? "Проверяем разрешение macOS…" : "Checking macOS permission…").font(.callout) }.foregroundStyle(palette.secondary)
        case .needsPermission:
            Button(ru ? "Разрешить уведомления" : "Allow notifications") { reminders.requestPermission() }
                .buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true))
        case .denied, .unavailable, .centerOnly:
            Text(reminders.permission == .centerOnly ? (ru ? "Уведомления будут в Центре уведомлений без баннеров." : "Reminders appear in Notification Center without banners.") :
                (ru ? "Уведомления ограничены настройками macOS." : "Reminders are restricted by macOS settings."))
                .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            Button(ru ? "Открыть настройки уведомлений" : "Open notification settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
            }.buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 28))
        case .allowed:
            Label(ru ? "Уведомления разрешены" : "Notifications allowed", systemImage: "checkmark.circle")
                .font(.callout).foregroundStyle(palette.secondary)
        }
    }
}

/// Per-calendar-item override is committed only when the activity save succeeds.
struct CalendarReminderOverridePicker: View {
    let state: AppState
    let palette: FocusPalette
    @Binding var lead: CalendarReminderLead?
    @ObservedObject private var controller: CalendarReminderController
    init(state: AppState, palette: FocusPalette, lead: Binding<CalendarReminderLead?>) {
        self.state = state; self.palette = palette; _lead = lead
        controller = state.calendarReminders
    }
    private var ru: Bool { state.language == "ru" }
    var body: some View {
        if controller.preferences.lead != .off {
            SettingsPicker(title: ru ? "Напоминание" : "Reminder", selection: $lead) {
                Text(ru ? "По умолчанию" : "Default").tag(Optional<CalendarReminderLead>.none)
                ForEach(CalendarReminderLead.allCases, id: \.self) { option in
                    Text(option.title(russian: ru)).tag(Optional(option))
                }
            }
        }
    }
}
