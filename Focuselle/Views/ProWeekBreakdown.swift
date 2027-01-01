import SwiftUI
private typealias BreakdownState<T> = SwiftUI.State<T>

/// A drill-down in the weekly report, not a second source of time totals.
struct ProWeekBreakdown:View {
    @ObservedObject var state:AppState
    @ObservedObject var tracker:ActivityTracker
    let palette:FocusPalette
    let weekly:ProWeeklyReport
    let detail:ProWeekDetail
    @Binding var day:String?
    @Binding var setup:Bool
    @BreakdownState private var selection:String?
    @BreakdownState private var expanded=false
    @BreakdownState private var observations:ProWeekObservations?
    @BreakdownState private var loaded:Revision?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Revision:Equatable {
        let scope:UUID
        let paid:Bool
        let change:Int
        let categories:[String:ActivityCategory]
        let excluded:Set<String>
        let intervals:[ProWeekDetail.Slice]
    }
    private var revision:Revision {
        .init(scope:state.proWorkspaceGeneration,paid:state.hasPro,change:state.proUsageRevision,
              categories:tracker.ledger.categories,excluded:tracker.ledger.excluded,intervals:detail.intervals)
    }
    private func t(_ ru:String,_ en:String)->String { state.language=="ru" ? ru:en }
    private func time(_ minutes:Double)->String {state.actualActivityTime(minutes*60)}
    private func appName(_ id:String)->String {
        ActivityLimitShieldView.title(ActivityView.name(id),id:id,domain:nil,ru:state.language=="ru")
    }
    private func name(_ row:ProActivityAllocation.Row)->String {
        row.item.map{state.title($0)} ?? row.title ?? t("Фокус без занятия","Unassigned focus")
    }
    private func dateLabel(_ key:String)->String {
        LocalDay.date(key)?.formatted(.dateTime.locale(state.locale).day().month(.abbreviated)) ?? key
    }
    private struct Line:Identifiable {
        let row:ProActivityAllocation.Row
        var id:String {row.id}
        let plan:Double
        let actual:Double
        let usage:ProWeekObservations.Summary?
    }
    private func lines(_ data:ProWeekObservations?)->[Line] {
        (weekly.allocation?.rows ?? []).compactMap { row -> Line? in
            if let day {
                let key=ProWeekDetail.Key(day:day,activity:row.id)
                guard let cell=detail.cells[key] else{return nil}
                return Line(row:row,plan:cell.planned,actual:cell.actual,usage:data?.cells[key])
            }
            guard row.actualMinutes>0 || row.plannedMinutes>0 else{return nil}
            return Line(row:row,plan:row.plannedMinutes,actual:row.actualMinutes,usage:data?.activities[row.id])
        }.sorted { a,b in
            if a.actual != b.actual {return a.actual>b.actual}
            if a.plan != b.plan {return a.plan>b.plan}
            return a.id<b.id
        }
    }

    var body:some View {
        let request=revision
        let data=loaded==request && request.paid ? observations:nil
        let rows=lines(data)
        let peak=max(1,rows.map{max($0.plan,$0.actual)}.max() ?? 1)
        let ambiguous=day.map{detail.ambiguous[$0] ?? 0} ?? weekly.allocation?.ambiguousMinutes ?? 0
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(t("Куда ушло время","Where time went")).font(.headline)
                Spacer(minLength:4)
                if day != nil {
                    Button(t("Вся неделя","Full week")){day=nil}.buttonStyle(.plain)
                        .font(.caption.weight(.medium)).underline()
                }
            }
            if rows.isEmpty && ambiguous==0 {
                Text(t("Нет занятий за этот день.","No activities on this day.")).font(.callout).foregroundStyle(palette.secondary)
            } else {
                HStack(spacing:12) {
                    Label(t("План","Plan"),systemImage:"minus").foregroundStyle(palette.chartSecondary)
                    Label(t("Факт","Actual"),systemImage:"minus").foregroundStyle(palette.chartInk)
                    Spacer()
                    Text(t("План / факт","Plan / actual")).foregroundStyle(palette.secondary)
                }.font(.caption)
                ForEach(Array(rows.prefix(expanded ? rows.count:4))) { line in
                    lineView(line,peak:peak)
                    if selection==line.id { breakdown(line,data:data,ready:loaded==request) }
                }
                if rows.count>4 {
                    Button(expanded ? t("Свернуть","Show less"):t("Все занятия","All activities")+" (\(rows.count))") {
                        expanded.toggle();selection=nil
                    }.buttonStyle(.plain).font(.callout.weight(.medium))
                }
            }
            if ambiguous>0 {
                Text(t("Пересечения без однозначного занятия: ","Overlaps without a unique activity: ")+time(ambiguous))
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            if rows.contains(where:{$0.actual>0}) {
                Divider()
                let summary=day.map{data?.days[$0]} ?? data?.total
                let amount=rows.reduce(0){$0+$1.actual}
                let unplaced=day.flatMap { key in weekly.report.days.first{$0.day==key}?.unplacedMinutes } ?? weekly.report.current.unplacedMinutes
                usageSummary(summary,exact:max(0,amount-unplaced),ready:loaded==request,failed:loaded==request && data==nil)
            }
        }
        .onChange(of:day){_,_ in selection=nil;expanded=false}
        .task(id:request) {
            observations=nil;loaded=nil
            guard request.paid,state.hasPro,request==revision else{return}
            guard let raw=state.proWeekSamples(request.intervals) else{loaded=request;return}
            let result=await Task.detached(priority:.userInitiated) {
                ProWeekObservations(intervals:request.intervals,usage:raw,categories:request.categories,excluded:request.excluded)
            }.value
            guard !Task.isCancelled,state.hasPro,request==revision else{return}
            observations=result;loaded=request
        }
    }

    private func toggle(_ id:String) {
        withAnimation(reduceMotion ? nil:.focuselle(0.16)){selection=selection==id ? nil:id}
    }
    private func patternLabel(_ pattern:ProWeekDetail.Pattern)->String {
        let count="\(pattern.overruns)"+t(" из "," of ")+"\(pattern.count)"
        return t("Дольше плана · ","Over plan · ")+count
    }
    private func lineView(_ line:Line,peak:Double)->some View {
        Button {toggle(line.id)} label:{
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:6) {
                    Image(systemName:selection==line.id ? "chevron.down":"chevron.right")
                        .font(.caption2.weight(.semibold)).foregroundStyle(palette.secondary).frame(width:10)
                    Text(name(line.row)).font(.callout.weight(.medium)).lineLimit(2)
                    Spacer(minLength:2)
                    Text((line.plan>0 ? time(line.plan):"—")+" / "+(line.actual>0 ? time(line.actual):"—"))
                        .font(.caption.weight(.medium)).monospacedDigit().fixedSize()
                }
                GeometryReader { geo in
                    VStack(alignment:.leading,spacing:2) {
                        Capsule().fill(palette.chartSecondary).frame(width:geo.size.width*line.plan/peak,height:3)
                        Capsule().fill(palette.chartInk).frame(width:geo.size.width*line.actual/peak,height:5)
                    }
                }.frame(height:10)
                if day==nil,let pattern=detail.patterns[line.id] {
                    Label(patternLabel(pattern),systemImage:"clock.arrow.circlepath")
                        .font(.caption.weight(.medium)).foregroundStyle(palette.ink)
                }
                if let usage=line.usage,let top=usage.ranked.first {
                    Text(t("Отвлекающие · ","Distracting · ")+appName(top)+" · "+state.actualActivityTime(usage.apps[top] ?? 0))
                        .font(.caption).foregroundStyle(palette.secondary).lineLimit(2)
                }
            }.padding(.vertical,3).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("progress.pro.weekly.activity."+line.id)
            .accessibilityAddTraits(selection==line.id ? .isSelected:[])
    }

    private func difference(_ delta:Double)->String {
        if abs(delta)<0.001 {return t("По плану","On plan")}
        return (delta>0 ? t("Дольше на ","Over by "):t("Короче на ","Under by "))+time(abs(delta))
    }

    private func comparison(_ attempt:ProWeekDetail.Comparison,usage:ProWeekObservations.Summary?)->some View {
        let start=attempt.startMinute.map{String(format:"%02d:%02d",$0/60,$0%60)+" · "} ?? ""
        return VStack(alignment:.leading,spacing:3) {
            Text(t("План ","Plan ")+start+time(attempt.planned)+" → "+time(attempt.actual)+" · "+difference(attempt.actual-attempt.planned))
                .foregroundStyle(palette.ink)
            if let usage {
                Text(t("Наблюдалось ","Observed ")+state.actualActivityTime(usage.observed)+t(" из "," of ")+time(attempt.actual))
                ForEach(usage.ranked,id:\.self) { id in
                    Text(appName(id)+" · "+state.actualActivityTime(usage.apps[id] ?? 0))
                }
            } else {
                Text(t("Нет наблюдений для этой записи","No observations for this record"))
            }
        }
    }

    private func breakdown(_ line:Line,data:ProWeekObservations?,ready:Bool)->some View {
        VStack(alignment:.leading,spacing:9) {
            if day==nil,detail.patterns[line.id] != nil {
                Text(t("Сравниваем только завершённые занятия с однозначной записью времени.",
                       "Only completed plans with unambiguous records are compared.")).font(.caption)
            }
            let peak=detail.cells.filter{$0.key.activity == line.id}.values.reduce(1.0){max($0,$1.planned,$1.actual)}
            ForEach(weekly.report.days) { date in
                let key=ProWeekDetail.Key(day:date.day,activity:line.id)
                if (day==nil || day==date.day),let cell=detail.cells[key] {
                    VStack(alignment:.leading,spacing:4) {
                        HStack(spacing:6) {
                            Text(dateLabel(date.day)).font(.callout.weight(.medium))
                            Spacer(minLength:0)
                            Text((cell.planned>0 ? time(cell.planned):"—")+" / "+(cell.actual>0 ? time(cell.actual):"—"))
                                .monospacedDigit()
                        }
                        if day == nil {
                            Button {
                                day=date.day
                            } label:{
                                HStack(spacing:10) {
                                    GeometryReader { geo in
                                        VStack(alignment:.leading,spacing:3) {
                                            Capsule().fill(palette.chartSecondary).frame(width:geo.size.width*cell.planned/peak,height:3)
                                            Capsule().fill(palette.chartInk).frame(width:geo.size.width*cell.actual/peak,height:5)
                                        }
                                    }.frame(height:11)
                                    Image(systemName:"chevron.right").font(.caption2)
                                }.frame(minHeight:26).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel(t("Показать день · ","Show day · ")+dateLabel(date.day))
                                .accessibilityIdentifier("progress.pro.activity.day."+date.day)
                        }
                        let separate=cell.comparisons.count>1 || cell.comparisons.contains{$0.actual != cell.actual || $0.planned != cell.planned}
                        ForEach(cell.comparisons,id:\.planID) { attempt in
                            if separate && ready {
                                comparison(attempt,usage:data?.plans[attempt.planID])
                            } else if !separate {
                                Text(difference(attempt.actual-attempt.planned)).foregroundStyle(palette.ink)
                            }
                        }
                        if cell.unplanned>0 {Text(t("Вне плана: ","Unplanned: ")+time(cell.unplanned))}
                        if cell.actual==0 {Text(t("Нет записи времени","No time logged"))}
                        if cell.unplaced>0 {Text(t("Без точного интервала: ","Without timestamps: ")+time(cell.unplaced))}
                        // A manual addendum may change the daily total but it
                        // cannot supply another observation. Do not repeat the
                        // exact same app minutes under the daily subtotal.
                        let shown=separate ? cell.comparisons.reduce(0.0){$0+(data?.plans[$1.planID]?.observed ?? 0)}:0
                        let observed=data?.cells[key]?.observed ?? 0
                        if cell.actual>cell.unplaced && ready && (!separate || observed>shown+0.001) {
                            if let usage=data?.cells[key],usage.observed>0 {
                                Text((separate ? t("Всего за день · ","Day total · "):"")+t("Наблюдалось ","Apps observed for ")+state.actualActivityTime(usage.observed)+t(" из "," of ")+time(cell.actual-cell.unplaced))
                                ForEach(usage.ranked,id:\.self) { id in
                                    HStack {
                                        Text(appName(id)).lineLimit(2)
                                        Spacer()
                                        Text(state.actualActivityTime(usage.apps[id] ?? 0)).monospacedDigit()
                                    }.foregroundStyle(palette.ink)
                                }
                            } else {Text(t("Нет наблюдений приложений","No app observations"))}
                        }
                    }
                }
            }
        }.font(.caption).foregroundStyle(palette.secondary)
            .padding(10).frame(maxWidth:.infinity,alignment:.leading).background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
            .accessibilityIdentifier("progress.pro.weekly.activity.detail")
    }

    private func usageSummary(_ summary:ProWeekObservations.Summary?,exact:Double,ready:Bool,failed:Bool)->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(t("Приложения во время занятий","Apps during activities")).font(.headline)
                Spacer(minLength:4)
                if let summary,summary.observed>0 {
                    Button(t("Настроить","Configure")){setup=true}
                        .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                }
            }
            if !ready {ProgressView().controlSize(.small)}
            else if failed {Text(t("Журнал недоступен.","Journal unavailable."))}
            else if exact<=0 {Text(t("Нет точных интервалов для сопоставления.","No timed intervals to compare."))}
            else if let summary,summary.observed>0 {
                Text(t("В отмеченных отвлекающих приложениях: ","In apps marked distracting: ")+state.actualActivityTime(summary.marked))
                    .font(.callout.weight(.medium)).foregroundStyle(palette.ink)
                Text(t("Наблюдалось ","Observed ")+state.actualActivityTime(summary.observed)+t(" из "," of ")+time(exact)+t(" точного времени по текущим категориям."," timed. Current categories."))
            } else {
                Text(t("Нет наблюдений за эти интервалы. Журнал на этом Mac хранится 14 дней.",
                       "No observations during these intervals. This Mac retains 14 days of data."))
            }
        }.font(.caption).foregroundStyle(palette.secondary)
    }
}
