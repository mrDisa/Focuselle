
import SwiftUI
import AppKit

private typealias TimeReviewState<T> = SwiftUI.State<T>

/// A compact daily entry, not another planning dashboard.
struct ProTimeTodayCard: View {
    @ObservedObject var state:AppState
    let palette:FocusPalette
    let now:Date
    @TimeReviewState private var review:ProTimeReview?
    @TimeReviewState private var owner:UUID?
    private func t(_ ru:String,_ en:String)->String {state.language=="ru" ? ru:en}
    var body:some View {
        if state.hasPro {
            let seconds = owner==state.proWorkspaceGeneration ? review?.unassignedSeconds ?? 0 : 0
            Button {
                state.screen = .activity
                state.progressSection = .apps
                state.selectReportPeriod(.today)
            } label:{
                HStack(spacing:12) {
                    Image(systemName:"clock.arrow.circlepath").font(.system(size:20,weight:.medium))
                        .frame(width:40,height:40).background(palette.elevated,in:RoundedRectangle(cornerRadius:12))
                    VStack(alignment:.leading,spacing:4) {
                        Text(t("Учёт без таймера","Time without a timer")).font(.system(size:15,weight:.semibold))
                        Text(seconds>=60 ? state.actualActivityTime(seconds)+t(" можно распределить"," ready to review") :
                            state.proUsageRecording ? t("Учёт работает. Проверь время вечером.","Tracking is on. Review at the end of the day.") :
                            state.proUsageCaptureEnabled ? t("Учёт на паузе. Проверь настройки.","Tracking paused. Check settings.") : t("Включи учёт приложений, чтобы восстановить день.","Track app time to review your day."))
                            .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer(minLength:4)
                    Image(systemName:"chevron.right").font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:16).contentShape(Rectangle())
            }.buttonStyle(WorkspaceRowStyle(palette:palette))
                .accessibilityIdentifier("today.pro.timeReview")
                .task(id:state.proWorkspaceGeneration.uuidString+"-"+LocalDay.string(now)+"-\(state.proUsageRevision)-\(state.day.history.count)") {
                    owner=state.proWorkspaceGeneration;review=state.proTimeReview(on:now)
                }
        }
    }
}

struct ProTimeReviewCard: View {
    @ObservedObject var state:AppState
    @ObservedObject var tracker:ActivityTracker
    let palette:FocusPalette
    @TimeReviewState private var day=Date()
    @TimeReviewState private var inspectedTime:Date?
    @TimeReviewState private var review:ProTimeReview?
    @TimeReviewState private var owner:UUID?
    @TimeReviewState private var chosen:[String:String]=[:]
    @TimeReviewState private var consent=false
    @TimeReviewState private var captureConsent=false
    @TimeReviewState private var clearing=false
    @TimeReviewState private var notice=""
    @TimeReviewState private var refresh=0
    @TimeReviewState private var rulesOpen=false
    private struct Confirmation:Identifiable {
        let row:ProTimeReview.Group
        let date:Date
        let goalID:String
        let workspace:UUID
        var id:String {row.id}
    }
    @TimeReviewState private var confirm:Confirmation?
    private func t(_ ru:String,_ en:String)->String {state.language=="ru" ? ru:en}
    private var currentReview:ProTimeReview? {
        guard owner==state.proWorkspaceGeneration,let review,
              Calendar.current.isDate(review.day,inSameDayAs:day) else{return nil}
        return review
    }
    private var ruleCount:Int {state.goals.reduce(0){$0+$1.applicationIDs.count}}
    private var today:Date {Calendar.current.startOfDay(for:Date())}
    private var first:Date {Calendar.current.date(byAdding:.day,value:-13,to:today) ?? today}

    var body:some View {
        if state.hasPro {
            VStack(alignment:.leading,spacing:14) {
                HStack(spacing:8) {
                    Image(systemName:"clock.arrow.circlepath").font(.system(size:17,weight:.medium))
                    Text(t("Фактический день","Your actual day")).font(.system(size:18,weight:.semibold))
                    Spacer(minLength:0)
                    Button {rulesOpen=true} label:{
                        Image(systemName:"link").font(.system(size:15,weight:.medium))
                            .frame(width:30,height:30)
                    }.buttonStyle(WorkspaceRowStyle(palette:palette))
                        .help(t("Автоучёт по целям","Automatic goal tracking"))
                        .accessibilityLabel(t("Автоучёт по целям","Automatic goal tracking"))
                        .accessibilityIdentifier("pro.timeReview.rulesShortcut")
                    ProBadge(palette:palette)
                }
                captureStatus
                Divider()
                dateSelector
                if let review=currentReview {
                    if review.capturedSeconds>0 {
                        HStack(alignment:.firstTextBaseline,spacing:8) {
                            Text(state.actualActivityTime(review.capturedSeconds)).font(.system(size:27,weight:.semibold)).monospacedDigit()
                            Text(t("зафиксировано на Mac","recorded on this Mac")).font(.caption).foregroundStyle(palette.secondary)
                        }
                        timeline(review)
                        HStack(spacing:8) {
                            metric(t("Уже учтено","Already accounted"),review.accountedSeconds)
                            metric(t("К разбору","Ready to review"),review.unassignedSeconds)
                        }
                        if !review.groups.isEmpty {
                            Text(t("Что из этого относится к твоим целям?","Which time belongs to your goals?")).font(.system(size:14,weight:.medium))
                            if review.hasUntimedRecords {
                                Label(t("Есть ручные записи без точного времени. Проверь, что не добавляешь их повторно.",
                                        "There are manual entries without exact times. Check that you are not logging them twice."),systemImage:"info.circle")
                                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                            }
                            if state.goals.isEmpty {
                                Button(t("Создать цель","Create a goal")) {state.progressSection = .goals}
                                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
                            } else {
                                ForEach(review.groups.prefix(8)){row in groupRow(row,review:review)}
                                if review.groups.count>8 {
                                    ProDisclosure(title:t("Ещё \(review.groups.count-8) приложений","\(review.groups.count-8) more apps"),palette:palette) {
                                        VStack(alignment:.leading,spacing:8){ForEach(review.groups.dropFirst(8)){row in groupRow(row,review:review)}}
                                    }
                                }
                            }
                        } else {
                            Text(t("Нет неучтённых отрезков от одной минуты. Простой и незаписанные интервалы не считаются.",
                                   "No unaccounted intervals of at least one minute. Idle and unrecorded intervals are not counted."))
                                .font(.callout).foregroundStyle(palette.secondary)
                        }
                    } else {
                        Text(day<first ? t("Подробный журнал хранится 14 дней. Обычная статистика за выбранный день остаётся доступной.",
                                              "The detailed journal retains 14 days. Basic statistics for the selected day remain available.") :
                               t("Нет подробных записей за этот день. Обычная статистика приложений остаётся доступной.",
                                 "No detailed records for this day. Basic app statistics remain available.")).font(.callout).foregroundStyle(palette.secondary)
                    }
                } else {
                    Text(t("Не удалось прочитать подробный учёт.","Detailed usage could not be loaded.")).font(.caption).foregroundStyle(palette.secondary)
                }
                if !notice.isEmpty {
                    Text(notice).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Button {rulesOpen=true} label:{
                    HStack(spacing:10) {
                        Image(systemName:"link").font(.system(size:15,weight:.medium))
                        VStack(alignment:.leading,spacing:3) {
                            Text(t("Автоучёт по целям","Automatic goal tracking")).font(.system(size:14,weight:.medium))
                            Text(ruleCount == 0 ? t("Свяжи приложение с целью","Link an app to a goal") :
                                 t("Привязано приложений: ","Linked apps: ")+String(ruleCount))
                                .font(.caption).foregroundStyle(palette.secondary)
                        }
                        Spacer(minLength:4)
                        Image(systemName:"chevron.right").font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                    }.padding(10).background(palette.elevated,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityIdentifier("pro.timeReview.rules")
                if currentReview?.capturedSeconds ?? 0 > 0 {
                    Button(t("Удалить подробные записи с этого Mac","Delete detailed records from this Mac")){clearing=true}
                        .buttonStyle(WorkspaceRowStyle(palette:palette)).font(.caption).foregroundStyle(palette.secondary)
                }
            }.padding(16).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:18)
                .accessibilityIdentifier("progress.pro.timeReview")
                .onAppear { selectReportDay(state.reportRange) }
                .onChange(of:state.reportRange){_,value in selectReportDay(value)}
                .onChange(of:state.proWorkspaceGeneration){_,_ in review=nil;chosen=[:];notice="";confirm=nil;rulesOpen=false;day=Date();inspectedTime=nil}
                .onChange(of:day){_,_ in inspectedTime=nil;chosen=[:];confirm=nil;notice=""}
                .focuselleSheet(isPresented:$rulesOpen,width:440,height:460,confirmOnBackdrop:false) {
                    ProUsageRulesPanel(state:state,palette:palette)
                }
                .onReceive(state.$day.dropFirst()){_ in refresh += 1}
                .onReceive(state.$sessions.dropFirst()){_ in refresh += 1}
                .onReceive(state.$goals.dropFirst()){_ in refresh += 1}
                .onReceive(state.$goalActivity.dropFirst()){_ in refresh += 1}
                .task(id:state.proWorkspaceGeneration.uuidString+"-"+LocalDay.string(day)+"-\(state.proUsageRevision)-\(refresh)") {
                    owner=state.proWorkspaceGeneration;review=state.proTimeReview(on:day)
                }
                .focuselleSheet(isPresented:$consent,confirmOnBackdrop:false){ActivityConsentPrompt(state:state,tracker:tracker)}
                .confirmationDialog(t("Включить подробный учёт?","Enable detailed tracking?"),isPresented:$captureConsent,titleVisibility:.visible) {
                    Button(t("Включить на этом Mac","Enable on this Mac")){
                        if !state.setProUsageCapture(true){notice=t("Сначала включи обычный учёт приложений.","Enable basic application tracking first.")}
                    }
                }message:{
                    Text(t("Focuselle сохранит только названия приложений и время активного окна за последние 14 дней на этом Mac. Сайты, содержимое окон и документы не записываются здесь. Только подтверждённое занятие синхронизируется с аккаунтом.",
                           "Focuselle stores app identifiers and foreground time for the last 14 days locally. This feature does not record websites, window contents or documents. Only confirmed activities sync to your account."))
                }
                .confirmationDialog(t("Удалить подробный журнал?","Delete detailed log?"),isPresented:$clearing,titleVisibility:.visible) {
                    Button(t("Удалить журнал","Delete log"),role:.destructive){_ = state.clearProUsage()}
                }message:{Text(t("Подтверждённые занятия и обычная статистика останутся.","Confirmed activities and basic statistics remain."))}
                .confirmationDialog(t("Зачесть время в цель?","Log time to goal?"),isPresented:Binding(get:{confirm != nil},set:{if !$0{confirm=nil}}),titleVisibility:.visible,presenting:confirm){request in
                    Button(t("Зачесть","Log time")) {save(request,confirmed:true);confirm=nil}
                }message:{_ in Text(t("Ручные записи без точного времени нельзя автоматически сопоставить. Подтверди, что это ещё не учтённое время.","Manual entries without exact times cannot be matched automatically. Confirm this time has not already been logged."))}
        }
    }

    private func selectReportDay(_ range:ReportRange) {
        // The detailed local journal retains fourteen days. A selection in
        // the summary chart should choose the same day, not silently show today.
        let candidate=min(today,Calendar.current.startOfDay(for:range.end))
        day=candidate
    }

    private func save(_ request:Confirmation,confirmed:Bool) {
        let valid=state.acceptProUsage(request.row,date:request.date,goalID:request.goalID,workspace:request.workspace,confirmedUntimed:confirmed)
        notice=valid ? t("Время добавлено к цели и в историю. Календарь не изменён.","Time added to the goal and history. Calendar unchanged.") :
            t("Записи изменились или идёт занятие. Проверь время ещё раз.","Records changed or a session is active. Review again.")
        if valid {chosen[request.row.id]=nil}
    }

    private var captureStatus:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:6) {
                Circle().fill(state.proUsageRecording ? palette.accent:palette.secondary.opacity(0.5)).frame(width:6,height:6)
                Text(state.proUsageRecording ? t("Подробный учёт включён","Detailed tracking is on") : state.proUsageCaptureEnabled ? t("Подробный учёт на паузе","Detailed tracking paused") : t("Подробный учёт выключен","Detailed tracking is off"))
                    .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                Spacer(minLength:0)
                if state.proUsageCaptureEnabled {
                    Button(t("Выключить","Turn off")){_ = state.setProUsageCapture(false)}
                        .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                } else if tracker.enabled {
                    Button(t("Включить","Enable")){captureConsent=true}
                        .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                }
            }
            if !tracker.enabled {
                Text(t("Для новых записей сначала включи обычный учёт приложений.","Enable basic app tracking to record new intervals."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                Button(t("Настроить учёт","Set up tracking")){consent=true}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:30,compact:true))
            } else if !state.proUsageCaptureEnabled {
                Text(t("Запоминает время активных приложений, даже когда забываешь таймер. Подробные данные хранятся только на этом Mac.",
                       "Records active app time even when you forget the timer. Detailed data stays on this Mac."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if state.proUsageError {
                Label(t("Не удалось записать новые интервалы. Выключи и включи подробный учёт для повторной попытки.",
                        "Could not save new intervals. Turn detailed tracking off and back on to retry."),systemImage:"info.circle")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }

    private var dateSelector:some View {
        HStack(spacing:6) {
            Button {if let previous=Calendar.current.date(byAdding:.day,value:-1,to:day){day=previous;chosen=[:]}}label:{
                Image(systemName:"chevron.left").frame(width:28,height:30)
            }.buttonStyle(WorkspaceRowStyle(palette:palette)).disabled(Calendar.current.startOfDay(for:day)<=first)
            Button {if let next=Calendar.current.date(byAdding:.day,value:1,to:day){day=next;chosen=[:]}}label:{
                Image(systemName:"chevron.right").frame(width:28,height:30)
            }.buttonStyle(WorkspaceRowStyle(palette:palette)).disabled(Calendar.current.isDateInToday(day))
            Text(day.formatted(.dateTime.locale(state.locale).weekday(.abbreviated).day().month(.wide))).font(.system(size:14,weight:.medium))
            Spacer(minLength:0)
            if !Calendar.current.isDateInToday(day) {
                Button(t("Сегодня","Today")){day=Date();chosen=[:]}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
            }
        }
    }

    private func metric(_ title:String,_ seconds:Double)->some View {
        VStack(alignment:.leading,spacing:5) {
            Text(title).font(.caption).foregroundStyle(palette.secondary)
            Text(state.actualActivityTime(seconds)).font(.system(size:17,weight:.semibold)).monospacedDigit().minimumScaleFactor(0.6)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10).background(palette.elevated,in:RoundedRectangle(cornerRadius:9))
    }

    private func timeline(_ review:ProTimeReview)->some View {
        let start=review.day
        let end=Calendar.current.date(byAdding:.day,value:1,to:start) ?? start.addingTimeInterval(86400)
        let duration=max(1,end.timeIntervalSince(start))
        let open=review.groups.flatMap(\.spans)
        return VStack(alignment:.leading,spacing:6) {
            GeometryReader { geo in
            Canvas {context,size in
                let base=CGRect(origin:.zero,size:size)
                context.fill(Path(roundedRect:base,cornerRadius:4),with:.color(palette.elevated))
                func draw(_ a:Date,_ b:Date,color:Color) {
                    let x=max(0,min(size.width,size.width*a.timeIntervalSince(start)/duration))
                    let to=max(x,min(size.width,size.width*b.timeIntervalSince(start)/duration))
                    if to>x {context.fill(Path(CGRect(x:x,y:0,width:to-x,height:size.height)),with:.color(color))}
                }
                for row in review.timeline {draw(row.start,row.end,color:(palette.isClassic ? palette.secondary.opacity(0.45) : palette.chartSecondary.opacity(0.82)))}
                for row in open {draw(row.start,row.end,color:palette.accent)}
                if let selected=inspectedTime,selected>=start,selected<end {
                    let x=max(0,min(size.width-1,size.width*selected.timeIntervalSince(start)/duration))
                    let marker=Path {path in path.move(to:CGPoint(x:x,y:0));path.addLine(to:CGPoint(x:x,y:size.height))}
                    context.stroke(marker,with:.color(palette.ink),lineWidth:3)
                    context.stroke(marker,with:.color(palette.background),lineWidth:1)
                }
            }.clipShape(RoundedRectangle(cornerRadius:4)).contentShape(Rectangle())
             .gesture(DragGesture(minimumDistance:0).onChanged {value in
                 let fraction=max(0,min(0.999999,Double(value.location.x/max(1,geo.size.width))))
                 inspectedTime=start.addingTimeInterval(fraction*duration)
             })
            }.frame(height:22)
              .accessibilityLabel(t("Шкала зафиксированного времени","Timeline of recorded activity"))
            HStack {Text("00:00");Spacer();Text("12:00");Spacer();Text("00:00")}.font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
            if let selected=inspectedTime,selected>=start,selected<end {
                let row=review.timeline.first(where:{$0.start<=selected && selected<$0.end})
                HStack(spacing:8) {
                    Text(selected.formatted(.dateTime.locale(state.locale).hour().minute())).font(.caption.monospacedDigit())
                    if let row {
                        VStack(alignment:.leading,spacing:3) {
                            Text(friendlyName(row.bundleID)).font(.callout.weight(.medium)).lineLimit(1)
                            Text(row.start.formatted(.dateTime.locale(state.locale).hour().minute())+"–"+row.end.formatted(.dateTime.locale(state.locale).hour().minute())+" · "+state.actualActivityTime(row.duration))
                                .font(.caption).foregroundStyle(palette.secondary)
                        }
                    } else {Text(t("Нет записи в это время","No record at this time")).font(.caption).foregroundStyle(palette.secondary)}
                    Spacer(minLength:4)
                    Button {inspectedTime=nil} label:{Image(systemName:"xmark").frame(width:24,height:24)}.buttonStyle(WorkspaceRowStyle(palette:palette))
                }.padding(8).background(palette.elevated,in:RoundedRectangle(cornerRadius:8))
                .accessibilityIdentifier("progress.apps.timelineDetail")
            }
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12){timelineLegend(palette.accent,t("К разбору","Ready to review"));timelineLegend((palette.isClassic ? palette.secondary.opacity(0.45) : palette.chartSecondary.opacity(0.82)),t("Учтено","Accounted"));timelineLegend(palette.elevated,t("Нет записей","No record"))}
                VStack(alignment:.leading,spacing:5){timelineLegend(palette.accent,t("К разбору","Ready to review"));timelineLegend((palette.isClassic ? palette.secondary.opacity(0.45) : palette.chartSecondary.opacity(0.82)),t("Учтено","Accounted"));timelineLegend(palette.elevated,t("Нет записей","No record"))}
            }
        }
    }

    private func timelineLegend(_ color:Color,_ title:String)->some View {
        HStack(spacing:5) {
            RoundedRectangle(cornerRadius:2).fill(color).frame(width:10,height:8)
            Text(title).font(.caption).foregroundStyle(palette.secondary)
        }
    }

    private func friendlyName(_ id:String)->String {
        let name=ActivityView.name(id)
        let safe=ActivityLimitShieldView.title(name,id:id,domain:nil,ru:state.language=="ru")
        if safe != t("Приложение","Application"){return safe}
        // Installed application names are authoritative; previews and removed
        // apps may lack Launch Services metadata. Never expose a bundle ID.
        if id.lowercased().contains("premierepro"){return "Adobe Premiere Pro"}
        let component=id.split(separator:".").last.map(String.init) ?? ""
        return component.count>1 ? component.replacingOccurrences(of:"-",with:" ") : safe
    }

    private func groupRow(_ row:ProTimeReview.Group,review:ProTimeReview)->some View {
        let scope=state.proWorkspaceGeneration
        let selected=chosen[row.id] ?? row.suggestedGoalID ?? ""
        return VStack(alignment:.leading,spacing:9) {
            HStack(spacing:8) {
                if let url=ActivityView.applicationURL(row.id) {
                    Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:22,height:22)
                } else {
                    Image(systemName:"app.dashed").font(.system(size:17)).foregroundStyle(palette.secondary).frame(width:22)
                }
                Text(friendlyName(row.id)).font(.system(size:14,weight:.semibold)).lineLimit(2)
                Spacer(minLength:2)
                Text(state.actualActivityTime(row.seconds)).font(.system(size:15,weight:.semibold)).monospacedDigit()
            }
            ViewThatFits(in:.horizontal) {
                HStack(spacing:8){goalChoice(row,selected:selected);Spacer(minLength:0);logButton(row,goalID:selected,review:review,scope:scope)}
                VStack(alignment:.leading,spacing:8){goalChoice(row,selected:selected);logButton(row,goalID:selected,review:review,scope:scope)}
            }
            if !selected.isEmpty && row.suggestedGoalID==nil && state.goals.contains(where:{$0.id==selected}) {
                Button(t("Запомнить приложение для этой цели","Remember app for this goal")) {
                    notice=state.rememberProUsageRule(bundleID:row.id,goalID:selected,workspace:scope)
                        ? t("В дальнейшем время этого приложения будет учитываться в цели автоматически.","Future app time will count towards this goal automatically.")
                        : t("Не удалось сохранить правило. Проверь текущие настройки цели.","Could not save the rule. Check the current goal settings.")
                }.buttonStyle(WorkspaceRowStyle(palette:palette)).font(.caption).foregroundStyle(palette.secondary)
                    .disabled(state.hasOpenInterval || state.day.active != nil)
            }
        }.padding(12).background(palette.elevated,in:RoundedRectangle(cornerRadius:12))
    }

    private func goalChoice(_ row:ProTimeReview.Group,selected:String)->some View {
        HStack(spacing:6) {
            Text(t("Цель","Goal")).font(.caption).foregroundStyle(palette.secondary)
            ProChoiceMenu(title:t("Выбрать цель","Select goal"),selection:Binding(
                get:{selected},set:{chosen[row.id]=$0}),
                options:state.goals.map{($0.id,$0.title)},palette:palette,
                searchPlaceholder:state.goals.count>8 ? t("Найти цель","Search goals"):nil)
        }
    }

    private func logButton(_ row:ProTimeReview.Group,goalID:String,review:ProTimeReview,scope:UUID)->some View {
        Button(t("Зачесть время","Log time")) {
            let request=Confirmation(row:row,date:review.day,goalID:goalID,workspace:scope)
            if review.hasUntimedRecords {confirm=request}
            else {save(request,confirmed:false)}
        }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:32,compact:true))
            .disabled(!state.goals.contains(where:{$0.id==goalID}) || state.hasOpenInterval || state.day.active != nil)
            .accessibilityIdentifier("pro.timeReview.accept")
    }
}

/// The same synced goal mappings are used by automatic recording. The
/// review shortcut does not create a second rule store or expose bundle IDs.
struct ProUsageRulesPanel:View {
    @ObservedObject var state:AppState
    let palette:FocusPalette
    @FocuselleDismiss private var dismiss
    @TimeReviewState private var pending:Rule?
    @TimeReviewState private var issue=false
    @TimeReviewState private var selectedGoal=""
    @TimeReviewState private var selectedApp=""
    @TimeReviewState private var installedApps:[String]=[]
    private struct Rule:Identifiable {
        let bundleID:String
        let goalID:String
        let goalTitle:String
        let scope:UUID
        var id:String {goalID+"."+bundleID}
    }
    private var rules:[Rule] {
        state.goals.flatMap{goal in
            goal.applicationIDs.sorted().map{Rule(bundleID:$0,goalID:goal.id,goalTitle:goal.title,scope:state.proWorkspaceGeneration)}
        }
    }
    private func t(_ ru:String,_ en:String)->String {state.language=="ru" ? ru:en}
    private func appName(_ id:String)->String {
        let title=ActivityView.name(id)
        let safe=ActivityLimitShieldView.title(title,id:id,domain:nil,ru:state.language=="ru")
        if id.caseInsensitiveCompare("com.Adobe.PremierePro") == .orderedSame,
           safe == t("Приложение","Application"){return "Adobe Premiere Pro"}
        return safe
    }
    private var availableApps:[String] {
        let owned=Set(rules.map(\.bundleID))
        return installedApps.filter{!owned.contains($0) && !state.activity.ledger.excluded.contains($0) &&
            !ActivityLedger.ignoredAppIDs.contains($0) && ProProtectionPolicy.bundleIdentifier($0) != nil}
    }
    private var newRule:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(t("Новая привязка","New link")).font(.callout.weight(.medium))
            if state.goals.isEmpty {
                Button(t("Создать цель","Create a goal")) {
                    let owner=state.proWorkspaceGeneration
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(for:.milliseconds(180))
                        guard state.hasPro,state.proWorkspaceGeneration==owner else{return}
                        state.screen = .activity;state.progressSection = .goals
                    }
                }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32))
            } else {
                ViewThatFits(in:.horizontal) {
                    HStack {ruleChoices}
                    VStack(alignment:.leading,spacing:8){ruleChoices}
                }
            }
        }.padding(10).background(palette.elevated.opacity(0.55),in:RoundedRectangle(cornerRadius:10))
    }
    @ViewBuilder private var ruleChoices:some View {
        ProChoiceMenu(title:t("Приложение","App"),selection:$selectedApp,
                      options:availableApps.map{($0,appName($0))},palette:palette,
                      searchPlaceholder:t("Найти приложение","Search apps"))
        ProChoiceMenu(title:t("Цель","Goal"),selection:$selectedGoal,
                      options:state.goals.map{($0.id,$0.title)},palette:palette)
        Button(t("Добавить","Add")) {
            guard availableApps.contains(selectedApp) else{issue=true;return}
            issue = !state.rememberProUsageRule(bundleID:selectedApp,goalID:selectedGoal,workspace:state.proWorkspaceGeneration)
            if !issue {selectedApp=""}
        }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:32,compact:true))
            .disabled(!availableApps.contains(selectedApp) || !state.goals.contains(where:{$0.id==selectedGoal}) ||
                      state.hasOpenInterval || state.day.active != nil)
    }
    private func loadApps() {
        let observed=Set(state.activity.ledger.days.values.flatMap{$0.applications.keys})
        let running=NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular}.compactMap(\.bundleIdentifier)
        let folders=["/Applications","/System/Applications","/System/Applications/Utilities",NSHomeDirectory()+"/Applications"]
        let installed=folders.flatMap{folder in
            ((try? FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:folder),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? [])
                .filter{$0.pathExtension.lowercased()=="app"}.compactMap{Bundle(url:$0)?.bundleIdentifier}
        }
        installedApps=observed.union(running).union(installed).sorted{appName($0).localizedStandardCompare(appName($1)) == .orderedAscending}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            WorkspaceModalHeader(title:t("Автоучёт по целям","Automatic goal tracking"),closeLabel:t("Закрыть","Close"),
                                 palette:palette,close:{dismiss()})
            Text(t("Активное время привязанных приложений засчитывается в выбранную цель. Удаление привязки не меняет прошлые записи.",
                   "Active time in linked apps counts toward the selected goal. Removing a link does not change past records."))
                .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            ProDisclosure(title:t("Привязать приложение","Link an app"),palette:palette) {newRule}
            if rules.isEmpty {
                VStack(alignment:.leading,spacing:8) {
                    Image(systemName:"link").font(.system(size:22,weight:.medium)).foregroundStyle(palette.secondary)
                    Text(t("Пока нет привязок","No links yet")).font(.headline)
                    Text(t("Выбери цель у приложения в разделе «Фактический день» и нажми «Запомнить».",
                           "Choose a goal for an app in Your actual day and select Remember."))
                        .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:12)
                Spacer(minLength:0)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:8) {
                        ForEach(rules){rule in
                            HStack(spacing:10) {
                                if let url=ActivityView.applicationURL(rule.bundleID) {
                                    Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:26,height:26)
                                } else {Image(systemName:"app").foregroundStyle(palette.secondary).frame(width:26,height:26)}
                                VStack(alignment:.leading,spacing:3) {
                                    Text(appName(rule.bundleID)).font(.callout.weight(.medium)).lineLimit(2)
                                    Text(rule.goalTitle).font(.caption).foregroundStyle(palette.secondary).lineLimit(2)
                                }
                                Spacer(minLength:4)
                                Button{pending=rule}label:{
                                    Image(systemName:"minus.circle").font(.system(size:17)).frame(width:30,height:30)
                                }.buttonStyle(WorkspaceRowStyle(palette:palette))
                                    .help(t("Удалить привязку","Remove link"))
                                    .accessibilityLabel(t("Удалить привязку","Remove link")+" "+appName(rule.bundleID))
                                    .disabled(state.hasOpenInterval || state.day.active != nil)
                            }.padding(10).background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            if state.hasOpenInterval || state.day.active != nil {
                Text(t("Заверши текущий фокус или занятие, чтобы изменить правила.","Finish the current focus or activity to edit links."))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            if issue {Text(t("Привязка изменилась. Проверь список ещё раз.","Link changed. Check the list again.")).font(.caption).foregroundStyle(palette.error)}
            HStack {Spacer();Button(state.text("doneAction")){dismiss()}.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))}
        }.padding(20).foregroundStyle(palette.ink)
        .alert(t("Отвязать приложение?","Unlink app?"),isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}}),presenting:pending){rule in
            Button(state.text("cancel"),role:.cancel){}
            Button(t("Отвязать","Unlink"),role:.destructive){
                issue = !state.removeProUsageRule(bundleID:rule.bundleID,goalID:rule.goalID,workspace:rule.scope)
                pending=nil
            }
        }message:{rule in Text(appName(rule.bundleID)+" → "+rule.goalTitle+"\n"+t("Учтённое время останется в статистике.","Previously logged time stays in your statistics."))}
        .onAppear{loadApps()}
        .onChange(of:state.proWorkspaceGeneration){_,_ in dismiss()}
        .onChange(of:state.hasPro){_,value in if !value{dismiss()}}
    }
}

struct ProAttentionCard: View {
    @ObservedObject var state:AppState
    @ObservedObject var tracker:ActivityTracker
    let palette:FocusPalette
    let range:ReportRange
    @TimeReviewState private var insight:ProAttentionInsight?
    @TimeReviewState private var generation:UUID?
    @TimeReviewState private var revision=0
    @TimeReviewState private var configureDistractions=false
    private func t(_ ru:String,_ en:String)->String {state.language=="ru" ? ru:en}
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(t("Что отвлекало во время фокуса","Distractions during focus")).font(.headline)
                Spacer();ProBadge(palette:palette)
            }
            if generation==state.proWorkspaceGeneration,let insight {
                if insight.observedSeconds>0 {
                    HStack(alignment:.firstTextBaseline,spacing:7) {
                        Text(state.actualActivityTime(insight.distractingSeconds)).font(.system(size:26,weight:.semibold)).monospacedDigit()
                        Text(t("в отмеченных отвлекающих приложениях","in apps you marked distracting")).font(.caption).foregroundStyle(palette.secondary)
                    }
                    Text(t("Есть наблюдения за ","Observed ")+state.actualActivityTime(insight.observedSeconds)+t(" из "," of ")+state.actualActivityTime(insight.focusSeconds)+t(" записанного фокуса."," recorded focus."))
                        .font(.caption).foregroundStyle(palette.secondary)
                    GeometryReader {proxy in
                        ZStack(alignment:.leading) {
                            Capsule().fill(palette.elevated)
                            Capsule().fill((palette.isClassic ? palette.secondary.opacity(0.35) : palette.chartSecondary.opacity(0.65))).frame(width:proxy.size.width*min(1,insight.observedSeconds/max(1,insight.focusSeconds)))
                            Capsule().fill(palette.chartInk).frame(width:proxy.size.width*min(1,insight.distractingSeconds/max(1,insight.focusSeconds)))
                        }
                    }.frame(height:6)
                    ForEach(Array(insight.rows.prefix(4))) {row in
                        HStack {
                            Text(ActivityView.name(row.id)).font(.callout)
                            Spacer()
                            Text(state.actualActivityTime(row.seconds)).font(.callout.weight(.medium)).monospacedDigit()
                        }
                    }
                    if insight.rows.count>4 {
                        ProDisclosure(title:t("Ещё \(insight.rows.count-4) приложений","\(insight.rows.count-4) more apps"),palette:palette) {
                            ForEach(Array(insight.rows.dropFirst(4))) {row in
                                HStack {Text(ActivityView.name(row.id));Spacer();Text(state.actualActivityTime(row.seconds))}
                                    .font(.callout)
                            }
                        }
                    }
                    if insight.distractingSeconds>0 {
                        Button(t("Настроить блокировку","Configure blocking")) { configureDistractions=true }
                            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:34))
                    } else {Text(t("Отмеченных отвлекающих приложений в наблюдениях нет. Это не означает, что весь фокус прошёл без отвлечений.","No marked distracting apps in observed time. This does not mean all focus was distraction-free.")).font(.callout).foregroundStyle(palette.secondary)}
                } else {
                    Text(t("Нет наблюдений приложений во время записанного фокуса. Включи точный учёт и запусти таймер.","No app observations overlap recorded focus. Turn on precise tracking and start a timer.")).font(.callout).foregroundStyle(palette.secondary)
                }
                Text(t("Последние 14 дней · только наблюдения на Mac. Неизвестное время не считается отвлечением.","Last 14 days · local observations only. Unknown time is not counted as distraction.")).font(.caption).foregroundStyle(palette.secondary)
            } else {
                Text(t("Нет доступных наблюдений за этот период.","No observations available for this period.")).font(.callout).foregroundStyle(palette.secondary)
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:18)
         .accessibilityIdentifier("progress.pro.attention")
         .focuselleSheet(isPresented:$configureDistractions) {
             DistractionSetupSheet(state:state,tracker:tracker,palette:palette)
         }
         .onReceive(state.$sessions.dropFirst()){_ in revision += 1}
         .onReceive(tracker.$ledger.dropFirst()){_ in revision += 1}
         .task(id:state.proWorkspaceGeneration.uuidString+"-\(state.proUsageRevision)-\(range.start)-\(range.end)-\(revision)") {
            let owner=state.proWorkspaceGeneration
            let next=state.proAttentionInsight(range:range)
            guard !Task.isCancelled,state.hasPro,owner==state.proWorkspaceGeneration else{return}
            generation=owner;insight=next
         }
    }
}
