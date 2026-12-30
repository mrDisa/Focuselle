import AppKit
import SwiftUI

private typealias ProtectionViewState<Value> = SwiftUI.State<Value>

/// The Pro card lives inside Focuselle. Editing a profile is not tracking consent.
struct ProProtectionView: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    let palette: FocusPalette
    @ProtectionViewState<ProProtectionMode> private var mode = .work
    @ProtectionViewState<String> private var appID = ""
    @ProtectionViewState<String> private var domain = ""
    @ProtectionViewState<String> private var issue = ""

    private func text(_ ru: String, _ en: String) -> String { state.language == "ru" ? ru : en }
    private func title(_ mode: ProProtectionMode) -> String {
        switch mode {
        case .work: return text("Работа", "Work")
        case .study: return text("Учёба", "Study")
        case .rest: return text("Отдых", "Rest")
        }
    }
    private func symbol(_ mode: ProProtectionMode) -> String {
        switch mode {
        case .work: return "briefcase"
        case .study: return "graduationcap"
        case .rest: return "moon.stars"
        }
    }
    private var profile: ProProtectionProfile { tracker.proProtectionSettings?[mode] ?? .init() }
    private var editable: Bool { tracker.proProtectionEntitled }
    private var knownApps: [String] {
        // Uses the same local metadata already available on the Activity page and currently
        // running regular apps; no new history, IDs or device rules are sent to the cloud.
        let seen = Set(tracker.ledger.days.values.flatMap { $0.applications.keys })
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier)
        return seen.union(running).filter { id in
            ProProtectionPolicy.bundleIdentifier(id) != nil && !ActivityTracker.protectedAppIDs.contains(id) &&
            !tracker.ledger.excluded.contains(id) && !profile.applications.contains(id)
        }.sorted { ActivityView.name($0).localizedCompare(ActivityView.name($1)) == .orderedAscending }
    }
    private func change(_ update: (inout ProProtectionSettings) -> Void) {
        guard let accountID = tracker.proProtectionSettings?.accountID,
              tracker.updateProProtection(accountID: accountID, update) else {
            issue = text("Не удалось сохранить. Проверь аккаунт и статус Pro.", "Could not save. Check your account and Pro access.")
            return
        }
        issue = ""
    }
    private func addApp(_ raw: String) {
        guard let id = ProProtectionPolicy.bundleIdentifier(raw),
              !ActivityTracker.protectedAppIDs.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }),
              !tracker.ledger.excluded.contains(id) else {
            issue = text("Укажи корректный ID обычного приложения. Системные и исключённые приложения защищены от блокировки.", "Enter a valid regular app ID. System and excluded apps are never blocked.")
            return
        }
        guard profile.applications.count < 50 || profile.applications.contains(id) else {
            issue = text("Не более 50 приложений в профиле.", "Maximum 50 applications per profile.")
            return
        }
        change { settings in var value = settings[mode]; value.applications.insert(id); settings[mode] = value }
        if issue.isEmpty { appID = "" }
    }
    private func addWebsite() {
        guard let host = ProProtectionPolicy.websiteHost(domain) else {
            issue = text("Нужен только домен, например youtube.com, без адреса страницы.", "Enter a domain, for example youtube.com, without a page URL.")
            return
        }
        guard profile.websites.count < 50 || profile.websites.contains(host) else {
            issue = text("Не более 50 сайтов в профиле.", "Maximum 50 websites per profile.")
            return
        }
        change { settings in var value = settings[mode]; value.websites.insert(host); settings[mode] = value }
        if issue.isEmpty { domain = "" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 42, height: 42)
                    .background(palette.selected, in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 5) {
                    Text(text("Профили защиты", "Focus protection")).font(.system(size: 18, weight: .semibold))
                    Text(text("Ограничения включаются только во время выбранного занятия или фокус-сессии.", "Restrictions apply only during an active activity or a running focus session."))
                        .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Text("PRO").font(.system(size: 10, weight: .bold)).kerning(1.0)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(palette.accent, in: Capsule()).foregroundStyle(palette.buttonInk)
            }
            HStack(spacing: 7) {
                if let active = tracker.proProtectionActiveMode {
                    Image(systemName: "checkmark.shield.fill")
                    Text(text("Активна защита: ", "Protection active: ") + title(active))
                } else {
                    Image(systemName: "shield")
                    Text(editable ? text("Защита неактивна", "Protection inactive") : text("Требуется подтверждённый Pro", "Verified Pro required"))
                }
                Spacer()
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(palette.secondary)
            .accessibilityElement(children: .combine)
            if !tracker.enabled {
                Label(text("Учёт активности отключён. Включи его вручную в разделе активности, если хочешь использовать защиту. Профили не дают согласия на учёт автоматически.", "Activity tracking is off. Enable it yourself in Activity if you want protection. Profiles never enable tracking automatically."), systemImage: "info.circle")
                    .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text(text("Обычный таймер", "Timer without an activity")).font(.system(size: 13, weight: .semibold))
                Picker(text("Профиль для таймера", "Timer profile"), selection: Binding(
                    get: { tracker.proProtectionSettings?.timerMode ?? .work },
                    set: { value in change { $0.timerMode = value } })) {
                    ForEach(ProProtectionMode.allCases) { value in Text(title(value)).tag(value) }
                }.pickerStyle(.segmented).labelsHidden().accessibilityLabel(text("Профиль для таймера", "Timer profile"))
                Text(text("Для занятий профиль выбирается по их категории. Во время короткого и длинного перерыва защита Pro выключается.", "Activity categories choose the matching profile. Pro protection turns off during short and long timer breaks."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }.disabled(!editable)
            Divider()
            HStack(spacing: 7) {
                ForEach(ProProtectionMode.allCases) { value in
                    Button { mode = value; appID = ""; domain = ""; issue = "" } label: {
                        VStack(spacing: 7) {
                            Image(systemName: symbol(value)).font(.system(size: 17, weight: .medium))
                            Text(title(value)).font(.system(size: 12, weight: .medium))
                            Text(tracker.proProtectionSettings?[value].enabled == true ? text("Включён", "Enabled") : text("Выключен", "Off"))
                                .font(.system(size: 10)).foregroundStyle(palette.secondary)
                        }.frame(maxWidth: .infinity).padding(.vertical, 11)
                        .background(mode == value ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(mode == value ? palette.accent : palette.border, lineWidth: 1))
                        .contentShape(Rectangle())
                    }.buttonStyle(FocusPressStyle()).accessibilityAddTraits(mode == value ? .isSelected : [])
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: Binding(get: { profile.enabled }, set: { enabled in
                    change { settings in var value = settings[mode]; value.enabled = enabled; settings[mode] = value }
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(text("Включить профиль", "Enable profile")).font(.system(size: 14, weight: .medium))
                        Text(text("Профиль «", "Profile “") + title(mode) + text("»", "”"))
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }.toggleStyle(.switch)
                Divider()
                HStack {
                    Text(text("Приложения", "Applications")).font(.system(size: 14, weight: .semibold))
                    Text("\(profile.applications.count)").foregroundStyle(palette.secondary).font(.caption.monospacedDigit())
                    Spacer()
                    if !knownApps.isEmpty {
                        Menu {
                            ForEach(Array(knownApps.prefix(50)), id: \.self) { id in
                                Button(ActivityView.name(id)) { addApp(id) }
                            }
                        } label: { Label(text("Добавить", "Add"), systemImage: "plus") }
                    }
                }
                if profile.applications.isEmpty {
                    Text(text("Ни одно приложение не ограничено.", "No applications are restricted.")).font(.caption).foregroundStyle(palette.secondary)
                }
                ForEach(profile.applications.sorted(), id: \.self) { id in
                    HStack(spacing: 9) {
                        Image(systemName: "app").font(.system(size: 14)).foregroundStyle(palette.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ActivityView.name(id)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(tracker.ledger.excluded.contains(id) ? text("Исключено из учёта", "Excluded from tracking") : id)
                                .font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button { change { settings in var value = settings[mode]; value.applications.remove(id); settings[mode] = value } }
                        label: { Image(systemName: "minus.circle").foregroundStyle(palette.secondary) }
                            .buttonStyle(.plain).accessibilityLabel(text("Удалить ", "Remove ") + id)
                    }
                }
                HStack(spacing: 8) {
                    TextField("com.example.app", text: $appID).textFieldStyle(.roundedBorder).accessibilityLabel(text("ID приложения", "Application ID"))
                        .onSubmit { addApp(appID) }
                    Button(text("Добавить ID", "Add ID")) { addApp(appID) }.disabled(appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Divider()
                HStack {
                    Text(text("Сайты", "Websites")).font(.system(size: 14, weight: .semibold))
                    Text("\(profile.websites.count)").font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                    Spacer()
                }
                Text(text("Экран защиты закрывает содержимое браузера, когда открытый сайт совпадает с правилом. Требуется подключение расширения Chrome, Edge или Brave. Для Safari и мобильной PWA ограничения отдельных сайтов не поддерживаются.", "The shield covers browser content when the active site's domain matches a rule. Requires the connected Chrome, Edge or Brave extension. Per-site protection is unavailable in Safari and the mobile PWA."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(profile.websites.sorted(), id: \.self) { host in
                    HStack(spacing: 9) {
                        Image(systemName: "globe").foregroundStyle(palette.secondary)
                        Text(host).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Spacer()
                        Button { change { settings in var value = settings[mode]; value.websites.remove(host); settings[mode] = value } }
                        label: { Image(systemName: "minus.circle").foregroundStyle(palette.secondary) }
                            .buttonStyle(.plain).accessibilityLabel(text("Удалить ", "Remove ") + host)
                    }
                }
                HStack(spacing: 8) {
                    TextField("youtube.com", text: $domain).textFieldStyle(.roundedBorder).accessibilityLabel(text("Домен сайта", "Website domain"))
                        .onSubmit(addWebsite)
                    Button(text("Добавить", "Add"), action: addWebsite).disabled(domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !issue.isEmpty { Label(issue, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(palette.error).fixedSize(horizontal: false, vertical: true) }
            }.disabled(!editable)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let paused = tracker.ledger.restrictionsPausedUntil.map { $0 > context.date } == true
                    Button(paused ? text("Вернуть ограничения", "Resume restrictions") : text("Пауза всех ограничений на 10 минут", "Pause all restrictions for 10 min")) {
                        tracker.pauseRestrictions(!paused)
                    }.disabled(!tracker.enabled || !editable)
                }
                Label(text("Профили и правила сохранены только на этом Mac для текущего аккаунта. История использования и идентификаторы приложений или сайтов не отправляются.", "Profiles and rules are stored only on this Mac for this account. Usage history, app IDs and website rules are never uploaded."), systemImage: "lock")
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(palette.ink)
        .padding(18).workspacePanel(palette, radius: 18)
        .onAppear { tracker.refreshProProtection() }
        .onChange(of: tracker.proProtectionSettings?.accountID) { _, _ in
            mode = .work; appID = ""; domain = ""; issue = ""
        }
    }
}
