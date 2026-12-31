import SwiftUI
import UniformTypeIdentifiers

private typealias TransferState<T> = SwiftUI.State<T>
enum CalendarTransfer: Equatable { case ics, copy }

#if CALENDAR_TRANSFER_TEST
struct ImportFixtureKey: EnvironmentKey {
    static let defaultValue: Data? = nil
}
extension EnvironmentValues {
    var importFixture:Data? {
        get { self[ImportFixtureKey.self] }
        set { self[ImportFixtureKey.self] = newValue }
    }
}
#endif

struct CalendarImportPanel: View {
    @ObservedObject var state: AppState
    let palette:FocusPalette
    let close:()->Void
    @TransferState private var from = Calendar.current.date(byAdding:.day,value:-30,to:Date()) ?? Date()
    @TransferState private var through = Calendar.current.date(byAdding:.day,value:30,to:Date()) ?? Date()
    @TransferState private var showPicker = false
    @TransferState private var preview:CalendarImport.Preview?
    @TransferState private var loading = false
    @TransferState private var message = ""
    @TransferState private var completed = false
    @TransferState private var review:EveningReviewRoute?
    @TransferState private var job:Task<Void,Never>?
    @TransferState private var token = UUID()
    #if CALENDAR_TRANSFER_TEST
    @Environment(\.importFixture) private var fixture
    #endif
    private func t(_ ru:String,_ en:String)->String {state.language == "ru" ? ru:en}

    private var datesUnchanged:Bool {
        let calendar=Calendar.current
        let now=Date()
        return calendar.isDate(from,inSameDayAs:calendar.date(byAdding:.day,value:-30,to:now) ?? now)
            && calendar.isDate(through,inSameDayAs:calendar.date(byAdding:.day,value:30,to:now) ?? now)
    }

    var body: some View {
        WorkspaceModalBackdrop(palette:palette,preferredWidth:550,preferredHeight:state.calendarImportAccount == nil ? 220 : (completed ? 280 : (preview == nil ? (message.isEmpty ? 360 : 415) : 620)),canDismiss:!loading && !showPicker && (completed || (preview == nil && datesUnchanged)),discardPrompt:(loading || showPicker) ? nil : t("Выбранные даты и просмотр будут сброшены. В календарь ничего не добавится.","The selected dates and preview will be discarded. Nothing will be added to your calendar."),discardTitle:t("Закрыть без сохранения?","Close without saving?"),discardAction:t("Закрыть","Discard"),cancelAction:t("Отмена","Cancel"),close:close) { panel }
    }
    private var panel: some View {
        VStack(alignment:.leading,spacing:14) {
            WorkspaceModalHeader(title:t("Импорт календаря","Import calendar"),closeLabel:t("Закрыть","Close"),palette:palette,close:close)
            if let id = state.calendarImportAccount {
                if completed, let preview {
                    success(preview)
                } else if let preview {
                    summary(preview)
                    HStack {
                        Button(t("Назад","Back")) {self.preview=nil;message=""}
                            .buttonStyle(WorkspaceActionStyle(palette:palette,compact:true))
                        Spacer()
                        Button(t("Добавить","Add")+" (\(preview.additions.count))") {
                            do {
                                try state.applyCalendarImport(preview,accountID:id)
                                completed=true;message=""
                            } catch { message=t("Не удалось применить. Проверь синхронизацию, заверши активную сессию и повтори просмотр.","Check sync, end any running session and preview again.") }
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,compact:true))
                            .disabled(preview.additions.isEmpty || state.hasOpenInterval || state.day.active != nil)
                    }
                } else {
                    setup
                }
                if !message.isEmpty { Text(message).font(.callout).fixedSize(horizontal:false,vertical:true) }
            } else {
                Text(t("Для импорта войди в аккаунт и включи синхронизацию. Гостевой план не переносится автоматически. Если есть конфликт синхронизации, сначала разреши его.",
                       "Sign in and enable sync for import. Guest plans are not transferred automatically. Resolve any sync conflict first."))
                Button(t("Открыть профиль","Open profile")) {close();state.openAccountProfile()}
                    .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
            }
        }.padding(20).foregroundStyle(palette.ink).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .onChange(of:state.proWorkspaceGeneration) { _,_ in close() }
            .onChange(of:state.calendarImportAccount) { _,_ in close() }
            .onDisappear { token=UUID();job?.cancel() }
            .focuselleSheet(item:$review) { EveningReviewView(state:state,route:$0) }
    }

    private var setup:some View {
        VStack(alignment:.leading,spacing:16) {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Text(t("Перенеси расписание из Google Calendar или Apple Calendar. Выбери распакованный файл .ics.",
                           "Bring your schedule from Google Calendar or Apple Calendar. Choose an unzipped .ics file."))
                        .font(.system(size:14)).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                    VStack(alignment:.leading,spacing:8) {
                        Text(t("Период импорта","Import period")).font(.system(size:13,weight:.medium))
                        VStack(spacing:0) {
                            dateRow(t("С","From"),selection:$from)
                            Divider().overlay(palette.border).padding(.horizontal,12)
                            dateRow(t("По","Through"),selection:$through)
                        }.background(palette.elevated,in:RoundedRectangle(cornerRadius:12))
                        Text(t("До 366 дней · 8 МБ · 2 000 частей событий","Up to 366 days · 8 MB · 2,000 event segments"))
                            .font(.system(size:11)).foregroundStyle(palette.secondary)
                    }
                    Text(state.accountCalendarSyncAvailable == true
                        ? t("События синхронизируются с аккаунтом. Участники, ссылки и места не переносятся.",
                            "Events sync with your account. Attendees, links and locations are omitted.")
                        : t("Файл обрабатывается на Mac. Пока облачная синхронизация не подтверждена, события сохраняются на этом Mac. Участники, ссылки и места не переносятся.",
                            "Events stay on this Mac until calendar sync is confirmed. Attendees, links and locations are omitted."))
                        .font(.system(size:12)).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden).disabled(loading)
            if loading { Text(t("Читаем календарь…","Reading calendar…")).font(.callout).foregroundStyle(palette.secondary) }
            Button {
                #if CALENDAR_TRANSFER_TEST
                if let fixture { load(nil,fixture);return }
                #endif
                showPicker=true
            } label: {
                Label(t("Выбрать файл .ics","Choose .ics file"),systemImage:"folder").frame(maxWidth:.infinity)
            }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:40)).disabled(loading)
        }.fileImporter(isPresented:$showPicker,allowedContentTypes:[UTType(filenameExtension:"ics") ?? .data]) { value in
            if case .success(let url) = value {load(url,nil)}
        }
    }

    private func dateRow(_ title:String,selection:Binding<Date>)->some View {
        HStack(spacing:12) {
            Text(title).font(.system(size:14)).foregroundStyle(palette.secondary)
            Spacer(minLength:8)
            DatePicker(title,selection:selection,displayedComponents:.date).labelsHidden().datePickerStyle(.field)
                .environment(\.locale,state.locale).tint(palette.accent)
        }.padding(.horizontal,12).frame(minHeight:40)
    }

    private func load(_ url:URL?,_ fixture:Data?) {
        let start=from,end=through,scope=state.proWorkspaceGeneration,owner=state.calendarImportAccount
        let request=UUID()
        token=request;message="";loading=true
        job=Task {
            let worker = Task.detached(priority:.userInitiated) {
                let data:Data
                if let url {
                    let access=url.startAccessingSecurityScopedResource()
                    defer { if access {url.stopAccessingSecurityScopedResource()} }
                    data=try CalendarImport.read(url)
                } else if let fixture { data=fixture }
                else {throw CalendarImport.Failure.file}
                return try CalendarImport.parse(data,from:start,through:end)
            }
            defer {if token == request {loading=false}}
            do {
                let parsed = try await withTaskCancellationHandler(operation:{try await worker.value},onCancel:{worker.cancel()})
                guard !Task.isCancelled,token==request,owner==state.calendarImportAccount,scope==state.proWorkspaceGeneration else {return}
                preview=CalendarImport.preview(parsed,book:state.day,workspace:scope)
            } catch CalendarImport.Failure.dates {message=t("Выбери от 1 до 366 дней.","Select 1–366 days.")}
            catch CalendarImport.Failure.limit {message=t("Слишком большой календарь. Сократи период или экспортируй один календарь.","Reduce the range or export a smaller calendar.")}
            catch {message=t("Не удалось прочитать файл. Нужен распакованный .ics в UTF-8.","Choose an unzipped UTF-8 .ics file.")}
        }
    }

    private func summary(_ p:CalendarImport.Preview)->some View {
        let r=p.parsed
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:11) {
                Text(t("Проверка перед импортом","Review import")).font(.headline)
                Text((state.displayedName ?? "")+" · "+r.zone).font(.caption).foregroundStyle(palette.secondary)
                Text(t("Занятия попадут в план статистики. Фактическое время появится после отметки выполнения; события на весь день часов не начисляют.","Activities appear in planned statistics. Actual time appears after review; all-day markers add no hours.")).font(.callout)
                if r.allDay>0 {Text(t("На весь день · \(r.allDay). Отметки без плановых минут.","All day · \(r.allDay). Markers without planned time."))}
                if r.split>0 {Text(t("Разделены по дням или границам периода · \(r.split)","Split by day or range boundary · \(r.split)"))}
                if r.rounded>0 {Text(t("Округлены до целых минут · \(r.rounded)","Rounded to minute boundaries · \(r.rounded)"))}
                if p.duplicates+r.repeated>0 {Text(t("Повторы и ранее перенесённые события · ","Duplicates and prior imports · ")+String(p.duplicates+r.repeated))}
                if r.cancelled+r.outside>0 {Text(t("Исключены, отменены или вне периода · ","Excluded, cancelled or outside range · ")+String(r.cancelled+r.outside))}
                if !r.warnings.isEmpty {
                    Text(t("Не поддерживаются или повреждены · \(r.warnings.count)","Unsupported or invalid · \(r.warnings.count)")).font(.headline)
                    ForEach(r.warnings.indices,id:\.self){ i in Text(r.warnings[i].isEmpty ? t("Без названия","Untitled"):r.warnings[i]) }
                }
                if !p.conflicts.isEmpty {
                    Text(t("Пропустим пересечения · ","Conflicts to skip · ")+String(p.conflicts.count)).font(.headline)
                    ForEach(p.conflicts) { row($0) }
                }
                Divider()
                Text(t("Новые записи · ","New entries · ")+String(p.additions.count)).font(.headline)
                ForEach(p.additions) { row($0) }
            }.frame(maxWidth:.infinity,alignment:.leading).font(.callout)
        }
    }
    private func row(_ plan:ActivityPlan)->some View {
        VStack(alignment:.leading,spacing:3) {
            Text(state.title(plan.item)).fontWeight(.medium)
            Text(plan.day+" · "+(plan.isCalendarMarker ? t("Весь день","All day") :
                (plan.startMinute.map(plannedTime) ?? "")+" · \(plan.item.minutes) "+t("мин","min")))
                .font(.caption).foregroundStyle(palette.secondary)
        }
    }
    @ViewBuilder private func success(_ value:CalendarImport.Preview)->some View {
        Text(t("Добавлено на этом Mac · ","Added on this Mac · ")+String(value.additions.count)).font(.headline)
        Text(state.accountCalendarSyncAvailable == true
            ? t("События будут доступны на других Mac после синхронизации аккаунта. Прошедшие занятия остаются без отметок.",
                "Events will appear on your other Macs after account sync. Past activities remain unmarked.")
            : t("Перенос на другие Mac ожидает подтверждения поддержки сервером. Прошедшие занятия остаются без отметок.",
                "Transfer to other Macs awaits confirmation of server support. Past activities remain unmarked."))
        if let plan=value.additions.last(where:{$0.elapsed(at:Date())}),let date=LocalDay.date(plan.day) {
            Button(t("Подвести итоги за ","Review ")+plan.day) {review=EveningReviewRoute(state,date:date)}
                .buttonStyle(WorkspaceActionStyle(palette:palette))
        }
        Button(t("В календарь","Back to calendar")) {close()}.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true))
    }
}
