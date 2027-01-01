import AppKit
import SwiftUI
import UniformTypeIdentifiers

private typealias ProtectionViewState<Value> = SwiftUI.State<Value>

private extension ProProtectionMode {
    var symbol:String {
        switch self {case .work:return "briefcase";case .study:return "graduationcap";case .rest:return "moon.stars"}
    }
}

/// One local, account-bound draft. Saving replaces the exact snapshot only
/// if the account, workspace and protection state are still valid.
struct WorkspaceProtectionPanel: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    let palette: FocusPalette
    let route: ProtectionPanelRoute
    let original: ProProtectionSettings
    let close: ()->Void
    private enum Page:String,Hashable {case overview,schedule,activation,categories,apps,websites,consent,browser}
    #if PRO_FLOW_TESTS
    static var testInitialPage: String?
    #endif
    private struct AppChoice:Identifiable {let id:String;let name:String}
    @ProtectionViewState private var draft:ProProtectionSettings
    @ProtectionViewState private var mode:ProProtectionMode
    @ProtectionViewState private var page:Page = .overview
    @ProtectionViewState private var selectedID:String?
    @ProtectionViewState private var query=""
    @ProtectionViewState private var domain=""
    @ProtectionViewState private var issue=""
    @ProtectionViewState private var appChoices:[AppChoice]=[]
    @ProtectionViewState private var choosingApp=false
    @ProtectionViewState private var discard=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state:AppState,tracker:ActivityTracker,palette:FocusPalette,route:ProtectionPanelRoute,settings:ProProtectionSettings,close:@escaping ()->Void) {
        self.state=state;self.tracker=tracker;self.palette=palette;self.route=route;self.original=settings;self.close=close
        _draft=ProtectionViewState(initialValue:settings)
        _selectedID=ProtectionViewState(initialValue:route.planID)
        let contextual=route.category.flatMap{settings.calendarMode(for:$0) ?? ProProtectionMode.automatic(for:$0)}
        let next=tracker.nextCalendarProtection.flatMap{settings.calendarMode(for:$0.category)}
        _mode=ProtectionViewState(initialValue:contextual ?? tracker.proProtectionActiveMode ?? next ?? settings.timerMode)
        #if PRO_FLOW_TESTS
        if let key=Self.testInitialPage, let initial=Page(rawValue:key) {
            _page=ProtectionViewState(initialValue:initial)
        }
        #endif
    }

    private var ru:Bool {state.language=="ru"}
    private func t(_ ru:String,_ en:String)->String {self.ru ? ru:en}
    private var profile:ProProtectionProfile {draft[mode]}
    private var dirty:Bool {draft != original}
    private var validOwner:Bool {
        state.hasPro && route.workspace==state.proWorkspaceGeneration && tracker.proProtectionEntitled &&
        tracker.proProtectionSettings?.accountID==original.accountID && tracker.proProtectionSettings==original
    }
    private var categories:[String] {
        let actual=Set(state.catalog.items.map(\.category)+state.pastimes.map(\.category)+state.day.scheduledPlans.map{$0.item.category})
        let keys=actual.union(draft.calendarModes.keys).filter{$0 != "study" || actual.contains($0)}
        return keys.sorted{categoryTitle($0).localizedCompare(categoryTitle($1)) == .orderedAscending}
    }
    private func categoryTitle(_ category:String)->String {
        category=="study" ? t("Учёба","Study"):state.text(category)
    }
    private var mapped:[String] {categories.filter{draft.calendarMode(for:$0)==mode}}
    private var invalidMode:ProProtectionMode? {
        ProProtectionMode.allCases.first{ value in
            let rules=draft[value]
            guard rules.enabled else{return false}
            let changed=rules != original[value] || draft.calendarModes.filter{$0.value==value} != original.calendarModes.filter{$0.value==value}
            guard changed else{return false}
            return (rules.applications.subtracting(tracker.ledger.excluded).isEmpty && rules.websites.isEmpty) ||
                (rules.runsOnCalendar && !categories.contains{draft.calendarMode(for:$0)==value})
        }
    }

    private func nav(_ destination:Page) {
        issue="";query=""
        if destination == .apps {loadApps()}
        withAnimation(reduceMotion ? nil:.focuselle(0.18)){page=destination}
    }
    private func requestClose() {if dirty {discard=true} else {close()}}
    private func save() {
        guard dirty else {close();return}
        guard validOwner else {issue=t("Аккаунт или настройки изменились. Закрой окно и открой снова.","Account or settings changed. Close and reopen.");return}
        guard tracker.canApplyProProtection(draft) else {issue=t("Изменения затрагивают активную защиту. Сначала приостанови её.","These changes affect active protection. Pause it first.");return}
        if let invalidMode {
            mode=invalidMode
            let missingCategory=profile.runsOnCalendar && mapped.isEmpty
            nav(missingCategory ? .categories : .overview)
            issue=missingCategory ? t("Выбери категорию для расписания или отключи календарь в этом режиме.","Choose a category or turn off calendar activation for this profile.") :
                t("Добавь приложение или сайт для блокировки.","Add an app or website to block.")
            return
        }
        let value=draft
        guard tracker.updateProProtection(accountID:original.accountID,{$0=value}) else {
            issue=t("Не удалось сохранить. Проверь статус Pro.","Could not save. Check Pro access.");return
        }
        close()
    }
    private var pageTitle:String {
        switch page {
        case .schedule:return t("Расписание","Schedule")
        case .overview:return t("Защита фокуса","Focus protection")
        case .activation:return t("Когда блокировать","When to block")
        case .categories:return t("Категории занятий","Activity categories")
        case .apps:return t("Мешающие приложения","Distracting applications")
        case .websites:return t("Мешающие сайты","Distracting websites")
        case .consent:return t("Учёт приложений","App tracking")
        case .browser:return t("Учёт сайтов","Website tracking")
        }
    }
    // Keep the content area proportionate without resizing while editing lists.
    // The surrounding WorkspaceModalBackdrop still caps it to the window.
    private func preferredHeight(for width:CGFloat)->CGFloat {
        let compact=width < 460
        switch page {
        case .overview,.schedule:return 690
        case .activation:return compact ? 520 : 432
        case .categories:return min(690,max(360,220+CGFloat(categories.count)*54))
        case .apps:return 650
        case .websites:return compact ? 550 : 490
        case .consent:return compact ? 420 : 360
        case .browser:return compact ? 520 : 460
        }
    }
    private var backDestination:Page {page == .browser ? .websites : .overview}
    var body:some View {
        GeometryReader { available in
        WorkspaceModalBackdrop(palette:palette,preferredWidth:550,preferredHeight:preferredHeight(for:available.size.width),
            canDismiss:!dirty,discardPrompt:t("Изменения правил не сохранены.","Your rule changes have not been saved."),
            discardTitle:t("Отменить изменения?","Discard changes?"),
            discardAction:t("Отменить","Discard"),cancelAction:t("Продолжить","Keep editing"),close:close) {
            VStack(alignment:.leading,spacing:0) {
                navigationBar.padding(.horizontal,16).padding(.top,10).padding(.bottom,4)
                ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        pageHeading
                        switch page {
                        case .overview:overview
                        case .schedule:TimelineView(.everyMinute) { context in schedulePage(now:context.date) }
                        case .activation:activationPage
                        case .categories:categoryPage
                        case .apps:appPage
                        case .websites:websitePage
                        case .consent:consentPage
                        case .browser:BrowserSetupView(browser:state.browser,state:state,compact:true)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                        .padding(.horizontal,22).padding(.top,6).padding(.bottom,20)
                }.id(page).scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                Divider().overlay(palette.border.opacity(0.65))
                footer.padding(.horizontal,22).padding(.vertical,12)
            }.foregroundStyle(palette.ink).background(palette.panel)
                .onAppear {if page == .apps {loadApps()}}
                .alert(t("Отменить изменения?","Discard changes?"),isPresented:$discard){
                    Button(t("Продолжить","Keep editing"),role:.cancel){}
                    Button(t("Отменить","Discard"),role:.destructive,action:close)
                } message: {Text(t("Изменения правил не сохранены.","Your rule changes have not been saved."))}
                .fileImporter(isPresented:$choosingApp,allowedContentTypes:[.applicationBundle]){result in
                    guard validOwner,case .success(let url)=result else{return}
                    let scoped=url.startAccessingSecurityScopedResource()
                    defer {if scoped{url.stopAccessingSecurityScopedResource()}}
                    guard let id=Bundle(url:url)?.bundleIdentifier else{issue=t("Не удалось определить приложение.","Could not identify the application.");return}
                    addApp(id)
                    loadApps()
                }
        }
        }
        .accessibilityIdentifier("protection.center")
    }
    private var navigationBar:some View {
        HStack(spacing:8) {
            if page == .overview {
                Button {nav(.schedule)} label:{
                    Label(t("Расписание","Schedule"),systemImage:"calendar")
                        .font(.callout.weight(.medium)).frame(minHeight:32)
                }.buttonStyle(.plain).foregroundStyle(palette.ink)
                    .accessibilityIdentifier("protection.center.schedule")
            } else {
                Button {nav(backDestination)} label:{
                    Image(systemName:"chevron.left").font(.system(size:14,weight:.medium))
                        .foregroundStyle(palette.secondary).frame(width:32,height:32).contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(t("Назад","Back"))
                    .accessibilityIdentifier("protection.center.back")
            }
            Spacer(minLength:0)
            Button(action:requestClose) {
                Image(systemName:"xmark").font(.system(size:13,weight:.medium))
                    .foregroundStyle(palette.secondary).frame(width:32,height:32).contentShape(Rectangle())
            }.buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(t("Закрыть","Close"))
                .accessibilityIdentifier("protection.center.close")
        }
        .frame(height:32)
    }
    private var pageHeading:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text(pageTitle).font(.system(size:24,weight:.semibold))
                    .fixedSize(horizontal:false,vertical:true).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("protection.center.heading")
                if page == .overview {ProBadge(palette:palette)}
            }
            if [.activation,.apps,.websites].contains(page) {
                Text(t("Режим: ","Profile: ")+mode.title(russian:ru))
                    .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private var footer:some View {
        VStack(alignment:.leading,spacing:8) {
            if !issue.isEmpty {
                Label(issue,systemImage:"exclamationmark.circle").font(.caption).foregroundStyle(palette.error).fixedSize(horizontal:false,vertical:true)
            } else if dirty && !tracker.canApplyProProtection(draft) {
                Text(t("Для изменения действующего режима приостанови защиту.","Pause protection to edit the active profile.")).font(.caption).foregroundStyle(palette.secondary)
            }
            HStack(spacing:8) {
                Text(dirty ? t("Есть изменения","Unsaved changes"):t("Правила на этом Mac","Rules on this Mac"))
                    .font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength:4)
                Button(dirty ? t("Сохранить","Save"):t("Готово","Done"),action:save)
                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:36))
                    .disabled(dirty && (!validOwner || !tracker.canApplyProProtection(draft)))
                    .accessibilityIdentifier("protection.center.save")
            }
        }
    }
    private var overview:some View {
        VStack(alignment:.leading,spacing:18) {
            if !tracker.activeCalendarProtection.isEmpty || tracker.calendarProtectionPaused || !tracker.enabled || tracker.strictProfileRunning {
                liveStatus
            }
            VStack(alignment:.leading,spacing:9) {
                Text(t("Режим","Profile")).font(.callout.weight(.medium)).foregroundStyle(palette.secondary)
                ProSegments(title:t("Режим защиты","Protection profile"),selection:$mode,
                            options:ProProtectionMode.allCases.map{($0,$0.title(russian:ru))},palette:palette)
                // Switching tabs is navigation, never an implicit write.
                Text(mode == .work ? t("Рабочие задачи","Work activities"):mode == .study ? t("Учёба и развитие","Study and development"):t("Личные занятия и отдых","Personal activities and rest"))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            preview
            VStack(alignment:.leading,spacing:0) {
                navigationRow("clock",t("Когда блокировать","When to block"),profile.activation.title(russian:ru),
                              action:{nav(.activation)},identifier:"protection.center.activation")
                Divider().padding(.leading,47).overlay(palette.border)
                navigationRow("calendar",t("Категории занятий","Activity categories"),
                              mapped.isEmpty ? t("Выбрать","Choose"):mapped.map(categoryTitle).joined(separator:" · "),
                              action:{nav(.categories)},identifier:"protection.center.categories")
                Divider().padding(.leading,47).overlay(palette.border)
                navigationRow("app",t("Приложения","Applications"),
                              profile.applications.isEmpty ? t("Добавить","Add"):listSummary(profile.applications.map(ActivityView.name).sorted()),action:{nav(.apps)},identifier:"protection.center.apps")
                Divider().padding(.leading,47).overlay(palette.border)
                navigationRow("globe",t("Сайты","Websites"),
                              profile.websites.isEmpty ? t("Добавить","Add"):listSummary(profile.websites.sorted()),action:{nav(.websites)},identifier:"protection.center.websites")
            }.workspacePanel(palette,radius:14)
            if profile.runsOnTimer {
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Text(t("Режим таймера","Timer profile")).font(.callout)
                        Spacer()
                        if draft.timerMode==mode {
                            Label(t("Выбран","Selected"),systemImage:"checkmark.circle").font(.caption).foregroundStyle(palette.secondary)
                        } else {
                            Button(t("Выбрать","Select")){draft.timerMode=mode}
                                .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                        }
                    }
                    Toggle(t("Без исключений в таймере","No temporary exceptions during focus"),isOn:Binding(get:{profile.isStrict},set:{draft[mode].strict=$0}))
                        .toggleStyle(ProToggleStyle(palette:palette))
                }.padding(12).workspacePanel(palette,radius:14)
            }
            Text(profile.runsOnCalendar ?
                 t("Защита по календарю действует даже в перерывах. Чтобы снять ограничения, поставь защиту на паузу.","Calendar protection stays on during timer breaks. Pause protection to lift the restrictions.") :
                 t("Выбери, когда Focuselle должен ограничивать приложения и сайты.","Choose when Focuselle should restrict apps and websites."))
                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            Label(t("Пока Focuselle запущен. Правила только на этом Mac.","While Focuselle is running. Rules stay on this Mac."),systemImage:"lock")
                .font(.caption).foregroundStyle(palette.secondary)
        }
    }
    private func setActivation(_ value:ProProtectionActivation) {
        var changed=draft[mode];changed.setActivation(value);draft[mode]=changed
        if changed.runsOnTimer && !draft[draft.timerMode].runsOnTimer {draft.timerMode=mode}
        issue=""
    }
    private func listSummary(_ names:[String])->String {
        names.prefix(2).joined(separator:", ")+(names.count>2 ? " +\(names.count-2)":"")
    }
    private func navigationRow(_ symbol:String,_ title:String,_ detail:String,action:@escaping ()->Void,identifier:String)->some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:symbol).font(.system(size:17)).frame(width:25).foregroundStyle(palette.secondary)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.callout.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(palette.secondary).lineLimit(2)
                }
                Spacer(minLength:5)
                Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(palette.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(12).contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityIdentifier(identifier)
    }
    private func scheduleStatus(_ event:ProScheduledProtectionWindow,now:Date,live:Bool) -> ProProtectionSettings.ScheduleState {
        draft.scheduleState(event,at:now,excluded:tracker.ledger.excluded,tracking:tracker.enabled,
                            unavailable:tracker.error,live:!dirty && live,
                            paused:tracker.isCalendarProtectionPaused(event))
    }

    private func statusTitle(_ status:ProProtectionSettings.ScheduleState)->String {
        switch status {
        case .ended:return t("Завершено","Ended")
        case .unassigned:return t("Нет режима","No profile")
        case .calendarOff:return t("По календарю выключено","Calendar off")
        case .empty:return t("Нет ограничений","No restrictions")
        case .trackingOff:return t("Учёт выключен","Tracking off")
        case .unavailable:return t("Учёт недоступен","Tracking unavailable")
        case .scheduled:return t("По расписанию","Scheduled")
        case .active:return t("Защита активна","Protection active")
        case .paused:return t("На паузе","Paused")
        case .configured:return t("Правило настроено","Rule configured")
        }
    }

    private func schedulePage(now:Date)->some View {
        let date=LocalDay.date(route.day) ?? Date()
        let windows=state.scheduledProtectionWindows(on:date)
        let active=Set(tracker.activeCalendarProtection)
        return VStack(alignment:.leading,spacing:12) {
            Text(date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.wide)))
                .font(.headline)
            Text(windows.isEmpty ?
                 t("Добавь занятие со временем в календарь.","Add a timed activity in Calendar.") :
                 t("Выбери занятие, чтобы настроить защиту всей категории. Время берётся из календаря.",
                   "Choose an activity to edit protection for its whole category. Times follow Calendar."))
                .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            if windows.contains(where:{ event in
                guard event.end > now,let mode=draft.calendarProtectionMode(for:event.category) else{return false}
                return !draft[mode].websites.isEmpty
            }) {
                WebsiteProtectionNotice(browser:state.browser,ru:ru).font(.caption).foregroundStyle(palette.secondary)
            }
            if dirty {Text(t("После сохранения","After saving")).font(.caption.weight(.medium))}
            ForEach(windows,id:\.planID) { event in
                let status=scheduleStatus(event,now:now,live:active.contains(event))
                let assigned=draft.calendarMode(for:event.category)
                Button {
                    selectedID=event.planID
                    mode=assigned ?? ProProtectionMode.automatic(for:event.category) ?? mode
                    nav(.overview)
                } label:{
                    HStack(spacing:10) {
                        Image(systemName:status == .active ? "shield.fill" : "shield").foregroundStyle(palette.secondary)
                        VStack(alignment:.leading,spacing:4) {
                            Text(event.title).font(.callout.weight(.medium)).lineLimit(2)
                            Text(event.start.formatted(.dateTime.locale(state.locale).hour().minute())+" – "+event.end.formatted(.dateTime.locale(state.locale).hour().minute()))
                                .monospacedDigit()
                            Text([categoryTitle(event.category),assigned?.title(russian:ru),statusTitle(status)]
                                .compactMap{$0}.joined(separator:" · ")).foregroundStyle(palette.secondary)
                        }.font(.caption).fixedSize(horizontal:false,vertical:true)
                        Spacer(minLength:0)
                        if status != .ended {Image(systemName:"chevron.right").font(.caption)}
                    }.padding(.vertical,4).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(status == .ended)
                    .accessibilityIdentifier("protection.schedule."+event.planID)
                Divider()
            }
        }
    }

    private var preview:some View {
        let date=LocalDay.date(route.day) ?? .now
        let now=Date()
        let windows=state.scheduledProtectionWindows(on:date)
        let selected=selectedID.flatMap{id in windows.first{$0.planID==id}}
        let upcoming=windows.first{$0.end>now && draft.calendarMode(for:$0.category)==mode}
        let target=selected ?? upcoming ?? windows.first{$0.end>now}
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(selected != nil ? t("Выбранное занятие","Selected activity"):t("Защита в расписании","Calendar protection"))
                    .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                Spacer()
                if dirty {Text(t("После сохранения","After saving")).font(.caption).foregroundStyle(palette.secondary)}
            }
            if let target {
                let assigned=draft.calendarMode(for:target.category)
                let status=scheduleStatus(target,now:now,live:tracker.activeCalendarProtection.contains(target))
                HStack(alignment:.top,spacing:12) {
                    Image(systemName:status == .active ? "shield.fill":"shield")
                        .font(.system(size:18,weight:.medium)).foregroundStyle(palette.accentLabel).frame(width:34,height:34)
                        .background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
                    VStack(alignment:.leading,spacing:4) {
                        Text(target.title).font(.system(size:16,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                        Text(target.start.formatted(.dateTime.locale(state.locale).hour().minute())+" – "+target.end.formatted(.dateTime.locale(state.locale).hour().minute()))
                            .font(.callout).monospacedDigit().foregroundStyle(palette.secondary)
                        Text(categoryTitle(target.category)+" · "+statusTitle(status))
                            .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength:0)
                }
                if status == .ended { EmptyView() } else if assigned != mode {
                    Button {draft.assignCalendarCategory(target.category,to:mode);issue=""} label:{
                        Label(t("Связать «","Link “")+categoryTitle(target.category)+t("» с режимом ","” to ")+mode.title(russian:ru),systemImage:"link")
                            .font(.caption.weight(.medium))
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                        .accessibilityIdentifier("protection.center.assign-event")
                } else if !profile.runsOnCalendar {
                    Button {
                        setActivation(profile.runsOnTimer ? .both:.calendar)
                    } label:{Label(t("Защищать по календарю","Protect by calendar"),systemImage:"shield")}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                } else if profile.applications.subtracting(tracker.ledger.excluded).isEmpty && profile.websites.isEmpty {
                    Button {nav(.apps)} label:{Label(t("Выбрать отвлечения","Choose distractions"),systemImage:"plus")}
                        .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                }
            } else {
                Label(t("Нет предстоящих занятий со временем. Добавь время в календаре.","No upcoming timed activities. Set a time in Calendar."),systemImage:"calendar")
                    .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(14).workspacePanel(palette,radius:14)
    }
    private var liveStatus:some View {
        ProtectionLiveStatus(state:state,tracker:tracker,palette:palette,onConsent:{nav(.consent)})
    }

    private var activationPage:some View {
        VStack(alignment:.leading,spacing:9) {
            ForEach(ProProtectionActivation.allCases) {value in
                WorkspaceSelectionRow(selected:profile.activation==value,palette:palette,action:{
                    setActivation(value);nav(.overview)
                }) {
                    VStack(alignment:.leading,spacing:5) {
                        Text(value.title(russian:ru)).font(.system(size:15,weight:.medium))
                        Text(activationDetail(value)).font(.caption).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal:false,vertical:true)
                    }.padding(.vertical,7)
                    Spacer(minLength:4)
                }.accessibilityIdentifier("protection.activation."+value.rawValue)
            }
        }
    }
    private func activationDetail(_ value:ProProtectionActivation)->String {
        switch value {
        case .off:return t("Список отвлечений сохранится, но блокировка не запустится.","Keep the rules without blocking anything.")
        case .calendar:return t("Только во время занятий выбранных категорий.","Only during scheduled activities in the selected categories.")
        case .timer:return t("Только пока идёт фокус, без привязки к календарю.","Only while the focus timer runs, independent of the calendar.")
        case .both:return t("Защита запускается и по календарю, и при ручном фокусе.","Starts with scheduled activities or manual focus.")
        }
    }
    private var categoryPage:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(t("Отметь категории, для которых подходит режим «","Select the categories for “")+mode.title(russian:ru)+t("».","”."))
                .font(.callout).foregroundStyle(palette.secondary)
            ForEach(categories,id:\.self) {category in
                let selected=draft.calendarMode(for:category)==mode
                WorkspaceSelectionRow(selected:selected,palette:palette,action:{
                    draft.assignCalendarCategory(category,to:selected ? nil:mode);issue=""
                }) {
                    Image(systemName:categorySymbol(category)).font(.system(size:16)).frame(width:25).foregroundStyle(palette.secondary)
                    VStack(alignment:.leading,spacing:3) {
                        Text(categoryTitle(category)).font(.callout.weight(.medium))
                        if let other=draft.calendarMode(for:category),other != mode {
                            Text(t("Сейчас: ","Currently: ")+other.title(russian:ru)).font(.caption).foregroundStyle(palette.secondary)
                        }
                    }
                    Spacer()
                }.accessibilityIdentifier("protection.category."+category)
            }
            Text(t("Одна категория использует один режим. Перенос в другой режим заменит прежнюю связь.",
                   "Each category uses one profile. Selecting another profile replaces its assignment."))
                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
    private func isEligible(_ id:String)->Bool {
        ProProtectionPolicy.bundleIdentifier(id) != nil && !tracker.ledger.excluded.contains(id) &&
        !ActivityTracker.protectedAppIDs.contains(where:{$0.caseInsensitiveCompare(id) == .orderedSame})
    }
    private var marked:Set<String> {Set(tracker.ledger.categories.filter{$0.value == .distracting}.keys.filter(isEligible))}
    private func loadApps() {
        var ids=Set(tracker.ledger.days.values.flatMap{$0.applications.keys})
        ids.formUnion(tracker.ledger.categories.keys)
        let reviewBundle=Bundle.main.bundleIdentifier?.hasPrefix("dev.focuselle.review.") == true
        #if PRO_FLOW_TESTS
        let isPreview=reviewBundle || Self.testInitialPage != nil
        #else
        let isPreview=reviewBundle
        #endif
        if isPreview {
            ids.formUnion(["com.valvesoftware.steam","com.hnc.Discord","com.apple.Safari","com.google.Chrome","com.Adobe.PremierePro","com.microsoft.VSCode"])
            for profileMode in ProProtectionMode.allCases {ids.formUnion(draft[profileMode].applications)}
            appChoices=ids.filter{isEligible($0)}.map{AppChoice(id:$0,name:ActivityView.name($0))}
                .sorted{$0.name.localizedCompare($1.name) == .orderedAscending}
            return
        }
        ids.formUnion(NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular}.compactMap(\.bundleIdentifier))
        for value in ProProtectionMode.allCases {ids.formUnion(draft[value].applications)}
        for path in ["/Applications","/System/Applications","/System/Applications/Utilities",NSHomeDirectory()+"/Applications"] {
            let urls=(try? FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:path),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
            for item in urls where item.pathExtension=="app" {if let id=Bundle(url:item)?.bundleIdentifier {ids.insert(id)}}
        }
        appChoices=ids.filter{isEligible($0) || profile.applications.contains($0)}
            .map{AppChoice(id:$0,name:ActivityView.name($0))}
            .sorted{$0.name.localizedCompare($1.name) == .orderedAscending}
    }
    private func addApp(_ raw:String) {
        guard let id=ProProtectionPolicy.bundleIdentifier(raw),isEligible(id) else{issue=t("Это приложение нельзя ограничить.","This app cannot be restricted.");return}
        guard profile.applications.count<50 || profile.applications.contains(id) else{issue=t("Не более 50 приложений.","Limit of 50 applications.");return}
        draft[mode].applications.insert(id);issue=""
    }
    private var appPage:some View {
        let filtered=appChoices.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)}
        let sorted=filtered.sorted{a,b in
            let x=profile.applications.contains(a.id),y=profile.applications.contains(b.id)
            return x != y ? x:a.name.localizedCompare(b.name) == .orderedAscending
        }
        return VStack(alignment:.leading,spacing:12) {
            WorkspaceSearchField(title:t("Поиск приложений","Search apps"),query:$query,palette:palette)
            HStack {
                Text(t("Выбрано: ","Selected: ")+String(profile.applications.count)).font(.caption).foregroundStyle(palette.secondary)
                Spacer()
                Button {choosingApp=true} label:{Label(t("Выбрать файл","Choose file"),systemImage:"folder")}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
            }
            if !marked.subtracting(profile.applications).isEmpty {
                Button {
                    if marked.union(profile.applications).count<=50 {draft[mode].applications.formUnion(marked);issue=""}
                    else {issue=t("Не более 50 приложений.","Limit of 50 applications.")}
                } label:{Label(t("Добавить отмеченные отвлечения","Add marked distractions"),systemImage:"plus")}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
            }
            LazyVStack(spacing:4) {
                ForEach(sorted) {app in
                    let selected=profile.applications.contains(app.id)
                    WorkspaceSelectionRow(selected:selected,palette:palette,action:{
                        if selected {draft[mode].applications.remove(app.id);issue=""} else {addApp(app.id)}
                    }) {
                        if let url=ActivityView.applicationURL(app.id) {
                            Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:24,height:24)
                        } else {Image(systemName:"app").font(.system(size:18)).frame(width:24)}
                        Text(ActivityLimitShieldView.title(app.name,id:app.id,domain:nil,ru:ru)).font(.callout).lineLimit(2)
                        Spacer(minLength:0)
                    }.disabled(!selected && !isEligible(app.id)).accessibilityIdentifier("protection.app."+app.id)
                }
            }
            if sorted.isEmpty {Text(t("Ничего не найдено.","No apps found.")).font(.callout).foregroundStyle(palette.secondary)}
        }
    }
    private func addWebsite(){
        let value=domain.trimmingCharacters(in:.whitespacesAndNewlines)
        let url=URLComponents(string:value)
        let candidate=(url?.scheme=="http" || url?.scheme=="https") && url?.user==nil && url?.password==nil && url?.port==nil ? (url?.host ?? value):value
        guard let host=ProProtectionPolicy.websiteHost(candidate) else{issue=t("Введи корректный домен, например tiktok.com.","Enter a valid website such as tiktok.com.");return}
        guard profile.websites.count<50 || profile.websites.contains(host) else{issue=t("Не более 50 сайтов.","Limit of 50 websites.");return}
        draft[mode].websites.insert(host);domain="";issue=""
    }
    private var websitePage:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                TextField(t("Ссылка или домен","URL or domain"),text:$domain).proField(palette).onSubmit(addWebsite)
                    .accessibilityIdentifier("protection.website.input")
                Button(t("Добавить","Add"),action:addWebsite).buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:34))
                    .disabled(domain.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("protection.website.add")
            }
            let suggested=[("TikTok","tiktok.com"),("YouTube","youtube.com"),("Twitch","twitch.tv")].filter{!profile.websites.contains($0.1)}
            if !suggested.isEmpty {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:94),alignment:.leading)],alignment:.leading,spacing:6) {
                    ForEach(suggested,id:\.1){name,host in
                        Button {
                            domain=host;addWebsite()
                        }label:{Label(name,systemImage:"plus").font(.caption.weight(.medium))}
                            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                    }
                }
            }
            ForEach(profile.websites.sorted(),id:\.self){host in
                HStack(spacing:10) {
                    Image(systemName:"globe").foregroundStyle(palette.secondary)
                    Text(host).font(.callout)
                    Spacer()
                    Button {draft[mode].websites.remove(host)} label:{Image(systemName:"minus.circle").foregroundStyle(palette.secondary)}
                        .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(t("Удалить ","Remove ")+host)
                }.padding(10).background(palette.elevated,in:RoundedRectangle(cornerRadius:9))
            }
            if profile.websites.isEmpty {Text(t("Ни одного сайта пока нет.","No sites added.")).font(.caption).foregroundStyle(palette.secondary)}
            navigationRow("puzzlepiece.extension",t("Расширение браузера","Browser extension"),
                          t("Необходимо для сайтов · Chrome, Edge, Brave","Required for sites · Chrome, Edge, Brave"),action:{nav(.browser)},identifier:"protection.browser")
        }
    }
    private var consentPage:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(state.text("activityAlwaysDetail")).font(.body)
            Text(state.text("activityConsentPrivacy")).font(.callout).foregroundStyle(palette.secondary)
            Button(state.text("activityAccept")) {
                tracker.setTrackingEnabled(true)
                nav(.overview)
            }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).disabled(tracker.error)
        }
    }
}

/// Live state is independent of the draft and available wherever protection
/// is displayed. The stop action never edits rules or calendar events.
private struct ProtectionLiveStatus: View {
    @ObservedObject var state:AppState
    @ObservedObject var tracker:ActivityTracker
    let palette:FocusPalette
    let onConsent:()->Void
    private func t(_ ru:String,_ en:String)->String{state.language=="ru" ? ru:en}
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if !tracker.enabled {
                HStack(spacing:10) {
                    Image(systemName:"shield.slash").font(.system(size:19)).foregroundStyle(palette.secondary)
                    VStack(alignment:.leading,spacing:3) {
                        Text(t("Защита не работает","Protection is inactive")).font(.callout.weight(.semibold))
                        Text(t("Включи учёт приложений","Enable app tracking")).font(.caption).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength:4)
                    Button(t("Включить","Enable"),action:onConsent).buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:30,compact:true))
                }
            } else if let window=tracker.activeCalendarProtection.first {
                let end=tracker.activeCalendarProtection.map(\.end).max() ?? window.end
                HStack(spacing:10) {
                    Image(systemName:"lock.shield.fill").font(.system(size:20)).foregroundStyle(palette.accentLabel)
                    VStack(alignment:.leading,spacing:4) {
                        Text(window.title).font(.callout.weight(.semibold)).lineLimit(2)
                        Text(t("Защита до ","Protected until ") + end.formatted(.dateTime.locale(state.locale).hour().minute()) +
                             (tracker.activeCalendarProtection.count>1 ? t(" · несколько занятий"," · multiple activities"):""))
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength:0)
                }
                Button(t("Приостановить до конца занятия","Pause until activity ends")){_=tracker.pauseCalendarProtection()}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                    .accessibilityIdentifier("focus.protection.calendar-pause")
            } else if tracker.calendarProtectionPaused {
                HStack {
                    Label(t("Защита календаря на паузе","Calendar protection paused"),systemImage:"pause.circle").font(.callout)
                    Spacer(minLength:4)
                    Button(t("Возобновить","Resume")){tracker.resumeCalendarProtection()}
                        .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
                        .accessibilityIdentifier("focus.protection.calendar-resume")
                }
            } else if tracker.strictProfileRunning {
                Label(t("Строгий фокус активен. Приостанови таймер или заверши занятие перед изменением правил.",
                        "Strict focus is active. Pause the timer or finish the activity before editing."),systemImage:"lock.shield")
                    .font(.callout).fixedSize(horizontal:false,vertical:true)
            } else if let next=tracker.nextCalendarProtection {
                Label(t("Следом: ","Next: ")+next.title+" · "+next.start.formatted(.dateTime.locale(state.locale).hour().minute()),systemImage:"calendar.badge.clock")
                    .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            } else {
                Label(t("Сейчас ограничений по календарю нет","No calendar restrictions right now"),systemImage:"shield")
                    .font(.callout).foregroundStyle(palette.secondary)
            }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(palette.elevated,in:RoundedRectangle(cornerRadius:12))
    }
}

/// Rules describe the selected profile, not a claim that every target is
/// currently blocked. An actual shield still depends on the foreground app.
private struct TimerProtectionSummary: View {
    @ObservedObject var state: AppState
    let rules: ActivityTracker.TimerProtection
    let palette: FocusPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ProtectionViewState private var expanded = false
    @ProtectionViewState private var names: [String] = []

    private func t(_ ru: String, _ en: String) -> String { state.language == "ru" ? ru : en }
    private func time(_ date: Date) -> String { date.formatted(.dateTime.locale(state.locale).hour().minute()) }

    private var title: String {
        switch rules.phase {
        case .running: return state.day.active == nil ? t("Правила фокуса включены", "Focus rules on") : t("Правила занятия включены", "Activity rules on")
        case .paused(let until): return t("Правила таймера на паузе до ", "Timer rules paused until ") + time(until)
        case .unavailable: return t("Защита таймера недоступна", "Timer protection unavailable")
        case .ready:
            if state.timer.phase != .focus { return t("На перерыве правила таймера выключены", "Timer rules off during breaks") }
            if state.timer.remaining == 0 { return t("Фокус завершён", "Focus finished") }
            if state.hasOpenInterval { return t("Фокус на паузе", "Focus paused") }
            return t("При запуске фокуса", "When focus starts")
        }
    }

    private var counts: String {
        var parts = [String]()
        if !rules.applications.isEmpty { parts.append(t("Приложения", "Apps") + " · \(rules.applications.count)") }
        if !rules.websites.isEmpty { parts.append(t("Сайты", "Sites") + " · \(rules.websites.count)") }
        if rules.strict { parts.append(t("Без исключений", "No exceptions")) }
        return parts.joined(separator: "    ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .focuselle(0.16)) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: rules.mode.symbol).font(.system(size: 16)).frame(width: 22)
                        .foregroundStyle(palette.accentLabel)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title + " · " + rules.mode.title(russian: state.language == "ru"))
                            .font(.callout.weight(.semibold))
                        Text(counts).font(.caption).foregroundStyle(palette.secondary)
                    }.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(WorkspaceRowStyle(palette: palette))
            .accessibilityValue(expanded ? t("Свернуть список", "Hide list") : t("Показать список", "Show list"))
            .accessibilityIdentifier("focus.protection.timer-rules")
            if let until = rules.exceptionUntil {
                Label(t("Есть исключение до ", "Temporary exception until ") + time(until), systemImage: "clock")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            if expanded {
                Divider().overlay(palette.border)
                if !names.isEmpty { Label(names.joined(separator: ", "), systemImage: "app") }
                if !rules.websites.isEmpty { Label(rules.websites.sorted().joined(separator: ", "), systemImage: "globe") }
            }
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
        .padding(12).background(palette.elevated, in: RoundedRectangle(cornerRadius: 12))
        .task(id: expanded ? rules.applications : []) {
            // Resolve names only on expansion, never on a timer tick.
            names = expanded ? rules.applications.map(ActivityView.name).sorted() : []
        }
    }
}

private struct WebsiteProtectionNotice: View {
    @ObservedObject var browser: BrowserActivity
    let ru: Bool
    var body: some View {
        if !browser.enabled || browser.status == "off" {
            Label(ru ? "Для сайтов включи учёт в настройках защиты." : "Enable website tracking in protection settings.", systemImage: "globe")
        } else if browser.status == "unsupported" {
            Label(ru ? "Выбранный браузер не поддерживается." : "The selected browser is unsupported.", systemImage: "globe")
        } else if browser.status != "connected" {
            Label(ru ? "Нет сигнала от расширения браузера." : "Waiting for the browser extension.", systemImage: "globe")
        }
    }
}

/// Compact status and one settings entry point on Focus and Applications.
struct FocusProtectionCard: View {
    @ObservedObject var state:AppState
    @ObservedObject var tracker:ActivityTracker
    let palette:FocusPalette
    @ProtectionViewState private var consentOpen = false
    private func t(_ ru:String,_ en:String)->String{state.language=="ru" ? ru:en}
    var body:some View {
        if tracker.proProtectionEntitled,let settings=tracker.proProtectionSettings {
            let timer = tracker.timerProtection()
            let windows = tracker.activeCalendarProtection
            let calendarSites = windows.contains { window in
                guard let mode = settings.calendarProtectionMode(for: window.category) else { return false }
                return !settings[mode].websites.isEmpty
            }
            VStack(alignment:.leading,spacing:10) {
                Button {state.openProtection()} label:{
                    HStack(spacing:9) {
                        Image(systemName:tracker.strictProfileRunning ? "lock.shield.fill":"shield")
                        Text(t("Защита фокуса","Focus protection")).font(.headline)
                        ProBadge(palette:palette)
                        Spacer(minLength:2)
                        Text(t("Настроить","Configure")).font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                        Image(systemName:"chevron.right").font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                    }.frame(minHeight:30).contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityIdentifier("focus.protection.rules")
                if tracker.error {
                    Text(state.text("activityStorageError")).font(.callout).foregroundStyle(palette.error)
                } else {
                    if tracker.enabled {
                        if let timer {
                            TimerProtectionSummary(state: state, rules: timer, palette: palette)
                                .id(settings.accountID + timer.mode.rawValue)
                        } else if windows.isEmpty && !tracker.calendarProtectionPaused && tracker.nextCalendarProtection == nil {
                            Text(t("Для таймера нет правил. Выбери приложения или сайты в настройках.",
                                   "No timer rules. Choose apps or websites in settings."))
                                .font(.callout).foregroundStyle(palette.secondary)
                        }
                    }
                    if !tracker.enabled || !windows.isEmpty || tracker.calendarProtectionPaused ||
                        (tracker.nextCalendarProtection != nil && timer?.phase != .running) {
                        ProtectionLiveStatus(state:state,tracker:tracker,palette:palette,onConsent:{consentOpen = true})
                    }
                    if tracker.enabled && (timer?.websites.isEmpty == false || calendarSites) {
                        WebsiteProtectionNotice(browser: state.browser, ru: state.language == "ru")
                            .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.foregroundStyle(palette.ink).padding(14).workspacePanel(palette,radius:18)
            .focuselleSheet(isPresented: $consentOpen, confirmOnBackdrop: false) {
                ActivityConsentPrompt(state: state, tracker: tracker)
            }
        }
    }
}

/// Legacy Pro-page entry is just the same compact route, not a second editor.
struct ProProtectionView: View {
    @ObservedObject var state:AppState
    @ObservedObject var tracker:ActivityTracker
    let palette:FocusPalette
    var body:some View {FocusProtectionCard(state:state,tracker:tracker,palette:palette)}
}
