import SwiftUI

private typealias ProViewState<Value> = SwiftUI.State<Value>

struct ProBadge: View {
    let palette: FocusPalette
    var body: some View {
        Text("Pro")
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(palette.selected, in: Capsule())
            .foregroundStyle(palette.ink)
            .fixedSize()
            .accessibilityLabel("Focuselle Pro")
    }
}

struct ProfilePlanRow: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            let status = state.planStatus.publicPreview
            let ru = state.language == "ru"
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    summary(status, ru).fixedSize()
                    Spacer(minLength: 0)
                    action(status, ru).fixedSize()
                }
                VStack(alignment: .leading, spacing: 10) {
                    summary(status, ru)
                    action(status, ru)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func summary(_ status: PlanStatus, _ ru: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "creditcard").font(.system(size: 18)).foregroundStyle(palette.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(status.name(ru)).font(.system(size: 14, weight: .medium))
                Text(status.detail(ru, state.locale)).font(.system(size: 12))
                    .foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func action(_ status: PlanStatus, _ ru: Bool) -> some View {
        Button(status.action(ru)) { state.openPlanComparison() }
            .buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: status == .free, minimumHeight: 32, rounded: true))
            .accessibilityIdentifier("profile.plans")
    }
}

private extension PlanStatus {
    var publicPreview:PlanStatus {
        guard !ProBillingClient.releaseEnabled else{return self}
        switch self {
        case .unavailable,.checking: return .free
        default:return self
        }
    }
    var isPro: Bool {
        if case .pro = self { return true }
        return false
    }
    func name(_ ru: Bool) -> String {
        switch self {
        case .guest: return ru ? "Гостевой режим" : "Guest mode"
        case .free: return "Focuselle Free"
        case .pro: return "Focuselle Pro"
        default: return ru ? "Тариф" : "Plan"
        }
    }
    func detail(_ ru: Bool, _ locale: Locale) -> String {
        switch self {
        case .guest: return ru ? "Бесплатные функции на этом Mac" : "Free features on this Mac"
        case .free: return ProBillingClient.releaseEnabled ? (ru ? "Бесплатный план" : "Free plan") : (ru ? "Бесплатный план · Pro скоро" : "Free plan · Pro coming soon")
        case .checking: return ru ? "Проверяем подписку…" : "Checking subscription…"
        case .unavailable: return ru ? "Не удалось подтвердить план" : "Could not verify your plan"
        case .pending: return ru ? "Ожидаем подтверждения Pro" : "Pro activation pending"
        case .pro(let date):
            return (ru ? "Доступ до " : "Access until ") + date.formatted(.dateTime.day().month(.wide).year().locale(locale))
        }
    }
    func action(_ ru: Bool) -> String {
        switch self {
        case .pro: return ru ? "Мой план" : "My plan"
        case .free: return ru ? "Обновить план" : "Upgrade plan"
        default: return ru ? "Сравнить планы" : "Compare plans"
        }
    }
}

struct PlanComparisonPage: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    private var ru: Bool { state.language == "ru" }
    private func text(_ russian: String, _ english: String) -> String { ru ? russian : english }

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width >= 660
            let columns = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: wide ? 2 : 1)
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                let status = state.planStatus.publicPreview
                VStack(alignment: .leading, spacing: 0) {
                    Button { state.closePlanComparison() } label: {
                        Label(text("Назад", "Back"), systemImage: "chevron.left")
                            .font(.system(size: 13, weight: .medium)).padding(8).contentShape(Rectangle())
                    }
                    .buttonStyle(WorkspaceRowStyle(palette: palette))
                    .accessibilityIdentifier("plans.back")
                    .keyboardShortcut(.cancelAction)
                    .padding(.leading, -8).padding(.vertical, 12)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            Text(status.action(ru)).font(.system(size: 28, weight: .medium)).accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: columns, spacing: 16) {
                                ForEach(!wide && status.isPro ? [true, false] : [false, true], id: \.self) { pro in
                                    card(pro: pro, current: pro ? status.isPro : status == .free, compact: !wide)
                                }
                            }
                            if state.hasPro {usageGuide}
                            footer(status)
                            if ProBillingClient.releaseEnabled, let project = account.project,
                               let session = account.session, !account.offline, !session.isExpired {
                                ProBillingPanel(state: state, account: account, project: project, palette: palette)
                                    .id(session.account.id)
                            }
                            #if FOCUSELLE_DEMO_CHECKOUT
                            if ProcessInfo.processInfo.environment["FOCUSELLE_TEST_CHECKOUT"] == "1",
                               let project = account.project, let session = account.session,
                               !account.offline, !session.isExpired {
                                CheckoutTestPanel(account: account, project: project, russian: ru, palette: palette)
                                    .id(session.account.id)
                            }
                            #endif
                        }.padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading)
                    }.scrollBounceBehavior(.basedOnSize)
                }
                .foregroundStyle(palette.ink)
                .padding(.horizontal, area.size.width < 440 ? 16 : 28)
                .frame(maxWidth: 836, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }

    private func card(pro: Bool, current: Bool, compact: Bool) -> some View {
        let items = pro ? [
            text("Всё из Free", "Everything in Free"),
            text("Подробный учёт активных приложений", "Detailed active app tracking"),
            text("Сверка рабочего дня без таймера", "Review your day without a timer"),
            text("Рекомендации по времени на основе истории", "Time recommendations based on history"),
            text("Защита приложений и сайтов по таймеру и календарю", "App and website protection by timer and calendar"),
            text("Дополнительные инструменты календаря", "Additional calendar tools")
        ] : [
            text("Таймер фокуса", "Focus timer"), text("Планировщик дня", "Day planner"),
            text("Привычки", "Habits"), text("Цели", "Goals"),
            text("Базовая статистика", "Basic statistics"), text("Синхронизация с аккаунтом", "Account sync")
        ]
        return VStack(alignment: .leading, spacing: compact ? 10 : 16) {
            HStack(spacing: 8) {
                Text(pro ? "Pro" : "Free").font(.system(size: 19, weight: .semibold))
                Spacer(minLength: 0)
                if current {
                    Text(text("Текущий план", "Current plan")).font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9).padding(.vertical, 5).background(palette.selected, in: Capsule())
                }
            }.frame(minHeight: 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(pro ? "249 ₽" : "0 ₽").font(.system(size: 27, weight: .semibold))
                    Text(text("/ месяц", "/ month")).font(.callout).foregroundStyle(palette.secondary)
                }
                Text(pro ? text("Планируемая цена", "Planned price") : text("Без оплаты", "No payment required"))
                    .font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
            Divider()
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                    Text(item).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(compact ? 14 : 18).frame(maxWidth: .infinity, alignment: .leading).workspacePanel(palette, radius: 14)
    }

    private var usageGuide:some View {
        VStack(alignment:.leading,spacing:4) {
            Text(text("Где найти возможности Pro","Where to find Pro tools")).font(.headline).padding(.bottom,5)
            guideRow("clock.arrow.circlepath",text("Фактический день","Actual day"),text("Прогресс · учти работу, даже если забыл таймер","Progress · log work even if you forgot the timer")) {
                state.screen = .activity;state.progressSection = .apps;state.selectReportPeriod(.today)
            }
            Divider()
            guideRow("calendar.badge.clock",text("Подобрать время","Find time"),text("Календарь · проверь предложение до добавления","Calendar · preview a plan before adding it")) {
                state.plannerDate = .now;state.openPro(.plan)
            }
            Divider()
            guideRow("square.stack",text("Повторить распорядок","Reuse a routine"),text("Календарь · сохрани и повтори расписание","Calendar · save and repeat a routine")) {
                state.plannerDate = .now;state.openPro(.templates)
            }
            Divider()
            guideRow("chart.bar.xaxis",text("Точнее планировать","Plan more accurately"),text("Прогресс → Разбор · сравни план и факт","Progress → Review · compare plan and actual")) {
                state.openPro(.report)
            }
            Divider()
            guideRow("shield",text("Защита фокуса","Focus protection"),text("Календарь и фокус · выбери приложения и категории","Calendar and focus · choose apps and categories")) {
                state.openPro(.protect)
            }
        }.padding(16).workspacePanel(palette,radius:14)
    }
    private func guideRow(_ symbol:String,_ title:String,_ detail:String,action:@escaping ()->Void)->some View {
        Button(action:action) {
            HStack(spacing:10) {
                Image(systemName:symbol).font(.system(size:16)).frame(width:30,height:30).foregroundStyle(palette.secondary)
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.system(size:14,weight:.medium))
                    Text(detail).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:4);Image(systemName:"arrow.up.right").font(.caption).foregroundStyle(palette.secondary)
            }.padding(.vertical,7).contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette:palette))
    }
    @ViewBuilder private func footer(_ status: PlanStatus) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            switch status {
            case .pro:
                Text(status.detail(ru, state.locale))
                if state.hasPro {
                    Button(text("Перейти к учёту времени", "Go to time review")) {state.screen = .activity;state.progressSection = .apps;state.selectReportPeriod(.today)}
                        .buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true))
                } else {
                    Text(text("Для работы с Pro включи синхронизацию в профиле.", "Enable sync in your profile to use Pro tools."))
                    Button(text("В профиль", "Open profile")) { state.openAccountProfile() }
                        .buttonStyle(WorkspaceActionStyle(palette: palette))
                }
            case .guest:
                Text(text("Войди, чтобы проверить план и включить синхронизацию.", "Sign in to check your plan and enable sync."))
                Button(text("Войти", "Sign in")) { state.openAccountAuth() }
                    .buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true))
            case .unavailable, .pending:
                Text(status.detail(ru, state.locale))
                Button(text("Проверить ещё раз", "Check again")) { Task { await state.refreshProEntitlement(force: true) } }
                    .buttonStyle(WorkspaceActionStyle(palette: palette))
            case .checking: Text(status.detail(ru, state.locale))
            case .free: EmptyView()
            }
            if !state.proVerified && (!ProBillingClient.releaseEnabled || account.offline || account.session == nil) {
                Text(text("Оформление Pro пока недоступно.", "Pro purchases are not available yet."))
            }
        }.font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct ProShortcut: View {
    @ObservedObject var state: AppState
    let page: ProPage
    let palette: FocusPalette
    var body: some View {
        Button { state.openPro(page) } label: {
            HStack(spacing: 12) {
                Image(systemName: page.symbol).font(.system(size: 16, weight: .medium)).frame(width: 32,height: 32)
                    .background(palette.elevated,in:RoundedRectangle(cornerRadius: 9))
                VStack(alignment:.leading,spacing:3) {
                    Text(page.title(state.language=="ru")).font(.system(size:14,weight:.semibold))
                    Text(page.detail(state.language=="ru")).font(.system(size:11)).foregroundStyle(palette.secondary).lineLimit(2)
                }
                Spacer()
                if !state.hasPro { ProBadge(palette:palette) } else { Image(systemName:state.proSheet == page ? "chevron.up" : "chevron.down").foregroundStyle(palette.secondary) }
            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                .workspacePanel(palette,radius:14)
        }.buttonStyle(FocusPressStyle())
    }
}

struct ProHubView: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    @FocuselleDismiss private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ProViewState<ProPage> private var page: ProPage
    let expandPlannerControls: Bool
    init(state:AppState,palette:FocusPalette,entry:ProPage,expandPlannerControls: Bool = false) {
        self.state=state;self.palette=palette;self.expandPlannerControls=expandPlannerControls;_page=ProViewState(initialValue:entry)
    }
    private var ru:Bool { state.language=="ru" }
    private func text(_ ru:String,_ en:String)->String { self.ru ? ru:en }
    var body:some View {
        TimelineView(.periodic(from:.now,by:15)) { _ in
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                if page != .overview && state.hasPro {
                    Button {withAnimation(reduceMotion ? nil:.focuselle(0.20)){page = .overview}} label: {
                        HStack(spacing:5) {
                            Image(systemName:"chevron.left").font(.system(size:13,weight:.medium))
                            Text("Focuselle").font(.system(size:13,weight:.medium))
                        }.padding(.horizontal,8).frame(height:32)
                    }.buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(text("Назад к Pro","Back to Pro"))
                } else {
                    Text("Focuselle").font(.system(size:14,weight:.medium))
                }
                ProBadge(palette:palette)
                Spacer(minLength:0)
                Button {dismiss()} label:{Image(systemName:"xmark").font(.system(size:12,weight:.medium)).frame(width:32,height:32)}
                    .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(text("Закрыть","Close"))
                    .keyboardShortcut(.cancelAction)
            }.padding(.horizontal,16).frame(height:44)
            Divider()
            Group {
                if state.hasPro && (page == .plan || page == .adapt) {
                    ProPlannerPanel(state:state,palette:palette,adaptive:page == .adapt,expandControls:expandPlannerControls).id(page)
                } else {
                    ScrollView {
                        VStack(alignment:.leading,spacing:20) {
                            if page == .overview || !state.hasPro {overview}
                            else {
                                switch page {
                                case .report: ProAnalyticsPanel(state:state,palette:palette,onPlan:{withAnimation(reduceMotion ? nil:.focuselle(0.20)){page = .plan}})
                                case .protect: ProProtectionView(state:state,tracker:state.activity,palette:palette)
                                case .templates: ProTemplatesPanel(state:state,palette:palette)
                                default: overview
                                }
                            }
                        }.padding(24).frame(maxWidth:720,alignment:.leading).frame(maxWidth:.infinity)
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }.id(page).transition(.opacity)
                .animation(reduceMotion ? nil:.focuselle(0.20),value:page)
        }.foregroundStyle(palette.ink).background(palette.background)
            .frame(minWidth:340,idealWidth:660,minHeight:420,idealHeight:720)
        }.tint(palette.accent).focusellePanelEntrance().task {await state.refreshProEntitlement()}
    }

    private var overview:some View {
        VStack(alignment:.leading,spacing:20) {
            VStack(alignment:.leading,spacing:6) {
                Text("Focuselle Pro").font(.system(size:28,weight:.medium))
                Text(text("Планируй день вокруг целей и уделяй время важному.","Plan your day around goals and make time for what matters."))
                    .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if !state.hasPro {
                Button(text("Сравнить планы","Compare plans")) {dismiss();state.openPlanComparison()}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
            }
            VStack(spacing:0) {
                let pages=ProPage.allCases.filter{$0 != .overview}
                ForEach(pages) {entry in
                    Button {if state.hasPro {withAnimation(reduceMotion ? nil:.focuselle(0.20)){page=entry}}} label:{
                        HStack(spacing:12) {
                            Image(systemName:entry.symbol).font(.system(size:17,weight:.medium)).foregroundStyle(palette.secondary)
                                .frame(width:24)
                            VStack(alignment:.leading,spacing:4) {
                                Text(entry.title(ru)).font(.system(size:15,weight:.medium))
                                Text(entry.detail(ru)).font(.system(size:12)).foregroundStyle(palette.secondary)
                                    .fixedSize(horizontal:false,vertical:true)
                            }
                            Spacer(minLength:4)
                            Image(systemName:state.hasPro ? "chevron.right":"lock").font(.system(size:12)).foregroundStyle(palette.secondary)
                        }.padding(.horizontal,16).padding(.vertical,14).frame(maxWidth:.infinity,alignment:.leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(WorkspaceRowStyle(palette:palette)).disabled(!state.hasPro)
                    if entry != pages.last {Divider().padding(.leading,52)}
                }
            }.workspacePanel(palette,radius:16)
        }
    }
}

/// Calendar-local panel. The existing title, navigation and date controls
/// stay visible. This component never opens a window or a global Pro hub.
struct CalendarProTools: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let page: ProPage
    var compact: Bool
    var onPreview: (ProWorkspacePlan?) -> Void = { _ in }
    var onLocate: (Int) -> Void = { _ in }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Image(systemName:page.symbol).foregroundStyle(palette.secondary)
                Text(page.title(state.language == "ru")).font(.system(size:13,weight:.medium)).lineLimit(1)
                Spacer(minLength:0)
                ProBadge(palette:palette)
                Button { state.proSheet=nil } label:{
                    Image(systemName:"xmark").font(.system(size:11,weight:.medium)).frame(width:30,height:30)
                }
                .buttonStyle(WorkspaceRowStyle(palette:palette))
                .accessibilityLabel(state.language == "ru" ? "Закрыть панель календаря" : "Close calendar panel")
                .keyboardShortcut(.cancelAction)
            }.padding(.horizontal,12).frame(height:42)
            Divider()
            if page == .templates {
                ScrollView {
                    ProTemplatesPanel(state:state,palette:palette,embedded:true)
                        .padding(14).frame(maxWidth:.infinity,alignment:.leading)
                }.scrollBounceBehavior(.basedOnSize)
            } else {
                ProPlannerPanel(state:state,palette:palette,adaptive:page == .adapt,embedded:true,onPreview:onPreview,onLocate:onLocate)
            }
        }
        .foregroundStyle(palette.ink).background(palette.background)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .clipShape(RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(palette.border,lineWidth:1).allowsHitTesting(false))
        .accessibilityIdentifier("calendar.pro.context")
        .id(page.rawValue+"|"+LocalDay.string(state.plannerDate))
    }
}

private struct ProDateControl: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let title: String
    @Binding var date: Date
    var earliest: Date? = nil
    @ProViewState<Bool> private var showing = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 4)
            Button { showing = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar").font(.system(size: 12)).foregroundStyle(palette.secondary)
                    Text(date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated).year()))
                        .font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(palette.secondary)
                }.padding(.horizontal, 12).frame(minHeight: 32).background(palette.elevated, in: palette.actionShape)
                    .contentShape(Rectangle())
            }.buttonStyle(WorkspaceRowStyle(palette: palette))
                .accessibilityLabel(title + ", " + date.formatted(.dateTime.locale(state.locale).day().month(.wide).year()))
                .popover(isPresented: $showing) {
                    PlannerCalendar(state: state, selected: date, palette: palette, earliestDate: earliest) { selected in
                        date = selected; showing = false
                    }.padding(16).foregroundStyle(palette.ink).tint(palette.accent)
                }
        }.frame(minHeight: 34)
    }
}

/// The goal itself owns its planning preferences. The calendar reads these
/// settings, so a user never has to open the planner just to change a deadline.
struct ProGoalPlanningControl: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let goal: PersonalGoal
    @ProViewState<Bool> private var showing = false
    @ProViewState<String> private var issue = ""
    private func t(_ ru:String,_ en:String)->String {state.language=="ru" ? ru:en}
    private var preference:ProGoalPreference {
        state.day.proGoalPreferences?.first{$0.id==goal.id} ?? .init(id:goal.id)
    }
    private func title(_ priority:Int)->String {
        switch priority {
        case 1:return t("Низкий","Low")
        case 3:return t("Высокий","High")
        default:return t("Обычный","Normal")
        }
    }
    private var deadline:String {
        preference.deadlineDay.flatMap{LocalDay.date($0)}?.formatted(.dateTime.locale(state.locale).day().month(.abbreviated).year()) ?? t("Без срока","No deadline")
    }
    private func change(scope:UUID,expected:ProGoalPreference,_ edit:(inout ProGoalPreference)->Void) {
        var next=expected;edit(&next)
        issue = state.updateProGoalPreference(next,workspace:scope,expected:expected) ? "" :
            t("Цель или аккаунт изменились. Открой настройки снова.","The goal or account changed. Reopen settings.")
    }
    var body: some View {
        if state.hasPro && !state.dayError && state.storageReady {
            let scope=state.proWorkspaceGeneration, current=preference
            Button {issue="";showing=true} label:{
                HStack(spacing:8) {
                    Image(systemName:"flag").font(.system(size:14,weight:.medium))
                        .foregroundStyle(palette.secondary)
                    VStack(alignment:.leading,spacing:4) {
                        Text(t("Приоритет и срок","Priority and deadline")).font(.system(size:13,weight:.medium))
                        Text(title(current.priority)+" · "+deadline).font(.caption).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength:4)
                    Image(systemName:"slider.horizontal.3").font(.system(size:14)).foregroundStyle(palette.secondary)
                }.padding(9).contentShape(Rectangle())
            }.buttonStyle(WorkspaceRowStyle(palette:palette))
                .background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
                .accessibilityIdentifier("goal.pro.planning")
                .popover(isPresented:$showing) {
                    VStack(alignment:.leading,spacing:12) {
                        Text(t("Приоритет и срок","Priority and deadline")).font(.headline)
                        Text(t("Умный план учитывает эти параметры при поиске времени для цели.",
                               "Smart planning uses these settings to find time for this goal."))
                            .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                        ProSegments(title:t("Приоритет","Priority"),selection:Binding(
                            get:{current.priority},set:{value in change(scope:scope,expected:current){$0.priority=value}}),
                            options:(1...3).map{($0,title($0))},palette:palette)
                        Toggle(t("Установить срок","Set deadline"),isOn:Binding(
                            get:{current.deadlineDay != nil},set:{enabled in
                                change(scope:scope,expected:current){$0.deadlineDay=enabled ? LocalDay.string(Date()):nil}
                            })).toggleStyle(ProToggleStyle(palette:palette))
                        if current.deadlineDay != nil {
                            ProDateControl(state:state,palette:palette,title:t("Срок","Deadline"),date:Binding(
                                get:{current.deadlineDay.flatMap{LocalDay.date($0)} ?? Date()},
                                set:{date in change(scope:scope,expected:current){$0.deadlineDay=LocalDay.string(date)}}),
                                earliest:Calendar.current.startOfDay(for:Date()))
                        }
                        if !issue.isEmpty {Text(issue).font(.caption).foregroundStyle(palette.secondary)}
                        Button(t("Готово","Done")){showing=false}
                            .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
                    }.padding(16).frame(width:300).foregroundStyle(palette.ink).background(palette.panel)
                        .tint(palette.accent).focusellePanelEntrance()
                }
                .onChange(of:state.proWorkspaceGeneration){_,_ in showing=false;issue=""}
        }
    }
}

private struct ProNumberControl: View {
    let palette: FocusPalette
    let title: String
    @Binding var value: Int
    let limits: ClosedRange<Int>
    var step: Int = 1
    var unit: String = ""
    private var boundedValue: Binding<Int> {
        Binding(get: { value }, set: { value = min(limits.upperBound, max(limits.lowerBound, $0)) })
    }
    var body: some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:8) {
                Text(title).font(.system(size:13,weight:.medium)).fixedSize()
                Spacer(minLength:4); stepper
            }
            VStack(alignment:.leading,spacing:6) {
                Text(title).font(.system(size:13,weight:.medium))
                stepper
            }
        }.frame(minHeight:34)
    }
    private var stepper:some View {
        HStack(spacing:4) {
            adjustment(-step,symbol:"minus").disabled(value <= limits.lowerBound)
            TextField(title,value:boundedValue,format:.number.grouping(.never))
                .textFieldStyle(.plain).multilineTextAlignment(.center).font(.system(size:13,weight:.medium))
                .monospacedDigit().frame(width:44).accessibilityLabel(title).tint(palette.accent)
            if !unit.isEmpty {Text(unit).font(.caption).foregroundStyle(palette.secondary)}
            adjustment(step,symbol:"plus").disabled(value >= limits.upperBound)
        }.padding(3).background(palette.elevated,in:palette.actionShape).fixedSize()
    }
    private func adjustment(_ delta: Int, symbol: String) -> some View {
        Button { boundedValue.wrappedValue = value + delta } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette: palette)).accessibilityLabel(symbol == "plus" ? "+" : "−")
    }
}

struct ProPlannerPanel: View {
    @ObservedObject var state:AppState
    let palette:FocusPalette
    let adaptive:Bool
    var expandControls: Bool = false
    var embedded: Bool = false
    var onPreview: (ProWorkspacePlan?) -> Void = { _ in }
    var onLocate: (Int) -> Void = { _ in }
    @ProViewState<Int> private var budget = 120
    @ProViewState<Bool> private var limitBudget = false
    @ProViewState<Bool> private var includeHabits = true
    @ProViewState<NativeProPlanning.BudgetSuggestion?> private var habitBudgetSuggestion = nil
    @ProViewState<Bool> private var customStart = false
    @ProViewState<Int> private var startMinute = 540
    @ProViewState<Bool> private var requiresStart = false
    @ProViewState<Set<String>> private var moves = []
    @ProViewState<Bool> private var suppressMoveRecalculation = false
    @ProViewState<Task<Void,Never>?> private var calculationTask = nil
    @ProViewState<UUID?> private var workspace: UUID? = nil
    @ProViewState<Int> private var energy = -1
    @ProViewState<Date> private var date = Date()
    @ProViewState<ProWorkspacePlan?> private var draft = nil
    @ProViewState<String> private var message = ""
    @ProViewState<Bool> private var unchanged = false
    @ProViewState<Bool> private var calculating = false
    @FocuselleDismiss private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var ru:Bool{state.language=="ru"}
    private func text(_ r:String,_ e:String)->String{ru ? r:e}
    private func time(_ n:Int)->String{String(format:"%02d:%02d",(n%1440)/60,n%60)}
    private func reason(_ code:String)->String{
        switch code {
        case "user-planned":return text("Из списка без времени","From unscheduled list")
        case "daily-habit":return text("Ежедневная привычка","Daily habit")
        case "missed-activity", "selected-reschedule":return text("Выбранный перенос","Selected reschedule")
        case "goal-behind":return text("Вклад в цель","Goal progress")
        case "concrete-goal-action":return text("Связанное занятие","Linked activity")
        case "deadline":return text("Близкий срок","Deadline soon")
        case "priority":return text("Высокий приоритет","High priority")
        case "history-achievable":return text("По явным отметкам","Based on marked outcomes")
        case "history-conservative":return text("По явным отметкам","Based on marked outcomes")
        case "energy-fit":return text("Подходит по энергии","Fits energy")
        case "partial":return text("Часть цели","Part of the goal")
        case "rest":return text("Восстановление","Recovery")
        default:return text("Подходит по времени","Fits available time")
        }
    }
    private var requestedBudget:Int? {limitBudget ? budget:nil}
    private var requestedStart:Int? {customStart ? startMinute:nil}
    private var moveOptions:[ActivityPlan] {
        guard adaptive else{return []}
        let options=NativeProPlanning.movablePlans(book:state.day,date:date,now:Date())
        let affected=affectedPlans
        return options.sorted { a,b in
            if affected.contains(a.id) != affected.contains(b.id) {return affected.contains(a.id)}
            if a.startMinute != b.startMinute {return (a.startMinute ?? 1440)<(b.startMinute ?? 1440)}
            return a.id<b.id
        }
    }
    private var affectedPlans:Set<String> {
        NativeProPlanning.scheduleConflicts(book:state.day,sessions:state.sessions,date:date,now:Date())
    }
    private func calculate(){
        calculationTask?.cancel();calculationTask=nil;calculating=false
        guard workspace==state.proWorkspaceGeneration,state.hasPro else{
            draft=nil;message=text("Рабочая область изменилась. Открой план снова.","Workspace changed. Reopen the plan.");return
        }
        let eligible=Set(moveOptions.map(\.id))
        if !moves.isSubset(of:eligible) {
            // Do not silently substitute a different transfer after sync.
            draft=nil;message=text("Выбранные занятия изменились. Проверь выбор и пересчитай.","Selected activities changed. Review your selection and recalculate.")
            return
        }
        do {
            let previous=draft?.proposal
            let next=try state.buildProPlan(date:date,budget:requestedBudget,energy:energy<0 ? nil:energy,
                adaptive:adaptive,includeHabits:includeHabits,moveIDs:moves,earliest:requestedStart)
            unchanged=previous?.blocks == next.proposal.blocks && previous?.deferred == next.proposal.deferred &&
                previous?.goalProgress == next.proposal.goalProgress
            draft=next
            requiresStart=false;message=""
        } catch ProWorkspaceFailure.startRequired {
            draft=nil;requiresStart=true;message=""
        } catch ProWorkspaceFailure.invalid {
            draft=nil;requiresStart=false
            message=text("Есть некорректные данные расписания. Проверь календарь и пересчитай.",
                         "Some schedule data is invalid. Check the calendar and recalculate.")
        } catch {draft=nil;message=text("Заверши активное занятие или проверь свободное время.","Finish the active activity or check available time.")}
    }
    private func calculateIfChanged() {
        guard let draft else{calculate();return}
        if draft.date != date || draft.requestedBudget != requestedBudget ||
            draft.requestedStart != requestedStart || draft.energy != (energy<0 ? nil:energy) || draft.moveIDs != moves || draft.includeHabits != includeHabits {calculate()}
    }
    private func scheduleCalculation() {
        calculationTask?.cancel()
        calculating=true
        calculationTask=Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(180))
            guard !Task.isCancelled else{return}
            calculateIfChanged()
            calculating=false
        }
    }
    private func preference(_ goal:PersonalGoal)->ProGoalPreference {state.day.proGoalPreferences?.first {$0.id==goal.id} ?? .init(id:goal.id)}
    private func update(_ old:ProGoalPreference,_ new:ProGoalPreference) {
        guard let workspace,state.updateProGoalPreference(new,workspace:workspace,expected:old) else {
            draft=nil;message=text("Цель изменилась. Открой план снова.","This goal changed. Reopen the plan.");return
        }
        calculate()
    }
    private func priorityBinding(_ goal:PersonalGoal)->Binding<Int>{
        let old=preference(goal)
        return Binding(get:{old.priority},set:{var p=old;p.priority=$0;update(old,p)})
    }
    private func deadlineBinding(_ goal:PersonalGoal)->Binding<Bool>{
        let old=preference(goal)
        return Binding(get:{old.deadlineDay != nil},set:{value in var p=old;p.deadlineDay=value ? LocalDay.string(date):nil;update(old,p)})
    }
    private func deadlineDate(_ goal:PersonalGoal)->Binding<Date>{
        let old=preference(goal)
        return Binding(get:{old.deadlineDay.flatMap{LocalDay.date($0)} ?? date},set:{var p=old;p.deadlineDay=LocalDay.string($0);update(old,p)})
    }
    private var startControls:some View {
        VStack(spacing:5) {
            ProNumberControl(palette:palette,title:text("Часы","Hour"),value:Binding(
                get:{startMinute/60},set:{startMinute=$0*60+startMinute%60}),limits:0...23)
            ProNumberControl(palette:palette,title:text("Минуты","Minute"),value:Binding(
                get:{startMinute%60},set:{startMinute=(startMinute/60)*60+$0}),limits:0...59,step:5)
        }.accessibilityLabel(text("Начало окна","Window start"))
    }
    private func moveBinding(_ id:String)->Binding<Bool> {
        Binding(get:{moves.contains(id)},set:{enabled in
            if enabled{moves.insert(id)}else{moves.remove(id)}
        })
    }
    var body:some View {
        VStack(spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    if !embedded || adaptive || draft == nil {
                        VStack(alignment:.leading,spacing:6) {
                            if !embedded {
                                Text(adaptive ? text("Перестроить день","Adapt your day"):text("Умный план","Smart day plan"))
                                    .font(.system(size:28,weight:.medium))
                            }
                            Text(adaptive ? text("Отметь занятия, которые не успел или хочешь сдвинуть. Новое время появится на сетке до подтверждения.","Select activities you did not finish or want to move. Preview their new times before confirming.") :
                                text("Уже назначенные занятия останутся на месте.","Scheduled activities stay in place."))
                                .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    if !message.isEmpty {
                        Label(message,systemImage:"info.circle").font(.callout).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    if embedded {
                        if adaptive {transferControls(moveOptions).padding(12).workspacePanel(palette,radius:14)}
                        if requiresStart {
                            controls
                        } else {
                            if let draft {proposalSection(draft)}
                            ProDisclosure(title:text("Настроить предложение","Adjust proposal"),palette:palette,initiallyExpanded:expandControls) {
                                controls.padding(.top,10)
                            }.padding(12).workspacePanel(palette,radius:14)
                        }
                    } else {
                        controls
                        if let draft {proposalSection(draft)}
                    }
                }.padding(embedded ? 14 : 24).frame(maxWidth:720,alignment:.leading).frame(maxWidth:.infinity)
            }.scrollBounceBehavior(.basedOnSize)
            Divider()
            plannerFooter
        }
        .onAppear {
            if workspace==nil {
                workspace=state.proWorkspaceGeneration
                date=max(state.plannerDate,Calendar.current.startOfDay(for:Date()))
                habitBudgetSuggestion=NativeProPlanning.observedBudget(book:state.day,sessions:state.sessions,date:date,now:Date())
                calculate()
            }
        }
        .onChange(of:date){_,_ in
            moves=[];customStart=false;requiresStart=false
            habitBudgetSuggestion=NativeProPlanning.observedBudget(book:state.day,sessions:state.sessions,date:date,now:Date())
            calculateIfChanged()
        }
        .onChange(of:energy){_,_ in calculateIfChanged()}
        .onChange(of:budget){_,_ in scheduleCalculation()}
        .onChange(of:limitBudget){_,_ in calculateIfChanged()}
        .onChange(of:includeHabits){_,_ in calculateIfChanged()}
        .onChange(of:customStart){_,_ in calculateIfChanged()}
        .onChange(of:startMinute){_,_ in if !requiresStart {scheduleCalculation()}}
        .onChange(of:moves){_,_ in
            if suppressMoveRecalculation {suppressMoveRecalculation=false}
            else {calculateIfChanged()}
        }
        .onChange(of:draft){_,proposal in onPreview(proposal)}
        .onDisappear{calculationTask?.cancel();onPreview(nil)}
        .onChange(of:state.day.plans(on:date)){_,_ in
            if workspace==state.proWorkspaceGeneration {calculate()}
        }
        .onChange(of:state.goals){_,_ in
            if workspace==state.proWorkspaceGeneration {calculate()}
        }
        .onChange(of:state.proWorkspaceGeneration){_,_ in
            calculationTask?.cancel()
            draft=nil;message=text("Рабочая область изменилась. Открой план снова.","Workspace changed. Reopen the plan.")
        }
    }

    @ViewBuilder private func transferControls(_ options:[ActivityPlan])->some View {
            if options.isEmpty {
                VStack(alignment:.leading,spacing:6) {
                    Text(text("Переносить пока нечего","Nothing to reschedule yet")).font(.system(size:14,weight:.medium))
                    Text(text("Занятия без времени можно распределить по свободным окнам.","Unscheduled activities can still be placed in free time."))
                        .font(.caption).foregroundStyle(palette.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading)
            } else {
                VStack(alignment:.leading,spacing:9) {
                    Text(text("Отметь, что нужно перенести","Select what needs moving")).font(.system(size:13,weight:.semibold))
                    Text(text("Остальные занятия не сдвинутся. Если свободного окна нет, прежнее время сохранится.",
                              "Other activities stay fixed. If no slot fits, the original time stays."))
                        .font(.caption).foregroundStyle(palette.secondary)
                    if !affectedPlans.isEmpty && !affectedPlans.isSubset(of:moves) {
                        Button(text("Выбрать пересекающиеся занятия","Select overlapping activities")) {
                            moves.formUnion(affectedPlans.intersection(Set(options.map(\.id))))
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
                    }
                    if !moves.isEmpty {
                        Button(text("Снять выбор","Clear selection")){moves=[]}
                            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                    }
                    ForEach(options) {plan in
                        Toggle(isOn:moveBinding(plan.id)) {
                            VStack(alignment:.leading,spacing:3) {
                                Text(state.title(plan.item)).font(.callout)
                                if let start=plan.startMinute {
                                    Text(time(start)+"–"+time(start+plan.item.minutes)+" · "+(plan.elapsed(at:Date()) ? text("По плану","As planned"):text("Запланировано","Scheduled")))
                                        .font(.caption).foregroundStyle(palette.secondary)
                                }
                                if moves.contains(plan.id),let next=draft?.proposal.blocks.first(where:{$0.candidateID.flatMap{draft?.sources[$0]?.planID}==plan.id}) {
                                    Label(text("Новое время: ","New time: ")+time(next.startMinute),systemImage:"arrow.right")
                                        .font(.caption.weight(.medium)).foregroundStyle(palette.ink)
                                }
                                if affectedPlans.contains(plan.id) {
                                    Label(text("Пересечение с учтённым временем","Overlaps recorded time"),systemImage:"clock.badge.exclamationmark")
                                        .font(.caption).foregroundStyle(palette.secondary)
                                }
                            }
                        }.toggleStyle(ProToggleStyle(palette:palette,checkbox:true))
                    }
                }.padding(.vertical,4)
            }
            if !moves.isSubset(of:Set(options.map(\.id))) {
                Button(text("Сбросить выбор переносов","Clear selected transfers")) {moves=[]}
                    .buttonStyle(WorkspaceActionStyle(palette:palette))
            }
    }

    private var controls:some View {
        let options=moveOptions
        return VStack(alignment:.leading,spacing:10) {
            if !embedded {
                ProDateControl(state: state, palette: palette, title: text("День", "Day"), date: $date, earliest: Calendar.current.startOfDay(for: Date()))
            }
            if requiresStart {
                VStack(alignment:.leading,spacing:9) {
                    Text(text("С какого времени планировать этот день?","When should planning start on this day?"))
                        .font(.system(size:14,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                    Text(text("Укажи самое раннее время. Сначала увидишь предварительный план.",
                              "Choose the earliest start. You’ll see a preview before anything is added."))
                        .font(.caption).foregroundStyle(palette.secondary)
                    startControls
                }.padding(.vertical,4)
            }
            if adaptive && !embedded {transferControls(options)}
            Divider()
            Text(text("Сколько времени выделить?","How much time to set aside?"))
                .font(.system(size:13,weight:.medium))
            ProSegments(title:text("Время для новых занятий","Time for new activities"),selection:$limitBudget,
                        options:[(false,text("Свободное время","Available time")),(true,text("Ограничить","Set a limit"))],palette:palette)
            if limitBudget {
                ProNumberControl(palette:palette,title:text("Лимит на занятия и отдых","Limit for activities and breaks"),value:$budget,
                    limits:5...1440,step:5,unit:text("мин","min"))
            } else {
                Text(text("Используем доступные окна, но не заполняем день без необходимости.","Use free windows without filling the day unnecessarily."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if let suggestion=habitBudgetSuggestion, (!limitBudget || budget != suggestion.minutes) {
                Button {
                    budget=suggestion.minutes;limitBudget=true
                    calculate()
                } label: {
                    HStack(spacing:8) {
                        Image(systemName:"clock.arrow.circlepath").font(.system(size:14)).foregroundStyle(palette.secondary)
                        VStack(alignment:.leading,spacing:4) {
                            Text(text("По истории · ","From history · ")+state.actualActivityTime(Double(suggestion.minutes*60)))
                                .font(.system(size:13,weight:.medium))
                            Text(text("Ориентир по ","Based on ")+String(suggestion.observedDays)+text(" дням с записями за 14 дней"," logged days in the last 14"))
                                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                        Spacer(minLength:4)
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(palette.secondary)
                    }.padding(8).contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette:palette))
                .accessibilityIdentifier("pro.smartPlan.historyBudget")
            }
            if !adaptive && !(state.day.habitIDs ?? []).isEmpty {
                Toggle(text("Добавить ежедневные привычки","Include daily habits"),isOn:$includeHabits)
                    .toggleStyle(ProToggleStyle(palette:palette))
            }
            Divider()
            ProDisclosure(title:text("Параметры дня","Day preferences"),palette:palette,initiallyExpanded:expandControls) {
                if !requiresStart {
                    Toggle(text("Начать не раньше","Start no earlier than"),isOn:$customStart)
                        .toggleStyle(ProToggleStyle(palette:palette))
                    if customStart {startControls}
                }
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:8) {
                        Text(text("Энергия (необязательно)","Energy (optional)")).font(.system(size:13,weight:.medium)).fixedSize()
                        Spacer(minLength:4); energyMenu
                    }
                    VStack(alignment:.leading,spacing:6) {
                        Text(text("Энергия (необязательно)","Energy (optional)")).font(.system(size:13,weight:.medium))
                        energyMenu
                    }
                }.frame(minHeight:34)
            }
            if !state.goals.isEmpty {
                ProDisclosure(title:text("Приоритеты и сроки целей","Goal priorities and deadlines"),palette:palette,initiallyExpanded:expandControls) {
                    ForEach(state.goals) {goal in
                        VStack(alignment:.leading,spacing:8) {
                            Text(goal.title).font(.system(size:14,weight:.semibold))
                            Text(text("Приоритет","Priority")).font(.caption).foregroundStyle(palette.secondary)
                            ProSegments(title:text("Приоритет","Priority"),selection:priorityBinding(goal),
                                        options:[(1,text("Низкий","Low")),(2,text("Обычный","Normal")),(3,text("Высокий","High"))],palette:palette)
                            Toggle(text("Установить срок","Set deadline"),isOn:deadlineBinding(goal))
                                .toggleStyle(ProToggleStyle(palette:palette))
                            if preference(goal).deadlineDay != nil {ProDateControl(state:state,palette:palette,title:text("Дата","Date"),date:deadlineDate(goal))}
                        }.padding(.vertical,8)
                        if goal.id != state.goals.last?.id {Divider()}
                    }
                }
            }
        }.padding(16).workspacePanel(palette,radius:16)
    }

    private var energyMenu:some View {
        ProChoiceMenu(title:text("Энергия (необязательно)","Energy (optional)"),selection:$energy,
                      options:[(-1,text("Не учитывать","Do not use")),(0,text("Низкая","Low")),
                               (1,text("Средняя","Medium")),(2,text("Высокая","High"))],palette:palette)
    }

    @ViewBuilder private func proposalSection(_ draft: ProWorkspacePlan) -> some View {
        if draft.proposal.errors.isEmpty {
            if embedded {
                previewHeader(draft)
                if !draft.proposal.blocks.isEmpty {agendaPreview(draft);metricSummary(draft)}
            } else {
                previewHeader(draft)
                metricSummary(draft)
                agendaPreview(draft)
            }
        } else {
            VStack(alignment:.leading,spacing:6) {
                Text(text("Проверь календарь","Check the calendar")).font(.system(size:16,weight:.semibold))
                Text(text("Некоторые данные расписания некорректны или конфликтуют. Планы не изменены.",
                          "Some schedule data is invalid or conflicting. No plans have been changed."))
                    .font(.callout).foregroundStyle(palette.secondary)
            }.padding(12).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:12)
        }
        let deferred=draft.proposal.deferred.filter{$0.reason=="no-time"}
        if !deferred.isEmpty {
            VStack(alignment:.leading,spacing:10) {
                Text(text("Не поместилось: ","Deferred: ")+"\(deferred.count)").font(.system(size:14,weight:.semibold))
                ForEach(Array(deferred.prefix(3)),id:\.candidateID) { entry in
                    deferredRow(entry,draft:draft)
                }
                if deferred.count>3 {
                    ProDisclosure(title:text("Ещё ","More: ")+"\(deferred.count-3)",palette:palette) {
                        VStack(alignment:.leading,spacing:10) {
                            ForEach(Array(deferred.dropFirst(3)),id:\.candidateID) { entry in
                                deferredRow(entry,draft:draft)
                            }
                        }.padding(.top,8)
                    }.font(.callout)
                }
            }.padding(12).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:12)
        }
        if draft.proposal.blocks.isEmpty && draft.proposal.errors.isEmpty {
            Text(draft.calendarMinutes == 0 ? text("Свободных окон больше нет. Выбери другой день или освободи время.","No free windows remain. Choose another day or free up time.") :
                 adaptive ? text("Нет выбранных переносов или занятий без времени, которые поместятся в свободные окна.", "No selected transfers or unscheduled activities fit the available time.") :
                 deferred.isEmpty ? (draft.input.goals?.isEmpty != false ? text("Добавь цель или занятие без времени, чтобы составить план.","Add a goal or an unscheduled activity to make a plan.") : text("Проверь остаток целей выше. Дополнительные занятия можно добавить вручную.","Check the remaining goal time above. You can add activities manually.")) : text("Ни одно занятие не помещается в доступное время. Проверь длительность и свободные окна.","No activity fits the available time. Check durations and free windows."))
                .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if !draft.proposal.goalProgress.isEmpty {
            ProDisclosure(title:text("Вклад в цели","Goal progress"),palette:palette) {
                VStack(alignment:.leading,spacing:12) {
                    ForEach(draft.proposal.goalProgress,id:\.goalID){goalRow($0,draft:draft)}
                }.padding(.top,12)
            }.padding(16).workspacePanel(palette,radius:16)
        }
    }

    private var footerStatus:String {
        if calculating {return text("Обновляем предложение…","Updating proposal…")}
        if requiresStart {return text("Начало с ","Start at ")+time(startMinute)}
        if let draft, draft.proposal.errors.isEmpty {
            if draft.proposal.blocks.isEmpty {
                return text("Нечего добавлять. Проверь время и занятия.","Nothing to add. Check the time and activities.")
            }
            return text("Предпросмотр · ","Preview · ")+state.actualActivityTime(Double(draft.proposal.plannedMinutes)*60)
        }
        return text("План пока не изменён","Calendar unchanged")
    }
    private var applicable:Bool {
        guard let draft else{return false}
        return !calculating && state.hasPro && draft.requestedBudget == requestedBudget && draft.requestedStart == requestedStart &&
            draft.moveIDs == moves && draft.includeHabits == includeHabits && workspace == state.proWorkspaceGeneration && draft.date == date &&
            draft.energy == (energy<0 ? nil:energy) && !draft.proposal.blocks.isEmpty && draft.proposal.errors.isEmpty
    }
    private var plannerFooter:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:6) {
                Image(systemName:calculating ? "arrow.clockwise":draft?.proposal.errors.isEmpty == true ? "checkmark.circle":"info.circle").font(.caption)
                Text(footerStatus).font(.caption).monospacedDigit()
                Spacer()
            }.foregroundStyle(palette.secondary)
            if requiresStart {
                Button(text("Показать план","Preview plan")) {
                    customStart=true;calculateIfChanged()
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
                    .disabled(workspace != state.proWorkspaceGeneration || !state.hasPro)
                    .accessibilityIdentifier("pro.smartPlan.previewStart")
            } else if draft?.proposal.blocks.isEmpty != false {
                refreshAction
            } else {
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:8) {refreshAction;Spacer(minLength:0);applyAction}
                    VStack(alignment:.leading,spacing:8){refreshAction;applyAction}.frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }.padding(16).frame(maxWidth:720,alignment:.leading).frame(maxWidth:.infinity)
            .background(palette.background)
    }
    private var refreshAction:some View {
        Button(action:calculate) {
            Label(text("Обновить расчёт","Refresh proposal"),systemImage:"arrow.clockwise").fixedSize()
        }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:36))
            .accessibilityIdentifier("pro.smartPlan.refresh")
            .disabled(workspace != state.proWorkspaceGeneration || !state.hasPro || calculating)
    }
    private var applyAction:some View {
        Button(adaptive ? text("Применить изменения","Apply changes") : text("Добавить в календарь","Add to calendar")){
            guard let draft,applicable else{return}
            do {
                try state.applyProPlan(draft)
                if !moves.isEmpty {suppressMoveRecalculation=true;moves=[]}
                self.draft=nil
                state.plannerDate=draft.date
                state.openPlanner()
                state.proSheet=nil
                if !embedded { dismiss() }
            } catch {
                calculate()
                if self.draft != nil {
                    message=text("План изменился. Проверь новый вариант.","Schedule changed. Review the new proposal.")
                }
            }
        }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
            .accessibilityIdentifier("pro.smartPlan.apply")
            .disabled(!applicable)
    }
    private func previewHeader(_ draft:ProWorkspacePlan)->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:8) {
                Text(text("Предложение на день","Proposed day")).font(.system(size:19,weight:.medium))
                Spacer(minLength:0)
                Text(text("Предпросмотр","Preview")).font(.caption).foregroundStyle(palette.secondary)
            }
            Text(text("Это предпросмотр. Только после подтверждения занятия появятся в календаре.","This is a preview. Confirm to add the activities to your calendar."))
                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            if let days=draft.observedStartDays,draft.startFromHistory {
                Text(text("Начало в ","Start at ")+time(draft.windowStart)+text(" по истории: "," based on ")+String(days)+text(" дн. из последних 28."," days of the last 28."))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }
    private func metricSummary(_ draft:ProWorkspacePlan)->some View {
        let p=draft.proposal
        let denominator=max(1,p.freeMinutes)
        return VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.firstTextBaseline,spacing:6) {
                Text(state.actualActivityTime(Double((p.plannedMinutes+p.restMinutes)*60)))
                    .font(.system(size:30,weight:.medium)).monospacedDigit()
                Text(text("из ","of ")+state.actualActivityTime(Double(p.freeMinutes*60)))
                    .font(.callout).foregroundStyle(palette.secondary)
                Spacer(minLength:4)
            }
            GeometryReader {area in
                let work=CGFloat(p.plannedMinutes)/CGFloat(denominator)
                let rest=CGFloat(p.restMinutes)/CGFloat(denominator)
                ZStack(alignment:.leading) {
                    Capsule().fill(palette.ink.opacity(0.09))
                    HStack(spacing:0) {
                        Rectangle().fill(palette.chartInk).frame(width:area.size.width*work)
                        Rectangle().fill(palette.chartTone(0.35)).frame(width:area.size.width*rest)
                        Spacer(minLength:0)
                    }.clipShape(Capsule())
                }
            }.frame(height:8).accessibilityHidden(true)
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) {usageLegend(p)}
                VStack(alignment:.leading,spacing:6){usageLegend(p)}
            }
            Divider()
            HStack(spacing:8) {
                Image(systemName:"clock").foregroundStyle(palette.secondary)
                Text(time(draft.windowStart)+"–"+time(draft.windowEnd)).monospacedDigit()
                Spacer(minLength:4)
                Text(text("Свободно ","Available ")+state.actualActivityTime(Double(draft.calendarMinutes*60)))
                    .foregroundStyle(palette.secondary)
            }.font(.caption)
            if let requested=draft.requestedBudget,draft.calendarMinutes<requested {
                Text(text("Свободного времени меньше выбранного лимита.","Less free time than your chosen limit."))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:16)
            .animation(reduceMotion ? nil:.focuselle(0.18),value:p.fingerprint)
    }
    @ViewBuilder private func usageLegend(_ p:ProPlanner.Proposal)->some View {
        legend(text("Занятия","Activities"),p.plannedMinutes,opacity:1)
        legend(text("Отдых","Breaks"),p.restMinutes,opacity:0.35)
        legend(text("Остаток","Left"),p.remainingFreeMinutes,opacity:0.09)
    }
    private func legend(_ title:String,_ value:Int,opacity:Double)->some View {
        HStack(spacing:5) {
            Circle().fill(palette.chartTone(opacity)).frame(width:7,height:7)
            Text(title).foregroundStyle(palette.secondary)
            Text(state.actualActivityTime(Double(value*60))).monospacedDigit().fontWeight(.medium)
        }.font(.caption).fixedSize()
    }

    private struct AgendaRow:Identifiable {
        let id:String
        let start:Int
        let end:Int
        let block:ProPlanner.Block?
        let fixed:ActivityPlan?
    }
    private func agendaPreview(_ draft:ProWorkspacePlan)->some View {
        let fixedIDs=Set((draft.input.fixed ?? []).map(\.id))
        let fixed=draft.calendarSnapshot.filter{fixedIDs.contains($0.id) && $0.isOpen}.compactMap{plan -> AgendaRow? in
            guard let start=plan.startMinute else{return nil}
            return .init(id:"fixed-"+plan.id,start:start,end:start+plan.item.minutes,block:nil,fixed:plan)
        }
        let proposed=draft.proposal.blocks.enumerated().map { index,block in
            AgendaRow(id:"proposal-"+String(index),start:block.startMinute,end:block.endMinute,block:block,fixed:nil)
        }
        let rows=(embedded ? proposed : fixed+proposed).sorted{$0.start == $1.start ? $0.id<$1.id : $0.start<$1.start}
        return VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(embedded ? text("Что изменится","Proposed changes") : text("Расписание","Schedule")).font(.system(size:16,weight:.medium))
                Spacer()
                Text(text("Предложено: ","Proposed: ")+String(proposed.count))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            if embedded && !fixed.isEmpty {
                Label(text("Назначенные занятия останутся на месте: ","Scheduled activities stay in place: ")+String(fixed.count),systemImage:"lock")
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
            VStack(spacing:0) {
                ForEach(rows){row in
                    if let block=row.block {blockRow(block,draft:draft)}
                    else if let fixed=row.fixed {
                        HStack(alignment:.top,spacing:12) {
                            VStack(alignment:.leading,spacing:3) {
                                Text(time(row.start)).font(.system(size:13,weight:.medium))
                                Text(time(row.end)).font(.caption).foregroundStyle(palette.secondary)
                            }.frame(width:44,alignment:.leading).monospacedDigit()
                            RoundedRectangle(cornerRadius:2).fill(palette.secondary.opacity(0.35)).frame(width:3)
                            VStack(alignment:.leading,spacing:4) {
                                Text(state.title(fixed.item)).font(.system(size:14,weight:.medium))
                                Label(text("Уже в календаре","Already scheduled"),systemImage:"lock")
                                    .font(.caption).foregroundStyle(palette.secondary)
                            }
                            Spacer(minLength:4)
                            Text(state.actualActivityTime(Double((row.end-row.start)*60))).font(.caption).foregroundStyle(palette.secondary)
                        }.padding(12)
                    }
                    if rows.last?.id != row.id {Divider().padding(.leading,64)}
                }
            }.workspacePanel(palette,radius:16)
        }
    }
    private func goalRow(_ g:ProPlanner.GoalProgress,draft:ProWorkspacePlan)->some View {
        let covered=g.fixedMinutes+g.proposedMinutes
        return VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(state.goals.first{$0.id==g.goalID}?.title ?? g.goalID).font(.system(size:14,weight:.medium))
                Spacer()
                Text(state.actualActivityTime(Double(covered*60))+" / "+state.actualActivityTime(Double(g.targetTodayMinutes*60)))
                    .font(.caption).monospacedDigit().foregroundStyle(palette.secondary)
            }
            ThemeProgressBar(value:Double(min(covered,g.targetTodayMinutes)),total:Double(max(1,g.targetTodayMinutes)),palette:palette)
            Text(text("Уже в календаре: ","Already scheduled: ")+state.actualActivityTime(Double(g.fixedMinutes*60)) +
                 text(" · добавить: "," · proposed: ")+state.actualActivityTime(Double(g.proposedMinutes*60)) +
                 text(" · не покрыто: "," · left: ")+state.actualActivityTime(Double(g.remainingMinutes*60)))
                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func blockRow(_ block:ProPlanner.Block,draft:ProWorkspacePlan)->some View {
        HStack(alignment:.top,spacing:10){
            VStack(alignment:.leading,spacing:3){Text(time(block.startMinute)).font(.system(size:13,weight:.semibold));Text(time(block.endMinute)).font(.caption).foregroundStyle(palette.secondary)}
                .frame(width:44,alignment:.leading).monospacedDigit()
            RoundedRectangle(cornerRadius:2).fill(palette.ink.opacity(block.kind=="break" ? 0.25:0.8)).frame(width:3)
            VStack(alignment:.leading,spacing:4) {
                Text(blockTitle(block,draft:draft)).font(.system(size:14,weight:.semibold))
                if let id = block.candidateID, let prior = draft.sources[id]?.previousStart {
                    Text(prior == block.startMinute ? text("Прежнее время сохранится","Original time stays") : text("Перенос с ", "Moved from ") + time(prior) + " → " + time(block.startMinute))
                        .font(.caption).monospacedDigit()
                }
                Text(block.reasons.filter{$0 != "window-fit"}.map(reason).prefix(2).joined(separator:" · "))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                if let id=block.candidateID,let source=draft.sources[id] {
                    if source.planID==nil && source.item.id.hasPrefix("pro-goal-") {
                        Text(text("Время на цель","Goal time"))
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                    if let evidence=source.evidence {evidenceSummary(evidence,original:source.original != nil)}
                }
            }
            Spacer(minLength:4)
            VStack(alignment:.trailing,spacing:6) {
                Text(state.actualActivityTime(Double(block.minutes*60))).font(.caption).foregroundStyle(palette.secondary)
                if embedded {
                    Button {onLocate(block.startMinute)} label:{
                        Image(systemName:"location").font(.system(size:12,weight:.medium)).frame(width:26,height:26)
                    }.buttonStyle(WorkspaceRowStyle(palette:palette))
                        .help(text("Показать на календаре","Show on calendar"))
                        .accessibilityLabel(text("Показать на календаре","Show on calendar")+" · "+time(block.startMinute))
                }
            }
        }.padding(12)
    }
    @ViewBuilder private func evidenceSummary(_ evidence:ProPlanEvidence,original:Bool)->some View {
        if let median=evidence.median {
            let prefix=original ? text("По истории, без изменения плана: ","History, without changing your plan: "):text("Типичная длительность: ","Typical duration: ")
            let duration=String(median)+" "+text("мин из ","min from ")+String(evidence.durations.count)+text(" записей"," records")
            Text(prefix+duration).font(.caption).foregroundStyle(palette.secondary)
        }
        if evidence.habitDays>0 {
            Text(text("Отметок привычки за 28 дней: ","Habit check-in days in 28 days: ")+String(evidence.habitDays))
                .font(.caption).foregroundStyle(palette.secondary)
        }
        if evidence.done+evidence.partial+evidence.skipped>=3 {
            let done=text("Отметки: выполнено ","Marked: done ")+String(evidence.done)
            let partial=text(", частично ",", partial ")+String(evidence.partial)
            let skipped=text(", пропущено ",", skipped ")+String(evidence.skipped)
            Text(done+partial+skipped).font(.caption).foregroundStyle(palette.secondary)
        }
    }
    @ViewBuilder private func deferredRow(_ entry:ProPlanner.Deferred,draft:ProWorkspacePlan)->some View {
        if let source=draft.sources[entry.candidateID] {
            HStack(alignment:.top,spacing:10) {
                VStack(alignment:.leading,spacing:3) {
                    Text(sourceTitle(source)).font(.callout).fixedSize(horizontal:false,vertical:true)
                    Text(source.planID == nil ? text("Часть цели останется на потом","Goal time remains for later") :
                        (source.previousStart == nil ? text("Останется без времени","Remains unscheduled") : text("Прежнее время сохранится","Keeps its original time")))
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                Spacer(minLength:4)
                Text("\(entry.remainingMinutes) "+text("мин","min")).font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }
    private func sourceTitle(_ source:ProWorkspacePlan.Source)->String {
        let title=state.title(source.item)
        return source.planID==nil && source.item.id.hasPrefix("pro-goal-")
            ? text("Время на цель: ","Goal time: ")+title:title
    }
    private func blockTitle(_ block:ProPlanner.Block,draft:ProWorkspacePlan)->String {
        if let source=block.candidateID.flatMap({draft.sources[$0]}) {return sourceTitle(source)}
        return block.title ?? text("Перерыв","Break")
    }

}

struct ProAnalyticsPanel:View{
    @ObservedObject var state:AppState
    let palette:FocusPalette
    let onPlan: () -> Void
    var range:ReportRange? = nil
    private var ru:Bool{state.language=="ru"}
    private func text(_ r:String,_ e:String)->String{ru ? r:e}
    private func localDate(_ day: String) -> String {
        LocalDay.date(day)?.formatted(.dateTime.locale(state.locale).day().month(.abbreviated)) ?? day
    }
    private func minutes(_ n: Double) -> String {
        if n <= 0 { return text("0 мин", "0 min") }
        if n * 60 < 1 { return text("< 1 с", "< 1 s") }
        return state.actualActivityTime(n * 60)
    }
    var body:some View {
        let report=ProAnalytics.report(dayBook:state.day,goals:state.goals,sessions:state.sessions,goalActivity:state.goalActivity,tasks:state.tasks,
            endingAt:range?.end ?? Date(),dayCount:range?.count ?? 7,calendar:range?.calendar ?? .current)
        VStack(alignment:.leading,spacing:15){
            Text(text("Недельный отчёт","Weekly report")).font(.system(size:28,weight:.medium))
            Text(localDate(report.startDay)+" – "+localDate(report.endDay)).font(.caption).foregroundStyle(palette.secondary)
            if !report.hasData {
                Text(text("Пока нет записей. Продолжай планировать и учитывать время.","No records yet. Keep planning and logging time.")).font(.callout).foregroundStyle(palette.secondary)
            }else{
                VStack(alignment:.leading,spacing:7){
                    Text(text("Учтено времени","Time logged")).font(.callout).foregroundStyle(palette.secondary)
                    Text(minutes(report.current.actualMinutes)).font(.system(size:34,weight:.semibold)).tracking(-1)
                    Text(text("Запланировано · ","Planned · ")+minutes(report.current.plannedMinutes)).font(.callout).foregroundStyle(palette.secondary)
                    if let delta=report.changePercent{Text(String(format:"%+.0f%%",delta)+" "+text("к предыдущей неделе","vs previous week")).font(.caption)}
                }.frame(maxWidth:.infinity,alignment:.leading).padding(18).workspacePanel(palette,radius:16)
                weeklyNextStep(report)
                let maxValue=max(1,report.days.map{max($0.actualMinutes,$0.plannedMinutes)}.max() ?? 1)
                HStack(alignment:.bottom,spacing:12){
                    ForEach(report.days){d in
                        VStack(spacing:5){
                            HStack(alignment:.bottom,spacing:4){
                                RoundedRectangle(cornerRadius:4).fill(palette.chartTone(0.2)).frame(width:12,height:d.plannedMinutes > 0 ? max(2,100*CGFloat(d.plannedMinutes/maxValue)) : 0)
                                RoundedRectangle(cornerRadius:4).fill(palette.chartInk).frame(width:12,height:d.actualMinutes > 0 ? max(2,100*CGFloat(d.actualMinutes/maxValue)) : 0)
                            }.frame(height:102,alignment:.bottom)
                            Text(String(d.day.suffix(2))).font(.caption2).foregroundStyle(palette.secondary)
                        }.frame(maxWidth:.infinity).accessibilityLabel(d.day+" · "+minutes(d.actualMinutes))
                    }
                }
                HStack{Text(text("○ План","○ Plan"));Text(text("● Факт","● Actual"));Spacer()}.font(.caption).foregroundStyle(palette.secondary)
                let assumed=state.day.assumedCompletions(firstDay:report.startDay,lastDay:report.endDay,now:.now).count
                HStack{
                    metric(text("Выполнено","Completed"),"\(min(report.current.totalPlans,report.current.completedPlans+assumed)) / \(report.current.totalPlans)")
                    metric(text("Дней с записями","Active days"),String(report.current.activeDays))
                    metric(text("Вне плана","Unplanned"),minutes(report.current.unplannedMinutes))
                }
                if assumed>0 {Text(text("По плану без записи времени: ","As planned without logged time: ")+String(assumed))
                    .font(.caption).foregroundStyle(palette.secondary)}
                if !report.goals.isEmpty{
                    Text(text("Движение к целям","Goal progress")).font(.headline)
                    Text(text("Цели на 7 дней рассчитаны по текущим настройкам.", "Seven-day targets use your current goal settings."))
                        .font(.caption).foregroundStyle(palette.secondary)
                    ForEach(report.goals){g in
                        VStack(alignment:.leading,spacing:6){
                            HStack{Text(g.title).font(.callout);Spacer();Text(minutes(g.actualMinutes)+" / "+minutes(g.targetMinutes)).font(.caption).foregroundStyle(palette.secondary)}
                            ThemeProgressBar(value:min(100,max(0,g.progressPercent)),total:100,palette:palette)
                        }
                    }
                }
                if !report.productiveDays.isEmpty{
                    Text(text("Больше всего учтённого времени","Most time logged")).font(.headline)
                    ForEach(report.productiveDays){d in HStack{Text(localDate(d.day));Spacer();Text(minutes(d.actualMinutes))}.font(.callout)}
                }
                if !report.observations.isEmpty {
                    Text(text("Что видно по неделе","What the week shows")).font(.headline)
                    ForEach(report.observations){ observation in
                        if let description=observationText(observation) {
                            Label(description,systemImage:"circle.fill").font(.caption).foregroundStyle(palette.secondary)
                                .fixedSize(horizontal:false,vertical:true)
                        }
                    }
                }
                if report.includesPartialDay {Text(text("Сегодняшний день ещё не закончился.","Today is still in progress.")).font(.caption).foregroundStyle(palette.secondary)}
                Text(text("Отчёт учитывает только реальные записи. Незарегистрированное время не считается бездействием.","The report uses actual records only. Unlogged time is not counted as inactivity.")).font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }
    @ViewBuilder private func weeklyNextStep(_ report:ProAnalyticsReport)->some View {
        let ordered=report.goals.filter{$0.targetMinutes>$0.actualMinutes}.sorted{
            ($0.targetMinutes-$0.actualMinutes)>($1.targetMinutes-$1.actualMinutes)
        }
        if let goal=ordered.first,report.current.activeDays>=3 {
            VStack(alignment:.leading,spacing:10) {
                Label(text("Следующий шаг","Next step"),systemImage:"target")
                    .font(.system(size:13,weight:.medium)).foregroundStyle(palette.secondary)
                Text(text("Выделить время на «","Make time for “")+goal.title+text("»","”"))
                    .font(.system(size:18,weight:.medium))
                Text(text("За этот период учтено ","Logged this period: ")+minutes(goal.actualMinutes) +
                    text(" из цели "," of ")+minutes(goal.targetMinutes)+text(". Можно начать с ближайшего свободного окна."," . Start with the next free window."))
                    .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                Button(text("Составить план","Plan my day")){
                    state.plannerDate = .now
                    onPlan()
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
            }.frame(maxWidth:.infinity,alignment:.leading).padding(16).workspacePanel(palette,radius:16)
        }
    }

    private func observationText(_ o:ProAnalyticsObservation)->String? {
        switch o.code {
        case "reviewSkipped":return text("Пропущено по отметке · ","Marked skipped · ")+String(o.count)
        case "reviewPartial":return text("Выполнено частично · ","Partially completed · ")+String(o.count)
        case "uncompletedPastPlans":return "\(o.count) "+text("прошедших занятий по плану, без подтверждения времени.","past activities as planned, without confirmed time.")
        case "completedWithoutTime":return "\(o.count) "+text("занятий выполнено без записи времени.","activities are complete without a time record.")
        case "unplannedTime":return minutes(o.minutes)+" "+text("учтено вне плана.","logged outside the plan.")
        case "overlapRemoved":return minutes(o.minutes)+" "+text("пересекающихся интервалов исключено из двойного учёта.","of overlapping intervals excluded from double counting.")
        case "unplacedTime":return minutes(o.minutes)+" "+text("без точного интервала; возможное пересечение нельзя проверить.","without an exact interval; overlap cannot be verified.")
        case "ambiguousGoalTime":return minutes(o.minutes)+" "+text("нельзя однозначно привязать к конкретной цели.","cannot be attributed to one goal.")
        case "missingPlanReference":return "\(o.count) "+text("записей без доступной ссылки на план.","records have no available plan reference.")
        default:return nil
        }
    }
    private func metric(_ title:String,_ value:String)->some View{
        VStack(alignment:.leading,spacing:5){Text(title).font(.caption).foregroundStyle(palette.secondary);Text(value).font(.system(size:15,weight:.semibold))}
            .frame(maxWidth:.infinity,alignment:.leading).padding(10).workspacePanel(palette,radius:12)
    }
}

struct ProTemplatesPanel:View{
    @ObservedObject var state:AppState
    let palette:FocusPalette
    @ProViewState<String> private var name = ""
    @ProViewState<Date> private var captureDate = Date()
    @ProViewState<Date> private var start = Date()
    @ProViewState<Int> private var weeks = 1
    @ProViewState<ProTemplates.Template?> private var selected = nil
    @ProViewState<ProTemplates.Preview?> private var preview = nil
    @ProViewState<ProTemplates.Template?> private var deleting = nil
    @ProViewState<String> private var message = ""
    @ProViewState<Bool> private var creating = false
    @ProViewState<UUID> private var openedWorkspace: UUID
    var embedded: Bool = false
    init(state: AppState, palette: FocusPalette, embedded: Bool = false) {
        self.state = state; self.palette = palette; self.embedded = embedded
        _openedWorkspace = ProViewState(initialValue: state.proWorkspaceGeneration)
    }
    private var ru:Bool{state.language=="ru"}
    private func text(_ r:String,_ e:String)->String{ru ? r:e}
    private var templates:[ProTemplates.Template]{state.day.proTemplates ?? []}
    private var ready:Bool{state.hasPro && !state.dayError && openedWorkspace==state.proWorkspaceGeneration}
    private var capturePlans:[ActivityPlan] {
        state.day.plans(on:captureDate).filter{$0.isOpen && $0.id != state.day.active?.planID}
            .sorted{($0.startMinute ?? 1440)<($1.startMinute ?? 1440)}
    }
    private func time(_ minute:Int?)->String{
        minute.map{String(format:"%02d:%02d",$0/60,$0%60)} ?? text("Без времени","Unscheduled")
    }
    private func dayLabel(_ day:String)->String {
        LocalDay.date(day)?.formatted(.dateTime.locale(state.locale).weekday(.abbreviated).day().month(.abbreviated)) ?? day
    }
    private func calculate(){
        guard ready,let selected else {preview=nil;return}
        do{preview=try ProTemplates.preview(state.proTemplateInput(selected,start:start,weeks:weeks));message=""}
        catch{preview=nil;message=text("Не получилось проверить даты. Выбери другой день.","Could not preview dates. Choose a different day.")}
    }
    private func choose(_ template:ProTemplates.Template,afterCapturing:Bool=false) {
        selected=template;creating=false;weeks=1
        let now=Calendar.current.startOfDay(for:Date())
        let source=Calendar.current.startOfDay(for:afterCapturing ? captureDate:state.plannerDate)
        let elapsed=source==now && template.items.contains{row in
            guard let minute=row.startMinute else{return false}
            return minute < (PlannerCalendarGeometry.earliestManualMinute(date:source,now:Date()) ?? 1440)
        }
        let next=Calendar.current.date(byAdding:.day,value:1,to:source) ?? now
        start=max(now,afterCapturing || elapsed ? next:source)
        calculate()
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            if !embedded {Text(text("Шаблоны распорядка","Day templates")).font(.system(size:28,weight:.medium))}
            Text(text("Сохрани день и повторяй его по неделям. Удаление шаблона не меняет календарь.",
                      "Save a day and repeat it weekly. Deleting a template leaves scheduled activities intact."))
                .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            if let selected {
                application(selected)
            } else {
                if templates.isEmpty && !creating {
                    Text(text("Сохрани первый распорядок, например рабочий день или день учёбы.","Save your first routine, such as a workday or study day."))
                        .font(.callout).foregroundStyle(palette.secondary)
                }
                ForEach(templates){template in templateCard(template)}
                if creating {captureCard}
                else {
                    Button {creating=true;message=""} label:{
                        Label(text("Сохранить день как шаблон","Save a day as a template"),systemImage:"plus")
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:templates.isEmpty)).disabled(!ready)
                }
            }
            if !message.isEmpty {Label(message,systemImage:"info.circle").font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)}
        }
        .onAppear{
            captureDate=state.plannerDate
            start=max(state.plannerDate,Calendar.current.startOfDay(for:Date()))
            creating=templates.isEmpty
        }
        .onChange(of:state.proWorkspaceGeneration){_,_ in selected=nil;preview=nil;deleting=nil;name="";creating=false}
        .onChange(of:start){_,_ in calculate()}
        .onChange(of:weeks){_,_ in calculate()}
        .onChange(of:state.day.activityPlans){_,_ in if selected != nil {calculate()}}
        .onChange(of:templates){_,current in
            if let selected,!current.contains(selected){self.selected=nil;preview=nil;message=text("Шаблон изменился. Выбери его снова.","Template changed. Select it again.")}
        }
        .confirmationDialog(text("Удалить шаблон?","Delete template?"),isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible,presenting:deleting){t in
            Button(text("Удалить","Delete"),role:.destructive){
                if state.removeProTemplate(t,workspace:openedWorkspace) {
                    if selected?.id==t.id {selected=nil;preview=nil}
                } else{message=text("Шаблон изменился. Открой его снова.","Template changed. Open it again.")}
                deleting=nil
            }
            Button(text("Отмена","Cancel"),role:.cancel){}
        }message:{_ in Text(text("Уже добавленные занятия останутся в плане.","Already added activities remain in the planner."))}
    }

    private func templateCard(_ template:ProTemplates.Template)->some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:8) {
                Image(systemName:"square.stack").font(.system(size:18)).foregroundStyle(palette.secondary)
                VStack(alignment:.leading,spacing:3) {
                    Text(template.name).font(.system(size:16,weight:.semibold))
                    Text(text("Занятий: ","Activities: ")+String(template.items.count)+" · "+state.actualActivityTime(Double(template.items.reduce(0){$0+$1.item.minutes}*60)))
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                Spacer(minLength:4)
                Button{deleting=template}label:{Image(systemName:"trash").font(.caption).frame(width:30,height:30)}
                    .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(text("Удалить шаблон","Delete template"))
            }
            ForEach(Array(template.items.prefix(3).enumerated()),id:\.offset){_,row in
                miniRow(item:row.item,minute:row.startMinute)
            }
            if template.items.count>3 {Text("+ \(template.items.count-3)").font(.caption).foregroundStyle(palette.secondary)}
            Button {choose(template)} label:{
                HStack {Text(text("Применить шаблон","Use template"));Spacer();Image(systemName:"arrow.right")}
            }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:32))
                .accessibilityIdentifier("pro.templates.select").disabled(!ready)
        }.padding(14).workspacePanel(palette,radius:14)
    }

    private func miniRow(item:Pastime,minute:Int?)->some View {
        HStack(spacing:8) {
            Text(time(minute)).font(.caption.monospacedDigit()).foregroundStyle(palette.secondary).frame(minWidth:48,alignment:.leading)
            RoundedRectangle(cornerRadius:2).fill(palette.ink.opacity(0.65)).frame(width:3,height:18)
            Text(state.title(item)).font(.system(size:13,weight:.medium)).lineLimit(2)
            Spacer(minLength:4)
            Text(state.minutes(item.minutes)).font(.caption).foregroundStyle(palette.secondary)
        }
    }

    private var captureCard:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {Text(text("Новый шаблон","New template")).font(.headline);Spacer()
                if !templates.isEmpty {
                    Button {creating=false}label:{Image(systemName:"xmark").frame(width:28,height:28)}
                        .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(text("Отмена","Cancel"))
                }
            }
            ProDateControl(state:state,palette:palette,title:text("День из календаря","Source day"),date:$captureDate)
            if capturePlans.isEmpty {
                Text(text("В этом дне нет запланированных незавершённых занятий. Выбери другой день или добавь занятия в календарь.",
                          "No unfinished planned activities on this day. Choose another day or add activities to the calendar."))
                    .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            } else {
                Text(text("Будет сохранено: ","Will save: ")+String(capturePlans.count)).font(.caption).foregroundStyle(palette.secondary)
                ForEach(capturePlans.prefix(4)){plan in miniRow(item:plan.item,minute:plan.startMinute)}
                if capturePlans.count>4 {Text("+ \(capturePlans.count-4)").font(.caption).foregroundStyle(palette.secondary)}
                Text(text("Выполненные занятия и история не копируются.","Completed activities and history are not copied."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
            TextField(text("Например, рабочий день","e.g. Workday"),text:$name).proField(palette)
            Button(text("Сохранить шаблон","Save template")) {
                let prior=Set(templates.map(\.id))
                do {
                    try state.saveProTemplate(name:name,date:captureDate,workspace:openedWorkspace)
                    name=""
                    if let created=templates.first(where:{!prior.contains($0.id)}){choose(created,afterCapturing:true)}
                    else {creating=false}
                } catch {message=text("Не удалось сохранить. Проверь название и занятия.","Could not save. Check the name and activities.")}
            }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
                .disabled(!ready || capturePlans.isEmpty || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }.padding(14).workspacePanel(palette,radius:14)
    }

    private func application(_ template:ProTemplates.Template)->some View {
        VStack(alignment:.leading,spacing:12) {
            Button {selected=nil;preview=nil;message=""}label:{
                Label(text("Все шаблоны","All templates"),systemImage:"chevron.left")
            }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
            Text(template.name).font(.system(size:18,weight:.semibold))
            Text(text("Когда добавить этот распорядок?","When should this routine be added?"))
                .font(.callout).foregroundStyle(palette.secondary)
            ProDateControl(state:state,palette:palette,title:text("Дата","Date"),date:$start,earliest:Calendar.current.startOfDay(for:Date()))
            ProNumberControl(palette:palette,title:text("Сколько раз","Repeat count"),value:$weeks,limits:1...12)
            Text(weeks==1 ? text("Один день, без повторения.","One day, no repeat.") : text("Раз в неделю, в тот же день недели. Всего \(weeks) дат.","Once a week, on the same weekday. \(weeks) dates total."))
                .font(.caption).foregroundStyle(palette.secondary)
            if let preview {previewResult(preview,template:template)}
            else {Button(text("Проверить даты","Preview dates"),action:calculate).buttonStyle(WorkspaceActionStyle(palette:palette))}
        }.padding(14).workspacePanel(palette,radius:14)
    }

    private func previewResult(_ preview:ProTemplates.Preview,template:ProTemplates.Template)->some View {
        VStack(alignment:.leading,spacing:12) {
            Divider()
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text(text("Что появится в календаре","What will appear in calendar")).font(.system(size:14,weight:.semibold))
                Spacer(minLength:0)
                Text("+\(preview.additions.count)").font(.system(size:17,weight:.semibold)).monospacedDigit()
            }
            Text(text("Ничего не изменится до подтверждения. Существующие занятия останутся на месте.",
                      "Nothing changes until you confirm. Existing activities stay in place."))
                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            ForEach(preview.days.prefix(2),id:\.self){day in datePreview(day,preview:preview)}
            if preview.days.count>2 {
                ProDisclosure(title:text("Ещё \(preview.days.count-2) дат","\(preview.days.count-2) more dates"),palette:palette) {
                    VStack(alignment:.leading,spacing:10){ForEach(preview.days.dropFirst(2),id:\.self){day in datePreview(day,preview:preview)}}
                }
            }
            if !preview.skipped.isEmpty {
                ProDisclosure(title:text("Не добавится: \(preview.skipped.count)","Will not add: \(preview.skipped.count)"),palette:palette) {
                    VStack(alignment:.leading,spacing:6) {
                        ForEach(Array(preview.skipped.enumerated()),id:\.offset){_,row in
                            let item=template.items.first{$0.item.id==row.itemID}?.item
                            Text(dayLabel(row.day)+" · "+(item.map{state.title($0)} ?? text("Занятие","Activity"))+" · "+skipReason(row.reason))
                                .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                }
            }
            if !preview.assignmentConflicts.isEmpty {
                Text(text("Существующие связи с целями не будут перезаписаны.","Existing goal links will not be overwritten."))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            Button {
                do {
                    try state.applyProTemplate(preview,template:template,start:start,weeks:weeks)
                    let first=preview.additions.first
                    selected=nil;self.preview=nil;message=text("Занятия добавлены.","Activities added.")
                    if embedded {
                        if let first,let date=LocalDay.date(first.day) {state.plannerDate=date;state.highlightedPlanID=first.id}
                        state.proSheet=nil
                    }
                } catch {calculate();message=text("Календарь изменился. Проверь новый вариант.","Calendar changed. Review the new preview.")}
            }label:{
                HStack {Text(text("Добавить в календарь","Add to calendar"));Spacer(minLength:2);Image(systemName:"arrow.right")}
            }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
                .disabled(!ready || preview.additions.isEmpty || state.hasOpenInterval || state.day.active != nil)
                .accessibilityIdentifier("pro.templates.apply")
            if state.hasOpenInterval || state.day.active != nil {
                Text(text("Заверши активное занятие, чтобы применить шаблон.","Finish the active session before applying the template."))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }

    private func datePreview(_ day:String,preview:ProTemplates.Preview)->some View {
        let added=preview.additions.filter{$0.day==day}
        let skipped=preview.skipped.filter{$0.day==day}.count
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(dayLabel(day)).font(.system(size:13,weight:.semibold))
                Spacer()
                Text("+\(added.count)"+(skipped>0 ? " · "+text("пропуск ","skips ")+"\(skipped)":""))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            ForEach(added.prefix(5)){plan in miniRow(item:plan.item,minute:plan.startMinute)}
            if added.count>5 {
                ProDisclosure(title:text("Ещё \(added.count-5) занятий","\(added.count-5) more activities"),palette:palette) {
                    VStack(alignment:.leading,spacing:7){ForEach(added.dropFirst(5)){plan in miniRow(item:plan.item,minute:plan.startMinute)}}
                }
            }
            if added.isEmpty {Text(text("Нет свободных новых занятий для этой даты.","No new activities for this date.")).font(.caption).foregroundStyle(palette.secondary)}
        }.padding(10).background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
    }
    private func skipReason(_ reason:String)->String {
        switch reason {
        case "duplicate":return text("уже есть","already scheduled")
        case "overlap":return text("время занято","time occupied")
        case "elapsed":return text("время прошло","time has passed")
        case "outside-day":return text("за пределами дня","outside day")
        case "recorded":return text("уже учтено","already recorded")
        default:return text("конфликт данных","data conflict")
        }
    }
}

private struct CheckoutTestPanel: View {
    @ObservedObject var account: AccountController
    let project: SupabaseProject
    let russian: Bool
    let palette: FocusPalette
    @ProViewState<UUID> private var order = UUID()
    @ProViewState<String?> private var payment = nil
    @ProViewState<Bool> private var busy = false
    @ProViewState<String> private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(russian ? "Тест ЮKassa · без списания и активации Pro" : "YooKassa test · no charge or Pro activation",
                  systemImage: "testtube.2").font(.callout)
            Button(payment == nil ? (russian ? "Тестовая оплата 199 ₽" : "Test payment · 199 ₽")
                   : (russian ? "Проверить платёж" : "Check payment")) {
                Task { await run() }
            }.buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).disabled(busy)
            if busy { ProgressView().controlSize(.small) }
            if !message.isEmpty { Text(message).font(.callout).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @MainActor private func run() async {
        guard !busy, let session = account.session else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await ProTestCheckout.send(project: project, session: session, order: order, payment: payment)
            guard account.session?.token == session.token, !account.offline else { return }
            if result.status == "pending" {
                if payment == nil {
                    guard let url = result.url, NSWorkspace.shared.open(url) else { throw ProEntitlementFailure.invalid }
                }
                payment = result.payment
                message = russian ? "Ожидаем подтверждения в ЮKassa." : "Awaiting confirmation in YooKassa."
                return
            }
            switch result.status {
            case "succeeded": message = russian ? "Тестовый платёж подтверждён." : "Test payment confirmed."
            case "refunded": message = russian ? "Тестовый платёж возвращён." : "Test payment refunded."
            default: message = russian ? "Тестовый платёж отменён." : "Test payment canceled."
            }
            order = UUID()
            payment = nil
        } catch {
            message = russian ? "Не удалось проверить платёж. Повтори попытку." : "Could not verify payment. Try again."
        }
    }
}

/// A pure SwiftUI billing section, with a separate in-process preview fixture.
/// The public native build does not reach the live endpoint until releaseEnabled.
struct BillingDetailsView: View {
    let snapshot: ProBillingSnapshot
    let palette: FocusPalette
    let russian: Bool
    let locale: Locale
    let busy: Bool
    let onCheckout: (Bool) -> Void
    let onCancel: () -> Void
    let onRefresh: () -> Void
    @ProViewState<Bool> private var accepted = false
    @ProViewState<Bool> private var recurring = false
    @ProViewState<Bool> private var confirmingCancel = false
    private func tr(_ ru: String, _ en: String) -> String { russian ? ru : en }
    private func formatted(_ date: Date?) -> String {
        date?.formatted(.dateTime.day().month(.wide).year().locale(locale)) ?? tr("Не указана", "Unavailable")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                Image(systemName: "creditcard").font(.system(size: 17)).foregroundStyle(palette.secondary)
                Text(tr("Управление подпиской", "Manage subscription")).font(.system(size: 17, weight: .semibold))
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if snapshot.active { ProBadge(palette: palette) }
            }
            if snapshot.active {
                detail(tr("Оплачено до", "Paid through"), formatted(snapshot.expiryDate))
                Divider()
                detail(tr("Автопродление", "Auto-renewal"), snapshot.autoRenew ? tr("Включено", "On") : tr("Отключено", "Off"))
                if snapshot.autoRenew {
                    detail(tr("Следующий платёж", "Next payment"), formatted(snapshot.renewalDate) + " · 249 ₽")
                    Text(tr("Можно отключить в любой момент. Доступ сохранится до конца оплаченного периода.",
                            "Cancel at any time. Access remains until the end of the paid period."))
                        .font(.caption).foregroundStyle(palette.secondary)
                    Button(tr("Отключить автопродление", "Turn off auto-renewal")) {
                        confirmingCancel = true
                    }.buttonStyle(WorkspaceActionStyle(palette: palette)).disabled(busy)
                    .confirmationDialog(tr("Отключить автопродление?", "Turn off auto-renewal?"),
                                        isPresented: $confirmingCancel, titleVisibility: .visible) {
                        Button(tr("Отключить", "Turn off"), role: .destructive, action: onCancel)
                        Button(tr("Назад", "Back"), role: .cancel) {}
                    } message: {
                        Text(tr("Следующие списания будут отключены. Уже оплаченный период останется доступен.",
                                "Future renewals will be stopped. Your paid period remains available."))
                    }
                } else {
                    Text(tr("Продления не будет. Ты можешь оформить новую подписку после завершения этого периода.",
                            "There will be no renewal. You can subscribe again after this period ends."))
                        .font(.caption).foregroundStyle(palette.secondary)
                }
            } else if snapshot.pending {
                Text(tr("Ожидаем подтверждения платежа", "Waiting for payment confirmation")).font(.callout.weight(.medium))
                Text(tr("Доступ изменится только после подтверждения ЮKassa.", "Access changes only after YooKassa confirms payment."))
                    .font(.caption).foregroundStyle(palette.secondary)
                Button(tr("Проверить оплату", "Check payment"), action: onRefresh)
                    .buttonStyle(WorkspaceActionStyle(palette: palette)).disabled(busy)
            } else if snapshot.checkoutAvailable {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("249 ₽").font(.system(size: 25, weight: .semibold))
                    Text(tr("/ месяц", "/ month")).font(.callout).foregroundStyle(palette.secondary)
                }
                Divider()
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("Автопродление каждый месяц", "Renew automatically every month"))
                            .font(.callout.weight(.medium))
                        Text(recurring ? tr("249 ₽ ежемесячно. Отмена в профиле.",
                                             "249 ₽ monthly. Cancel in your profile.")
                             : tr("Один месяц, без дополнительных списаний.",
                                  "One month, without further charges."))
                            .font(.caption).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Toggle(tr("Автопродление", "Auto-renewal"), isOn: $recurring)
                        .toggleStyle(ProToggleStyle(palette:palette,hidesLabel:true)).disabled(busy)
                        .accessibilityLabel(tr("Автопродление", "Auto-renewal"))
                }
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        termsToggle
                        Spacer(minLength: 8)
                        termsLink
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        termsToggle
                        termsLink
                    }
                }
                Button { onCheckout(recurring) } label: {
                    Text(tr("Оформить Pro · 249 ₽", "Subscribe to Pro · 249 ₽"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(WorkspaceActionStyle(palette: palette, emphasized: true)).disabled(busy || !accepted)
            } else {
                Text(tr("Оформление Pro пока недоступно.", "Pro purchases are not available yet."))
                    .font(.callout).foregroundStyle(palette.secondary)
            }
        }.padding(16).foregroundStyle(palette.ink).frame(maxWidth: .infinity, alignment: .leading)
            .workspacePanel(palette, radius: 14)
    }
    private var termsToggle: some View {
        Toggle(isOn: $accepted) { Text(tr("Я принимаю условия подписки", "I accept the subscription terms")) }
            .toggleStyle(ProToggleStyle(palette:palette,checkbox:true)).disabled(busy)
    }
    private var termsLink: some View {
        Link(tr("Тариф и условия", "Price and terms"), destination: URL(string: "https://mrdisa.github.io/Focuselle/subscription.html")!)
            .font(.caption).foregroundStyle(palette.secondary)
    }
    private func detail(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(palette.secondary)
            Spacer(minLength: 10)
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
        }.font(.callout)
    }
}

private struct ProBillingPanel: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let project: SupabaseProject
    let palette: FocusPalette
    @ProViewState<ProBillingSnapshot?> private var snapshot = nil
    @ProViewState<Bool> private var busy = false
    @ProViewState<String> private var message = ""
    var russian: Bool { state.language == "ru" }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let snapshot {
                BillingDetailsView(snapshot: snapshot, palette: palette, russian: russian, locale: state.locale, busy: busy,
                    onCheckout: { consent in Task { await run(.checkout, consent: consent) } },
                    onCancel: { Task { await run(.cancel) } },
                    onRefresh: { Task { await run(.refresh) } })
            } else if busy { ProgressView().controlSize(.small) }
            if !message.isEmpty {
                Text(message).font(.callout).foregroundStyle(palette.secondary)
                if snapshot == nil && !busy {
                    Button(russian ? "Проверить ещё раз" : "Check again") { Task { await run(.status) } }
                        .buttonStyle(WorkspaceActionStyle(palette: palette))
                }
            }
        }.task(id: account.session?.account.id) {
            snapshot = nil
            await run(.status)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if Task.isCancelled { break }
                if snapshot?.pending == true { await run(.refresh) }
            }
        }
    }
    @MainActor private func run(_ action: ProBillingClient.Action, consent: Bool = false) async {
        guard !busy, let session = account.session, !session.isExpired, !account.offline else { return }
        busy = true
        defer { busy = false }
        do {
            let value = try await ProBillingClient.send(project: project, session: session, action: action, consent: consent)
            guard !Task.isCancelled, account.session?.account.id == session.account.id, !account.offline else { return }
            snapshot = value
            message = ""
            if action == .checkout, let url = value.checkoutURL {
                if !NSWorkspace.shared.open(url) {
                    message = russian ? "Не удалось открыть страницу оплаты." : "Could not open checkout."
                }
            }
            if value.active { await state.refreshProEntitlement(force: true) }
        } catch {
            if account.session?.account.id != session.account.id { snapshot = nil; return }
            message = russian ? "Не удалось проверить подписку. Повтори попытку позднее." : "Could not verify subscription. Try again later."
            if action == .cancel { snapshot = nil } // Never represent unverified cancellation as successful.
        }
    }
}
