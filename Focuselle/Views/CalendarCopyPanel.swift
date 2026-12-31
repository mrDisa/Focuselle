import SwiftUI
private typealias CopyState<T> = SwiftUI.State<T>

struct CalendarCopyPanel: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let close: () -> Void
    @CopyState private var chosen = Set<Date>()
    @CopyState private var candidate = Date()
    @CopyState private var weeks = 1
    @CopyState private var preview: CalendarCopy?
    @CopyState private var error = ""

    private func t(_ ru:String,_ en:String) -> String { state.language == "ru" ? ru : en }
    private var targets: [Date]? { try? CalendarCopy.targets(chosen,weeks:weeks) }
    private func label(_ date:Date) -> String {
        date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated).day().month(.abbreviated).year())
    }
    private func reason(_ code:String) -> String {
        switch code {
        case "duplicate": return t("Уже есть","Already scheduled")
        case "elapsed": return t("Время прошло","Time passed")
        case "outside-day": return t("За границей дня","Outside day")
        case "overlap": return t("Время занято","Time occupied")
        case "recorded": return t("Уже учтено","Already logged")
        default: return t("Конфликт","Conflict")
        }
    }

    private var defaultCandidate:Date {
        let calendar=Calendar.current
        let base=max(calendar.startOfDay(for:Date()),calendar.startOfDay(for:state.plannerDate))
        return calendar.date(byAdding:.day,value:1,to:base) ?? base
    }
    var body: some View {
        WorkspaceModalBackdrop(palette:palette,preferredWidth:550,preferredHeight:620,canDismiss:preview == nil && weeks == 1 && chosen == [defaultCandidate] && Calendar.current.isDate(candidate,inSameDayAs:defaultCandidate),discardPrompt:t("Выбранные даты и просмотр будут сброшены. В календарь ничего не добавится.","The selected dates and preview will be discarded. Nothing will be added to your calendar."),discardTitle:t("Закрыть без сохранения?","Close without saving?"),discardAction:t("Закрыть","Discard"),cancelAction:t("Отмена","Cancel"),close:close) { panel }
    }
    private var panel: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text(t("Копировать день","Copy day")).font(.title2.bold())
                Spacer()
                Button(action:close) { Image(systemName:"xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).accessibilityLabel(t("Закрыть","Close"))
            }
            Text(label(state.plannerDate)+" · "+t("Только расписание, без отметок и фактического времени.",
                                                "Schedule only, without reviews or logged time.")).foregroundStyle(palette.secondary)
            if let preview {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        ForEach(preview.previews.indices,id:\.self) { i in
                            let group = preview.previews[i]
                            Text(label(preview.dates[i])).font(.headline)
                            ForEach(group.additions) { plan in
                                Text("+  "+(plan.startMinute.map(plannedTime) ?? t("Без времени","Any time"))+"  "+state.title(plan.item)+" · \(plan.item.minutes) "+t("мин","min"))
                            }
                            ForEach(group.skipped.indices,id:\.self) { j in
                                let item = group.skipped[j]
                                let name = preview.originals.first { $0.item.id == item.itemID }.map {state.title($0.item)} ?? ""
                                Text(t("Пропустим","Skip")+" · "+(item.startMinute.map(plannedTime) ?? "")+" "+name+" · "+reason(item.reason))
                                    .foregroundStyle(palette.secondary)
                            }
                            Divider()
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                HStack {
                    Button(t("Назад","Back")) { self.preview=nil; error="" }
                        .buttonStyle(WorkspaceActionStyle(palette:palette,compact:true))
                    Spacer()
                    Button(t("Добавить","Add")+" (\(preview.additions.count))") {
                        do { try state.applyCalendarCopy(preview); close() }
                        catch { self.preview=nil; self.error=t("План изменился. Проверь даты ещё раз.","Schedule changed. Review the dates again.") }
                    }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,compact:true))
                        .disabled(preview.additions.isEmpty)
                }
            } else {
                selection
                Button(t("Проверить даты","Review dates")) {
                    guard let targets else { return }
                    do { preview=try state.previewCalendarCopy(from:state.plannerDate,to:targets); error="" }
                    catch { self.error=t("Проверь даты и заверши активную сессию. Исходный день копировать на себя нельзя.",
                                         "Check dates and finish any running session. Exclude the source day.") }
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,compact:true)).disabled(targets == nil)
            }
            if !error.isEmpty { Text(error).font(.callout) }
        }.padding(18).background(palette.panel,in:RoundedRectangle(cornerRadius:20))
            .onAppear {
                candidate = defaultCandidate
                chosen = [candidate]
            }
    }

    private var selection: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Text(t("Куда скопировать","Copy to")).font(.headline)
                HStack {
                    DatePicker("",selection:$candidate,in:Calendar.current.startOfDay(for:Date())...,displayedComponents:.date)
                        .labelsHidden().datePickerStyle(.field).environment(\.locale,state.locale)
                    Button(t("Добавить дату","Add date")) { chosen.insert(Calendar.current.startOfDay(for:candidate)) }
                        .buttonStyle(WorkspaceActionStyle(palette:palette,compact:true))
                        .disabled(chosen.contains(Calendar.current.startOfDay(for:candidate)) || Calendar.current.isDate(candidate,inSameDayAs:state.plannerDate))
                }
                ForEach(chosen.sorted(),id:\.self) { date in
                    HStack {
                        Text(label(date))
                        Button { chosen.remove(date) } label: { Image(systemName:"minus.circle") }
                            .buttonStyle(.plain).accessibilityLabel(t("Убрать дату","Remove date"))
                    }
                }
                Divider()
                Text(t("Сколько недель подряд","Consecutive weeks")).font(.headline)
                Picker("",selection:$weeks) {
                    ForEach([1,2,4,8],id:\.self) { count in Text(count == 1 ? t("Один раз","Once") : "\(count)").tag(count) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:320)
                if let targets {
                    Text(targets.map(label).joined(separator:"  ·  ")).foregroundStyle(palette.secondary)
                } else {
                    Text(t("Выбери от 1 до 24 дат с учётом повторов.","Select 1–24 dates including repeats."))
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}
