import AppKit
import SwiftUI
import UniformTypeIdentifiers

private typealias ProtectionViewState<Value> = SwiftUI.State<Value>

/// The Pro card lives inside Focuselle. Editing a profile is not tracking consent.
struct ProProtectionView: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    let palette: FocusPalette
    @ProtectionViewState<ProProtectionMode> private var mode = .work
    @ProtectionViewState private var choosingApp = false
    @ProtectionViewState private var pickerAccount: String?
    @ProtectionViewState private var pickerMode: ProProtectionMode?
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
        VStack(alignment: .leading, spacing: 14) {
            Text(text("Правила профиля", "Profile rules")).font(.headline)
            HStack(spacing: 7) {
                ForEach(ProProtectionMode.allCases) { value in
                    Button { mode = value; domain = ""; issue = "" } label: {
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
                if tracker.proProtectionSettings?.timerMode == mode {
                    Label(text("Выбран для таймера","Selected for timer"),systemImage:"checkmark.circle")
                        .font(.callout).foregroundStyle(palette.secondary)
                } else {
                    Button(text("Выбрать для таймера","Use for timer")) { change { $0.timerMode = mode } }
                        .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32))
                }
                Toggle(isOn: Binding(get: { profile.enabled }, set: { enabled in
                    change { settings in var value = settings[mode]; value.enabled = enabled; settings[mode] = value }
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(text("Включить профиль", "Enable profile")).font(.system(size: 14, weight: .medium))
                        Text(text("Профиль «", "Profile “") + title(mode) + text("»", "”"))
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }.toggleStyle(ProToggleStyle(palette:palette))
                Toggle(isOn:Binding(get:{profile.isStrict},set:{ enabled in
                    change { $0[mode].strict = enabled }
                })) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(text("Строгий режим","Strict mode")).font(.system(size:14,weight:.medium))
                        Text(text("Без исключений на 10 минут. Чтобы изменить правила, приостанови таймер или заверши занятие.",
                                  "No ten-minute exceptions. Pause the timer or finish the activity to edit rules."))
                            .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                }.toggleStyle(ProToggleStyle(palette:palette))
                Divider()
                HStack {
                    Text(text("Приложения", "Applications")).font(.system(size: 14, weight: .semibold))
                    Text("\(profile.applications.count)").foregroundStyle(palette.secondary).font(.caption.monospacedDigit())
                    Spacer()
                    if !knownApps.isEmpty {
                        ProChoiceMenu(title:text("Добавить приложение","Add application"),
                            selection:Binding(get:{""},set:{addApp($0)}),
                            options:knownApps.prefix(50).map{($0,ActivityView.name($0))},
                            palette:palette,actionTitle:text("Добавить","Add"))
                    }
                }
                if profile.applications.isEmpty {
                    Text(text("Ни одно приложение не ограничено.", "No applications are restricted.")).font(.caption).foregroundStyle(palette.secondary)
                }
                ForEach(profile.applications.sorted(), id: \.self) { id in
                    HStack(spacing: 9) {
                        Image(systemName: "app").font(.system(size: 14)).foregroundStyle(palette.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ActivityLimitShieldView.title(ActivityView.name(id),id:id,domain:nil,ru:state.language == "ru")).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            if tracker.ledger.excluded.contains(id) { Text(text("Исключено из учёта", "Excluded from tracking"))
                                .font(.caption).foregroundStyle(palette.secondary).lineLimit(1) }
                        }
                        Spacer()
                        Button { change { settings in var value = settings[mode]; value.applications.remove(id); settings[mode] = value } }
                        label: { Image(systemName: "minus.circle").foregroundStyle(palette.secondary) }
                            .buttonStyle(.plain).accessibilityLabel(text("Удалить ", "Remove ") + id)
                    }
                }
                Button {
                    pickerAccount = tracker.proProtectionSettings?.accountID
                    pickerMode = mode
                    choosingApp = true
                } label: {
                    Label(text("Выбрать на Mac","Choose on Mac"),systemImage:"folder")
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32))
                .fileImporter(isPresented:$choosingApp,allowedContentTypes:[.applicationBundle]) { result in
                    guard case .success(let url) = result, pickerMode == mode,
                          pickerAccount == tracker.proProtectionSettings?.accountID else { return }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    addApp(Bundle(url:url)?.bundleIdentifier ?? "")
                }
                Divider()
                HStack {
                    Text(text("Сайты", "Websites")).font(.system(size: 14, weight: .semibold))
                    Text("\(profile.websites.count)").font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                    Spacer()
                }
                Text(text("Для сайтов подключи расширение Chrome, Edge или Brave. Правило действует и на поддомены.", "Sites require the Chrome, Edge or Brave extension. Rules include subdomains."))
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
                    TextField("youtube.com", text: $domain).proField(palette).accessibilityLabel(text("Домен сайта", "Website domain"))
                        .onSubmit(addWebsite)
                    Button(text("Добавить", "Add"), action: addWebsite).buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30)).disabled(domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !issue.isEmpty { Label(issue, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(palette.error).fixedSize(horizontal: false, vertical: true) }
            }.disabled(!editable)
            Label(text("Правила хранятся на этом Mac для текущего аккаунта.", "Rules stay on this Mac for this account."),systemImage:"lock")
                .font(.caption).foregroundStyle(palette.secondary)
        }.foregroundStyle(palette.ink)
        .disabled(tracker.strictProfileRunning)
        .onAppear { mode = tracker.proProtectionActiveMode ?? tracker.proProtectionSettings?.timerMode ?? .work }
        .onChange(of:tracker.proProtectionSettings?.timerMode) { _, value in
            if let value { mode = value; domain = ""; issue = "" }
        }
        .onChange(of: tracker.proProtectionSettings?.accountID) { _, _ in
            mode = .work; domain = ""; issue = ""
        }
    }
}

/// Shared inline control on Focus and Activity. Selecting a mode never starts tracking.
struct FocusProtectionCard: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    let palette: FocusPalette
    @ProtectionViewState private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func text(_ ru:String, _ en:String) -> String { state.language == "ru" ? ru : en }
    private func title(_ mode:ProProtectionMode) -> String {
        switch mode {
        case .work: text("Работа","Work")
        case .study: text("Учёба","Study")
        case .rest: text("Отдых","Rest")
        }
    }

    private func summary(_ settings:ProProtectionSettings, _ mode:ProProtectionMode) -> String {
        let profile = settings[mode]
        if !tracker.enabled { return text("Для защиты включи учёт времени.","Enable time tracking for protection.") }
        if !profile.enabled { return title(mode) + text(" · профиль выключен"," · profile off") }
        let apps = profile.applications.subtracting(tracker.ledger.excluded).count
        let sites = profile.websites.count
        if apps + sites == 0 { return text("Добавь приложения или сайты в правила.","Add apps or websites to the rules.") }
        let status: String
        if tracker.proProtectionActiveMode == nil { status = text("При запуске","On start") }
        else if tracker.strictProfileRunning { status = text("Строгая защита","Strict protection") }
        else if let end = tracker.ledger.restrictionsPausedUntil, end > Date() { status = text("На паузе","Paused") }
        else { status = text("Профиль активен","Profile active") }
        return status + " · " + title(mode) + text(" · Правил "," · Rules ") + String(apps + sites)
    }

    var body: some View {
        if tracker.proProtectionEntitled, let settings = tracker.proProtectionSettings {
            let mode = tracker.proProtectionActiveMode ?? ProProtectionMode.automatic(for:tracker.proProtectionContext?()?.activityCategory) ?? settings.timerMode
            VStack(alignment:.leading,spacing:12) {
                Button {
                    withAnimation(reduceMotion ? nil : .focuselle(0.18)) { expanded.toggle() }
                } label: {
                    HStack(spacing:10) {
                        Image(systemName:tracker.strictProfileRunning ? "lock.shield.fill" : "shield")
                        Text(text("Защита фокуса","Focus protection")).font(.headline)
                        ProBadge(palette:palette)
                        Spacer(minLength:2)
                        Text(expanded ? text("Свернуть","Collapse"):text("Настроить","Configure"))
                            .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                        Image(systemName:"chevron.down").rotationEffect(.degrees(expanded ? 180 : 0))
                            .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                    }.frame(minHeight:26).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("focus.protection.rules")
                Text(summary(settings,mode)).font(.callout).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                if !tracker.enabled && (state.screen != .activity || state.progressSection != .apps) {
                    Button(text("Настроить учёт времени","Set up time tracking")) {
                        state.screen = .activity
                        state.progressSection = .apps
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
                }
                if tracker.strictProfileRunning {
                    Text(text("Исключения недоступны. Поставь фокус на паузу или заверши занятие, чтобы снять защиту.",
                              "No exceptions. Pause focus or finish the activity to release protection."))
                        .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                } else if !expanded {
                    Text(text("Профиль для следующего фокуса","Profile for the next focus session")).font(.caption).foregroundStyle(palette.secondary)
                    ProSegments(title:text("Профиль таймера","Timer profile"),selection:Binding(
                        get:{ settings.timerMode },set:{ value in
                            _ = tracker.updateProProtection(accountID:settings.accountID) { $0.timerMode = value }
                        }),options:ProProtectionMode.allCases.map{($0,title($0))},palette:palette)
                }
                if expanded {
                    Text(text("Занятия используют профиль своей категории. На перерывах защита выключена.",
                              "Activities follow their category. Timer breaks lift protection."))
                        .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                    Divider()
                    ProProtectionView(state:state,tracker:tracker,palette:palette)
                        .transition(.opacity.combined(with:.move(edge:.top)))
                }
            }.foregroundStyle(palette.ink).padding(16).workspacePanel(palette,radius:18)
                .onChange(of:settings.accountID) { _,_ in expanded = false }
        }
    }
}
