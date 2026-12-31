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
    @ActivityViewState private var selectedCategory:ActivityCategory?
    @ActivityViewState private var selectedAppDay:Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            if recorded {
                summaryCard(summary,total:total)
                if range.count>1 {weeklyBreakdown(week.entries)}
            }
            recordingCard
            if recorded {appsCard(summary,total:total)}
            if state.hasPro {
                ProTimeReviewCard(state:state,tracker:tracker,palette:palette)
                ProAttentionCard(state:state,tracker:tracker,palette:palette,range:range)
            }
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
        .onChange(of:state.reportRange){_,_ in selectedCategory=nil;selectedAppDay=nil;tracker.dismissCategoryEdit()}
        .onChange(of:state.proWorkspaceGeneration){_,_ in selectedCategory=nil;selectedAppDay=nil;tracker.dismissCategoryEdit()}
        .onDisappear { tracker.dismissCategoryEdit() }
        .focuselleSheet(item: $limitTarget) { target in AppRestrictionEditor(state: state, tracker: tracker, bundleID: target.id) { limitTarget = nil } }
        .focuselleSheet(isPresented: $consentOpen,confirmOnBackdrop:false) { ActivityConsentPrompt(state: state, tracker: tracker) }
        .focuselleSheet(isPresented: $settingsOpen,confirmOnBackdrop:false) { notificationSheet }
        .focuselleSheet(isPresented: $dataOpen,confirmOnBackdrop:false,onDismiss: {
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
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment:.top,spacing:12) {
                    recordingTitle
                    Spacer(minLength:4)
                    if tracker.enabled {
                        Button(state.language=="ru" ? "Приостановить":"Pause") { tracker.pause() }
                            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
                            .disabled(tracker.strictProfileRunning)
                    } else if !tracker.error {
                        Button(state.language=="ru" ? "Включить учёт":"Enable tracking") { consentOpen=true }
                            .buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:32,compact:true))
                    }
                }
                Text(state.language=="ru" ? "Учитывает активные приложения. Отвлечения и ограничения настраиваются отдельно.":
                     "Records active apps. Distractions and restrictions are configured separately.")
                    .font(.system(size:13)).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                if tracker.error {Text(state.text("activityStorageError")).font(.callout).foregroundStyle(palette.error)}
                if tracker.strictProfileRunning {Text(!tracker.activeCalendarProtection.isEmpty ? (state.language=="ru" ? "Работает защита по календарю. Останови её в настройках профиля, чтобы изменить учёт.":"Calendar protection is running. Pause it in the profile to change tracking.") : (state.language=="ru" ? "Строгая защита активна. Поставь фокус на паузу, чтобы изменить учёт.":"Strict protection is active. Pause focus to change tracking.")).font(.caption).foregroundStyle(palette.secondary)}
                Divider()
                DistractionSetupButton(state:state,tracker:tracker,palette:palette)
            }
        }
    }
    private var recordingTitle: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(state.language=="ru" ? "Учёт приложений":"App tracking").font(.system(size:18,weight:.semibold))
            HStack(spacing:6) {
                Circle().fill(tracker.enabled ? palette.accent : Color.secondary.opacity(0.5)).frame(width:6,height:6)
                Text(state.text("activityStatus_" + tracker.status)).font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }
    private func weeklyBreakdown(_ entries: [ActivityWeek.Entry]) -> some View {
        let scale = reviewTimeCeiling(entries.map(\.active).max() ?? 0)
        let selected = entries.first { $0.date == selectedAppDay }
        let categories=ActivityCategory.allCases.filter { category in
            entries.contains { entry in entry.day.map{categoryTotal(category,in:$0)>0} ?? false }
        }
        let chartHeight:CGFloat=126
        return card {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text(state.text("activityByDay")).font(.headline)
                    Spacer(minLength:0)
                    Text((state.language=="ru" ? "Дней с учётом: ":"Recorded days: ")+"\(entries.filter{$0.day != nil}.count)/\(entries.count)")
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.8).monospacedDigit().foregroundStyle(palette.secondary)
                }
                if !categories.isEmpty {
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:16) {
                            ForEach(categories,id:\.self) { category in appChartLegend(category) }
                        }.fixedSize(horizontal:true,vertical:false)
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:112),alignment:.leading)],alignment:.leading,spacing:8) {
                            ForEach(categories,id:\.self) { category in appChartLegend(category) }
                        }
                    }.accessibilityIdentifier("progress.apps.chartLegend")
                }
                HStack(alignment:.top,spacing:10) {
                    VStack(alignment:.trailing,spacing:0) {
                        Text(time(scale));Spacer(minLength:0);Text(time(scale/2));Spacer(minLength:0);Text("0")
                    }.font(.system(size:10)).monospacedDigit().foregroundStyle(palette.secondary).frame(height:chartHeight)
                    ZStack(alignment:.top) {
                        ReviewChartGrid(palette:palette,height:chartHeight)
                        if entries.count>7 {
                            ScrollView(.horizontal,showsIndicators:false) {
                                LazyHStack(alignment:.bottom,spacing:4) {
                                    ForEach(entries) { entry in
                                        dailyAppBar(entry,scale:scale,height:chartHeight,categories:categories,dense:true).frame(width:36)
                                    }
                                }
                            }.frame(height:chartHeight+24).defaultScrollAnchor(.trailing)
                        } else {
                            HStack(alignment:.bottom,spacing:6) {
                                ForEach(entries) { entry in
                                    dailyAppBar(entry,scale:scale,height:chartHeight,categories:categories,dense:false)
                                }
                            }
                        }
                    }
                }
                if let selected {
                    VStack(alignment:.leading,spacing:10) {
                    HStack(alignment:.center,spacing:10) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(selected.date.formatted(.dateTime.locale(state.locale).weekday(.wide).day().month(.abbreviated)))
                                .font(.callout.weight(.medium))
                            Text(selected.day == nil ? state.text("activityMissingDay") : time(selected.active))
                                .font(.system(size:22,weight:.semibold)).monospacedDigit()
                        }
                        Spacer(minLength:4)
                        Button(state.language=="ru" ? "За день":"Day details") {
                            state.selectReportRange(start:selected.date,end:selected.date)
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                        Button { selectedAppDay=nil } label:{Image(systemName:"xmark").frame(width:24,height:24)}
                            .buttonStyle(WorkspaceRowStyle(palette:palette))
                            .accessibilityLabel(state.language=="ru" ? "Снять выбор":"Clear selection")
                    }
                    if let day=selected.day {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:110),alignment:.leading)],alignment:.leading,spacing:8) {
                            ForEach(categories.filter{categoryTotal($0,in:day)>0},id:\.self){ category in
                                VStack(alignment:.leading,spacing:4) {
                                    appChartLegend(category)
                                    Text(time(categoryTotal(category,in:day))).font(.callout.weight(.medium)).monospacedDigit()
                                }.frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }
                    }
                    }.padding(12).background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
                    .accessibilityIdentifier("progress.apps.dayDetail")
                }
                if entries.contains(where:{$0.day==nil}) {
                    ReviewChartLegend(palette:palette,label:state.text("activityMissingDay"),strength:0,outlined:true)
                }
            }
        }
    }

    private func appChartLegend(_ category:ActivityCategory)->some View {
        HStack(spacing:6) {
            RoundedRectangle(cornerRadius:3).fill(categoryInk(category))
                .overlay(RoundedRectangle(cornerRadius:3).strokeBorder(palette.secondary.opacity(0.2)))
                .frame(width:12,height:10)
            Text(state.text(category.textKey)).font(.caption).foregroundStyle(palette.secondary)
                .lineLimit(1)
        }.accessibilityElement(children:.combine)
    }

    private func dailyAppBar(_ entry:ActivityWeek.Entry,scale:Double,height:CGFloat,categories:[ActivityCategory],dense:Bool)->some View {
        let caption=entry.date.formatted(.dateTime.locale(state.locale).day().month(.abbreviated))+" · "+(entry.day == nil ? state.text("activityMissingDay"):time(entry.active))
        return Button {
            withAnimation(reduceMotion ? nil:.focuselle(0.15)) {selectedAppDay=selectedAppDay==entry.date ? nil:entry.date}
        } label:{
            VStack(spacing:6) {
                GeometryReader { geo in
                    let width=min(30,max(12,geo.size.width*0.65))
                    Group {
                        if let day=entry.day {
                            if entry.active>0 {
                                VStack(spacing:0) {
                                    ForEach(categories.reversed(),id:\.self) { category in
                                        let seconds=categoryTotal(category,in:day)
                                        if seconds>0 {
                                            Rectangle().fill(categoryInk(category)).frame(height:height*seconds/scale)
                                        }
                                    }
                                }.clipShape(RoundedRectangle(cornerRadius:5))
                            } else {Capsule().fill(palette.chartTone(0.35)).frame(height:2)}
                        } else {
                            RoundedRectangle(cornerRadius:3).strokeBorder(palette.secondary.opacity(0.55),style:StrokeStyle(lineWidth:1,dash:[2,2]))
                                .frame(height:8)
                        }
                    }.frame(width:width).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
                }.frame(height:height)
                Text(dense ? entry.date.formatted(.dateTime.locale(state.locale).day()):entry.date.formatted(.dateTime.locale(state.locale).weekday(.abbreviated)))
                    .font(.caption).lineLimit(1).foregroundStyle(selectedAppDay==entry.date ? palette.ink:palette.secondary)
            }.frame(maxWidth:.infinity)
                .background(selectedAppDay==entry.date ? palette.selected:.clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(caption).accessibilityLabel(caption)
            .accessibilityAddTraits(selectedAppDay==entry.date ? .isSelected:[])
            .accessibilityIdentifier("progress.apps.day."+LocalDay.string(entry.date))
    }

    private func summaryCard(_ day: ActivityDay, total: Double) -> some View {
        card {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(state.text("activityAppTime")).font(.headline)
                    Spacer()
                    Image(systemName:"info.circle").foregroundStyle(palette.secondary)
                        .help(state.language=="ru" ? "Оценка по активному окну; паузы, простой и пропуски не входят." : "Frontmost window estimate; pauses, idle time and gaps are excluded.")
                }
                Text(state.actualActivityTime(total)).font(.system(size:32,weight:.semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                let categories=ActivityCategory.allCases.filter{categoryTotal($0,in:day)>0}
                if total>0 && !categories.isEmpty {
                    GeometryReader {proxy in
                        HStack(spacing:0) {
                            ForEach(categories,id:\.self) {category in
                                Button {selectCategory(category)} label:{
                                    Rectangle().fill(categoryInk(category)).opacity(selectedCategory==nil || selectedCategory==category ? 1:0.35)
                                }.buttonStyle(.plain)
                                    .frame(width:proxy.size.width*categoryTotal(category,in:day)/total)
                                    .accessibilityLabel(state.text(category.textKey))
                            }
                        }.clipShape(RoundedRectangle(cornerRadius:6))
                    }.frame(height:22)
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:130),alignment:.leading)],alignment:.leading,spacing:12) {
                        ForEach(categories,id:\.self) {category in
                            Button {selectCategory(category)} label:{
                            VStack(alignment:.leading,spacing:5) {
                                HStack(spacing:6) {
                                    Circle().fill(categoryInk(category)).frame(width:9,height:9)
                                    Text(state.text(category.textKey)).font(.caption).foregroundStyle(palette.secondary)
                                }
                                Text(time(categoryTotal(category,in:day))).font(.system(size:17,weight:.medium)).monospacedDigit()
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(6)
                            .background(selectedCategory==category ? palette.elevated:.clear,in:RoundedRectangle(cornerRadius:8))
                            }.buttonStyle(.plain).accessibilityAddTraits(selectedCategory==category ? .isSelected:[])
                        }
                    }
                    if let category=selectedCategory, categories.contains(category) {categoryDetail(category,day:day)}
                }
                Divider().overlay(palette.border)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { secondaryMetrics(day) }
                    VStack(alignment: .leading, spacing: 8) { secondaryMetrics(day) }
                }.font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }
    private func selectCategory(_ category:ActivityCategory){
        withAnimation(reduceMotion ? nil : .focuselle(0.15)){selectedCategory=selectedCategory==category ? nil:category}
    }
    private func categoryDetail(_ category:ActivityCategory,day:ActivityDay)->some View {
        let apps=day.applications.filter{tracker.category(for:$0.key)==category}.sorted{$0.value>$1.value}
        return VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(state.text(category.textKey)).font(.callout.weight(.semibold))
                Spacer()
                Button {selectedCategory=nil} label:{Image(systemName:"xmark").frame(width:24,height:24)}
                    .buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(state.language=="ru" ? "Все приложения":"All apps")
            }
            HStack {
                Text(time(apps.reduce(0){$0+$1.value})).font(.system(size:20,weight:.semibold)).monospacedDigit()
                Spacer()
                Text(state.language=="ru" ? "Приложений: \(apps.count)":"Apps: \(apps.count)").font(.caption).foregroundStyle(palette.secondary)
            }

        }.padding(10).background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
         .accessibilityIdentifier("progress.apps.categoryDetail")
    }
    @ViewBuilder private func secondaryMetrics(_ day: ActivityDay) -> some View {
        Text(state.text("activityIdle") + " · " + time(day.idle))
        Text(state.text("activitySwitches") + " · \(day.switches)")
        if day.unknown > 0 { Text(state.text("activityUnknown") + " · " + time(day.unknown)) }
    }
    private func appsCard(_ day: ActivityDay, total: Double) -> some View {
        let allRows = day.applications.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        let edit = tracker.lastCategoryEdit.flatMap { tracker.canUndoCategory($0, workspace: state.proWorkspaceGeneration) ? $0 : nil }
        // Keep Undo at the same position if the app leaves the current filter.
        let rows = allRows.filter { selectedCategory == nil || tracker.category(for: $0.key) == selectedCategory || $0.key == edit?.id }
        return card {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(state.text("activityAppsTitle")).font(.system(size: 18, weight: .semibold, design: .rounded))
                    Spacer()
                    if let category=selectedCategory {
                        Button {selectCategory(category)} label:{
                            Label(state.text(category.textKey),systemImage:"xmark").font(.caption)
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:26,compact:true))
                    } else {Text("\(rows.count)").font(.system(size:12)).foregroundStyle(palette.secondary)}
                }
                if rows.isEmpty && selectedCategory != nil {
                    Text(state.language == "ru" ? "В этой категории больше нет приложений." : "No apps left in this category.")
                        .font(.callout).foregroundStyle(palette.secondary)
                } else if rows.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "app.dashed").font(.system(size: 28)).foregroundStyle(.secondary)
                        Text(state.text("activityNoAppsTitle")).font(.system(size: 15, weight: .medium))
                        Text(state.text(tracker.enabled ? "activityNoAppsEnabled" : "activityNoAppsPaused"))
                            .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 14)
                } else {
                    ForEach(rows, id: \.key) { row in
                        if selectedCategory == nil || tracker.category(for: row.key) == selectedCategory {
                            appRow(row, total: total)
                        }
                        if let edit, edit.id == row.key { categoryUndo(edit) }
                        if row.key != rows.last?.key { Divider().overlay(palette.border) }
                    }
                }
            }
        }
    }
    private func changeCategory(_ category: ActivityCategory, for id: String) {
        withAnimation(reduceMotion ? nil : .focuselle(0.16)) {
            _ = tracker.editCategory(category, for: id, workspace: state.proWorkspaceGeneration)
        }
    }

    private func categoryUndo(_ edit: ActivityTracker.CategoryEdit) -> some View {
        let name = Self.name(edit.id)
        let category = state.text(tracker.category(for: edit.id).textKey)
        let prefix = tracker.ledger.categories[edit.id] == nil ? state.text("activityAutomaticPrefix") : ""
        let undo = state.language == "ru" ? "Отменить" : "Undo"
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.callout.weight(.medium)).lineLimit(2)
                Text(prefix + category).font(.caption).foregroundStyle(palette.secondary)
            }
            Spacer(minLength: 0)
            Button(undo) {
                withAnimation(reduceMotion ? nil : .focuselle(0.16)) {
                    _ = tracker.undoCategory(edit, workspace: state.proWorkspaceGeneration)
                }
            }
            .buttonStyle(WorkspaceActionStyle(palette: palette, minimumHeight: 30, compact: true))
            .accessibilityLabel((state.language == "ru" ? "Отменить смену категории для " : "Undo category change for ") + name)
            .accessibilityIdentifier("activity.category.undo")
        }
        .padding(10).background(palette.elevated, in: RoundedRectangle(cornerRadius: 10))
        .transition(.opacity)
    }

    private func appRow(_ row: (key: String, value: Double), total: Double) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let url = Self.applicationURL(row.key) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 32, height: 32)
                } else { Image(systemName: "app").font(.system(size: 26)).frame(width: 32) }
                Text(Self.name(row.key)).font(.system(size: 15, weight: .medium)).lineLimit(1)
                Spacer(minLength: 8)
                VStack(alignment:.trailing,spacing:3) {
                    Text(time(row.value)).font(.system(size:14,weight:.semibold)).monospacedDigit().lineLimit(1)
                    if total>0 {Text((row.value/total).formatted(.percent.precision(.fractionLength(0)).locale(state.locale)))
                        .font(.caption).monospacedDigit().foregroundStyle(palette.secondary)}
                }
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
                    Button(state.text("activityAutomaticCategory")) { changeCategory(.unknown, for: row.key) }
                    Divider()
                    ForEach(ActivityCategory.allCases.filter { $0 != .unknown }, id: \.self) { category in
                        Button { changeCategory(category, for: row.key) } label: {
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
                    .disabled(tracker.error)
                    .accessibilityIdentifier("activity.category." + row.key)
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
                    Capsule().fill(categoryInk(tracker.category(for:row.key))).frame(width: geometry.size.width * row.value / max(1, total))
                }
            }.frame(height: 7).padding(.leading, 44)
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
            WorkspaceModalHeader(title:state.text("activityNotificationsTitle"),closeLabel:state.text("cancel"),palette:palette,close:{settingsOpen=false})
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
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).controlSize(.large).disabled(tracker.notificationPermission == "requesting")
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
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            sheetDone { settingsOpen = false }
        }.padding(20).frame(minWidth:300,idealWidth:480,maxWidth:480,minHeight:320,idealHeight:540,maxHeight:540).background(palette.panel).controlSize(.regular)
            .onAppear { tracker.checkNotificationPermission() }
    }
    private var dataSheet: some View {
        VStack(alignment: .leading, spacing: 20) {
            WorkspaceModalHeader(title:state.text("activityDataTitle"),closeLabel:state.text("cancel"),palette:palette,close:{dataOpen=false})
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
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            sheetDone { dataOpen = false }
        }.padding(20).frame(minWidth:300,idealWidth:480,maxWidth:480,minHeight:300,idealHeight:520,maxHeight:520).background(palette.panel).controlSize(.regular)
    }
    private func sheetDone(_ action: @escaping () -> Void) -> some View {
        HStack { Spacer(); Button(state.text("activityDone"), action: action).buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).controlSize(.large).keyboardShortcut(.defaultAction) }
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
    private func categoryInk(_ category:ActivityCategory)->Color {
        palette.activitySeries(category)
    }
    private func categoryTotal(_ category: ActivityCategory, in day: ActivityDay) -> Double {
        day.applications.filter { tracker.category(for: $0.key) == category }.values.reduce(0, +)
    }
    static func name(_ id: String) -> String {
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName { return name }
        if let url=applicationURL(id) {
            return FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:"")
        }
        // Historical and uninstalled apps still need a legible display name.
        if id.caseInsensitiveCompare("com.adobe.PremierePro") == .orderedSame {return "Adobe Premiere Pro"}
        let component=id.split(separator:".").last.map(String.init) ?? id
        return component.replacingOccurrences(of:"([a-z0-9])([A-Z])",with:"$1 $2",options:.regularExpression)
            .replacingOccurrences(of:"-",with:" ")
    }
    static func applicationURL(_ id: String) -> URL? {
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
            panel.contentView = NSHostingView(rootView: ActivityLimitShieldHost(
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

private struct ActivityLimitShieldHost: View {
    @ObservedObject var state: AppState
    @ObservedObject var tracker: ActivityTracker
    let appName: String?
    let bundleID: String
    let openFocuselle: () -> Void

    var body: some View {
        ActivityLimitShieldView(state: state, tracker: tracker, appName: appName, bundleID: bundleID, openFocuselle: openFocuselle)
            .preferredColorScheme(state.resolvedColorScheme)
            .environment(\.colorScheme, state.resolvedColorScheme)
    }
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
                            let decision=tracker.restrictionState(for:bundleID,at:.now)
                            Text(decision.until != nil ? (ru ? "Окно закрыто по расписанию. Защита снимется в конце занятия.":"This window is covered by the calendar until the activity ends.") :
                                (ru ? "Окно закрыто на время фокуса. На паузе защита снимается.":"This window is covered during focus. Pause to lift protection."))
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
    @FocuselleDismiss private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorkspaceModalHeader(title:state.text("activityConsentTitle"),closeLabel:state.text("cancel"),palette:palette,close:dismiss)
            Text(state.text("activityAlwaysDetail")).font(.body)
            Text(state.text("activityConsentPrivacy")).font(.callout).foregroundStyle(.secondary)
            HStack {
                Button(state.text("cancel")) { dismiss() }.buttonStyle(WorkspaceActionStyle(palette:palette)).keyboardShortcut(.cancelAction)
                Spacer()
                Button(state.text("activityAccept")) {
                    tracker.setTrackingEnabled(true)
                    dismiss()
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).disabled(tracker.error)
            }
        }.padding(20).frame(minWidth:300,idealWidth:440,maxWidth:440)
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
                if decision.reason == .proProfile && (decision.until != nil || tracker.strictProfileRunning) {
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
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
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
                        ThemeProgressBar(value:Double(min(used,limit)),total:Double(limit),palette:palette)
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
            .focuselleSheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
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
    @Environment(\.colorScheme) private var scheme
    private var palette:FocusPalette {FocusPalette(phase:.focus,dark:scheme == .dark,style:state.visualStyle)}
    @ActivityViewState<Bool> private var budgetEnabled = true
    @ActivityViewState<Int> private var minutes = 30
    @ActivityViewState<Bool> private var scheduleEnabled = false
    @ActivityViewState<Date> private var start = Date()
    @ActivityViewState<Date> private var end = Date()
    private func minute(_ date: Date) -> Int { Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorkspaceModalHeader(title:ActivityView.name(bundleID),closeLabel:state.text("cancel"),palette:palette,close:onDone)
            Text(state.text("restrictionsExplain")).font(.callout).foregroundStyle(.secondary)
            Toggle(state.text("activityDailyLimit"), isOn: $budgetEnabled)
            if budgetEnabled {
                HStack {
                    TextField(state.text("minutes"), value: $minutes, format: .number.grouping(.never))
                        .proField(palette).frame(width: 80)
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
                Button(state.text("cancel"), action: onDone).buttonStyle(WorkspaceActionStyle(palette:palette)).keyboardShortcut(.cancelAction)
                Button(state.text("saveTask")) {
                    tracker.setRestriction(minutes: budgetEnabled ? minutes : nil,
                                           window: scheduleEnabled ? AppAllowedWindow(startMinute: minute(start), endMinute: minute(end)) : nil, for: bundleID)
                    onDone()
                }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true)).keyboardShortcut(.defaultAction)
                    .disabled((budgetEnabled && !(1...1440).contains(minutes)) || (scheduleEnabled && minute(start) == minute(end)))
            }
        }.padding(20).frame(minWidth:300,idealWidth:440,maxWidth:440)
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

/// One discoverable entry point on both Focus and Progress. Classification
/// is always available; paid blocking stays an explicit, separate action.
struct DistractionSetupButton: View {
    @ObservedObject var state:AppState
    @ObservedObject var tracker:ActivityTracker
    let palette:FocusPalette
    @ActivityViewState private var showing=false
    private var count:Int {tracker.ledger.categories.filter{$0.value == .distracting && !tracker.ledger.excluded.contains($0.key)}.count}
    private func t(_ ru:String,_ en:String)->String{state.language=="ru" ? ru:en}
    var body:some View {
        Button {showing=true} label:{
            HStack(spacing:10) {
                Image(systemName:"bell.slash").font(.system(size:16,weight:.medium))
                Text(t("Отвлекающие приложения","Distracting apps")).font(.system(size:14,weight:.medium)).lineLimit(2)
                Spacer(minLength:4)
                Text(String(count)).font(.caption.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal,7).padding(.vertical,4).background(palette.ink.opacity(0.09),in:Capsule())
                Image(systemName:"slider.horizontal.3").font(.system(size:15,weight:.medium))
                    .foregroundStyle(palette.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,12).padding(.vertical,10)
            .background(palette.elevated,in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette:palette))
         .help(t("Выбрать и настроить отвлекающие приложения","Choose and configure distracting apps"))
         .accessibilityLabel(t("Настроить отвлечения","Configure distractions"))
         .accessibilityValue(String(count))
         .accessibilityIdentifier("activity.distractions.open")
         .focuselleSheet(isPresented:$showing) {
             DistractionSetupSheet(state:state,tracker:tracker,palette:palette)
         }
    }
}

struct DistractionSetupSheet:View {
    @ObservedObject var state:AppState
    @ObservedObject var tracker:ActivityTracker
    let palette:FocusPalette
    /// Only deterministic fixture names in isolated test previews.
    var fixtureApps:[String]? = nil
    @FocuselleDismiss private var dismiss
    @ActivityViewState private var search=""
    @ActivityViewState private var known:[String]=[]
    @ActivityViewState private var names:[String:String]=[:]
    @ActivityViewState private var selecting=false
    @ActivityViewState private var selectingOwner:UUID?
    @ActivityViewState private var chosenMode:ProProtectionMode = .work
    @ActivityViewState private var notice=""
    @ActivityViewState private var blockConfirm=false
    @ActivityViewState private var trackingConsent=false
    @ActivityViewState private var pendingProtection:ProtectionChoice?
    private struct ProtectionChoice {
        let workspace:UUID
        let mode:ProProtectionMode
        let apps:Set<String>
    }
    private func t(_ ru:String,_ en:String)->String {state.language=="ru" ? ru:en}
    private var marked:Set<String> {
        Set(tracker.ledger.categories.filter{$0.value == .distracting}.keys.filter(eligible))
    }
    private func eligible(_ id:String)->Bool {
        ProProtectionPolicy.bundleIdentifier(id) != nil &&
        !ActivityTracker.protectedAppIDs.contains(where:{$0.caseInsensitiveCompare(id) == .orderedSame}) &&
        !tracker.ledger.excluded.contains(id)
    }
    private func title(_ id:String)->String {
        let name=names[id] ?? ActivityView.name(id)
        return name==id ? (id.split(separator:".").last.map(String.init) ?? id):name
    }
    private func sorted(_ ids:Set<String>)->[String] {
        ids.filter{search.isEmpty || title($0).localizedCaseInsensitiveContains(search)}
            .sorted{title($0).localizedStandardCompare(title($1)) == .orderedAscending}
    }
    private var available:[String] {sorted(Set(known).subtracting(marked))}
    private var chosenProfile:ProProtectionProfile? {tracker.proProtectionSettings?[chosenMode]}
    private var newApps:Set<String>{marked.subtracting(chosenProfile?.applications ?? [])}
    private var canConfigure:Bool {
        state.hasPro && tracker.proProtectionEntitled && !tracker.strictProfileRunning &&
        !state.hasOpenInterval && state.day.active == nil && chosenProfile != nil &&
        !marked.isEmpty && (chosenProfile?.applications.union(marked).count ?? 51)<=50
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text(t("Отвлекающие приложения","Distracting apps")).font(.system(size:23,weight:.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {dismiss()} label:{Image(systemName:"xmark").font(.system(size:13,weight:.medium)).frame(width:30,height:30)}
                    .buttonStyle(.plain).accessibilityLabel(t("Закрыть","Close"))
            }
            Text(t("Отметь то, что отвлекает именно тебя. Эти приложения будут отдельно видны в статистике. Сама отметка не блокирует приложение.",
                   "Mark apps that distract you. They will be separated in your reports. Marking alone does not block an app."))
                .font(.callout).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:8) {
                Image(systemName:"magnifyingglass").foregroundStyle(palette.secondary)
                TextField(t("Найти приложение","Search apps"),text:$search).textFieldStyle(.plain)
                if !search.isEmpty {Button {search=""} label:{Image(systemName:"xmark.circle.fill").foregroundStyle(palette.secondary)}.buttonStyle(.plain)}
            }.padding(10).background(palette.elevated,in:RoundedRectangle(cornerRadius:10))
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) {
                    let chosen=sorted(marked)
                    if !chosen.isEmpty {
                        Text(t("Отмечено · ","Marked · ")+String(chosen.count)).font(.caption.weight(.semibold)).foregroundStyle(palette.secondary)
                        ForEach(chosen,id:\.self) {id in row(id,selected:true).id("marked-"+id)}
                    }
                    if !available.isEmpty {
                        Text(t("Другие приложения","Other apps")).font(.caption.weight(.semibold)).foregroundStyle(palette.secondary)
                        ForEach(available,id:\.self) {id in row(id,selected:false).id("available-"+id)}
                    }
                    if chosen.isEmpty && available.isEmpty {
                        Text(search.isEmpty ? t("Нет приложений в списке. Выбери приложение на Mac.","No apps in the list. Choose an app on your Mac.") : t("Ничего не найдено.","No apps found."))
                            .font(.callout).foregroundStyle(palette.secondary)
                    }
                    Button {
                        selectingOwner=state.proWorkspaceGeneration;selecting=true
                    } label:{Label(t("Выбрать другое приложение…","Choose another app…"),systemImage:"folder")}
                        .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32,compact:true))
                }.padding(.vertical,3)
            }.frame(minHeight:160,maxHeight:240).scrollBounceBehavior(.basedOnSize)
            if state.hasPro && tracker.proProtectionEntitled {
                Divider()
                HStack {Text(t("Блокировка во время фокуса","Block during focus")).font(.headline);ProBadge(palette:palette)}
                Text(t("Выбери профиль для таймера. Отмеченные приложения добавятся к его правилам. На перерыве действуют только отдельные лимиты и правила календаря.",
                       "Choose a timer profile. Marked apps join its rules. Separate limits and calendar rules still apply during breaks."))
                    .font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal:false,vertical:true)
                ProSegments(title:t("Профиль","Profile"),selection:$chosenMode,options:ProProtectionMode.allCases.map{($0,modeTitle($0))},palette:palette)
                if !tracker.enabled {
                    HStack(alignment:.center,spacing:10) {
                        Text(t("Защита заработает после включения учёта.","Protection requires app tracking.")).font(.caption).foregroundStyle(palette.secondary)
                        Spacer(minLength:0)
                        Button(t("Включить учёт","Enable tracking")){trackingConsent=true}
                            .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                            .disabled(tracker.error)
                    }
                }
                if state.hasOpenInterval || state.day.active != nil {Text(t("Заверши текущий таймер или занятие, чтобы изменить защиту следующего фокуса.","Finish the current timer or activity to change protection for the next focus.")).font(.caption).foregroundStyle(palette.secondary)}
                let already=chosenProfile?.runsOnTimer==true && newApps.isEmpty && tracker.proProtectionSettings?.timerMode==chosenMode
                Button(already ? t("Защита настроена","Protection configured"):
                       (tracker.enabled ? t("Включить защиту профиля","Enable profile protection"):t("Сохранить правила защиты","Save protection rules"))) {
                        pendingProtection = .init(workspace:state.proWorkspaceGeneration,mode:chosenMode,apps:marked)
                        blockConfirm=true
                    }
                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:34))
                    .disabled(!canConfigure || already)
                    .accessibilityIdentifier("activity.distractions.protect")
                Button(t("Изменить или удалить правила защиты","Edit or remove protection rules")) {
                    let owner=state.proWorkspaceGeneration
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(for:.milliseconds(180))
                        guard state.hasPro,state.proWorkspaceGeneration==owner else{return}
                        state.openProtection()
                    }
                }.buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
            }
            if !notice.isEmpty {Text(notice).font(.caption).foregroundStyle(palette.secondary)}
            HStack {
                Text(t("Изменения сохраняются на этом Mac.","Changes are saved on this Mac.")).font(.caption).foregroundStyle(palette.secondary)
                Spacer()
                Button(t("Готово","Done")){dismiss()}.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:34,compact:true))
                    .keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:510).background(palette.background).foregroundStyle(palette.ink)
         .task {
             chosenMode=tracker.proProtectionSettings?.timerMode ?? .work
             let observed=Set(tracker.ledger.days.values.flatMap{$0.applications.keys}).union(tracker.ledger.categories.keys)
             let running=fixtureApps ?? NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular}.compactMap(\.bundleIdentifier)
             let folders=[URL(fileURLWithPath:"/Applications"),URL(fileURLWithPath:"/System/Applications"),
                          FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
             // Only top-level app bundle identifiers, no documents or contents.
             let installed:[String]=fixtureApps == nil ? folders.flatMap { folder in
                 ((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? [])
                    .filter{$0.pathExtension.lowercased()=="app"}.compactMap{Bundle(url:$0)?.bundleIdentifier}
             }: []
             known=observed.union(running).union(installed).filter(eligible).sorted()
             names=Dictionary(uniqueKeysWithValues:known.map{($0,ActivityView.name($0))})
         }
         .onChange(of:state.proWorkspaceGeneration){_,_ in dismiss()}
         .fileImporter(isPresented:$selecting,allowedContentTypes:[.applicationBundle]){result in
             guard selectingOwner==state.proWorkspaceGeneration,case .success(let url)=result else{return}
             let scope=url.startAccessingSecurityScopedResource()
             defer{if scope{url.stopAccessingSecurityScopedResource()}}
             if let id=Bundle(url:url)?.bundleIdentifier,eligible(id) {
                 if !known.contains(id){known.append(id);names[id]=ActivityView.name(id)}
                 tracker.setCategory(.distracting,for:id);search="";notice=""
             } else {notice=t("Это приложение нельзя выбрать: системное или исключено из учёта.","This app cannot be selected: protected or excluded from tracking.")}
         }
         .focuselleSheet(isPresented:$trackingConsent,confirmOnBackdrop:false) {ActivityConsentPrompt(state:state,tracker:tracker)}
         .confirmationDialog(t("Сохранить правила следующего фокуса?","Save rules for the next focus?"),isPresented:$blockConfirm,titleVisibility:.visible) {
             Button(t("Сохранить правила","Save rules")) {enableProtection()}
             Button(t("Отмена","Cancel"),role:.cancel){pendingProtection=nil}
         } message:{Text(t("Приложения добавятся в выбранный профиль. Если он связан с календарём, там они тоже будут ограничены.",
                         "Apps will be added to the selected profile. If it also runs on a schedule, the apps will be restricted there too."))}
         .accessibilityIdentifier("activity.distractions.sheet")
    }
    private func modeTitle(_ mode:ProProtectionMode)->String {
        switch mode {case .work:return t("Работа","Work");case .study:return t("Учёба","Study");case .rest:return t("Отдых","Rest")}
    }
    private func row(_ id:String,selected:Bool)->some View {
        Button {
            guard eligible(id) else{return}
            withAnimation(.focuselle(0.15)) {tracker.setCategory(selected ? .unknown:.distracting,for:id)}
        } label:{
            HStack(spacing:10) {
                if let url=ActivityView.applicationURL(id) {Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:24,height:24)}
                else {Image(systemName:"app").frame(width:24,height:24).foregroundStyle(palette.secondary)}
                Text(title(id)).font(.system(size:14,weight:.medium)).lineLimit(1)
                Spacer()
                ZStack {
                    Circle().strokeBorder(selected ? palette.accent:palette.secondary,lineWidth:1.3)
                    if selected {
                        Circle().fill(palette.accent)
                        Image(systemName:"checkmark").font(.system(size:10,weight:.bold)).foregroundStyle(palette.buttonInk)
                    }
                }.frame(width:18,height:18).id(selected)
            }.padding(.vertical,5).padding(.horizontal,8).frame(minHeight:34).contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette:palette))
         .accessibilityAddTraits(selected ? .isSelected:[])
         .accessibilityIdentifier("activity.distractions.app."+id)
    }
    private func enableProtection() {
        guard let choice=pendingProtection else{return}
        pendingProtection=nil
        let saved=state.enableMarkedDistractionProtection(apps:choice.apps,mode:choice.mode,workspace:choice.workspace)
        notice=saved ? (tracker.enabled ? t("Правила сохранены. Защита действует при запуске фокуса с этим профилем.","Rules saved. Protection applies when focus starts with this profile.") :
            t("Правила сохранены. Включи учёт, чтобы защита заработала.","Rules saved. Enable tracking for protection to work.")):
            t("Данные изменились. Проверь аккаунт, список приложений и завершение фокуса.","Data changed. Check your account, app list, and whether focus has ended.")
    }
}

/// Revalidate the confirmation against the current account and current local
/// labels. Never enable tracking, clear rules or enable strict mode implicitly.
@MainActor extension AppState {
    @discardableResult
    func enableMarkedDistractionProtection(apps:Set<String>,mode:ProProtectionMode,workspace:UUID)->Bool {
        let tracker=activity
        guard hasPro,workspace==proWorkspaceGeneration,!hasOpenInterval,day.active==nil,
              tracker.proProtectionEntitled,!tracker.strictProfileRunning,
              let settings=tracker.proProtectionSettings,!apps.isEmpty else{return false}
        let current=Set(tracker.ledger.categories.filter{$0.value == .distracting}.keys.filter{ id in
            ProProtectionPolicy.bundleIdentifier(id) != nil &&
            !ActivityTracker.protectedAppIDs.contains(where:{protected in protected.caseInsensitiveCompare(id) == .orderedSame}) &&
            !tracker.ledger.excluded.contains(id)
        })
        guard apps==current,settings[mode].applications.union(apps).count<=50 else{return false}
        return tracker.updateProProtection(accountID:settings.accountID){value in
            var profile=value[mode]
            profile.applications.formUnion(apps)
            profile.enabled=true
            profile.timerEnabled=true
            value[mode]=profile
            value.timerMode=mode
        }
    }
}
