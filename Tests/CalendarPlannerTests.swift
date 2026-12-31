import AppKit
import SwiftUI

@main @MainActor struct CalendarPlannerTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let out=root.appendingPathComponent(".build/calendar-preview")
        let suite="focuselle.calendar-fixtures."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:temp) }
        let state=AppState(defaults:defaults,storageURL:temp.appendingPathComponent("guest.sqlite"),
            resourceBundle:Bundle(url:out.appendingPathComponent("Focuselle.app"))!,accountConfiguration:nil,supabaseProject:nil)
        state.finishAccountAuth(initial:true);state.closeOnboarding();state.language="ru"
        let cal=Calendar.current
        let tomorrow=cal.date(byAdding:.day,value:1,to:cal.startOfDay(for:Date()))!
        var calendar=cal;calendar.locale=state.locale
        let dates=PlannerCalendarGeometry.days(tomorrow,mode:.week,calendar:calendar)
        precondition(dates.count==7 && dates.contains{cal.isDate($0,inSameDayAs:tomorrow)})
        let month=PlannerCalendarGeometry.days(tomorrow,mode:.month,calendar:calendar)
        precondition(month.count%7==0 && (28...42).contains(month.count))
        func item(_ id:String,_ name:String,_ mins:Int,_ cat:String="work")->Pastime {
            Pastime(id:id,category:cat,minutes:mins,energy:1,resource:"screen",name:name,detail:nil)
        }
        let work=item("fixture-project","Работа над проектом",90)
        let study=item("fixture-english","Английский",45,"learn")
        let meeting=item("fixture-meeting","Встреча",60,"social")
        let edit=item("fixture-edit","Монтаж ролика",120)
        let walk=item("fixture-walk","Прогулка",45,"move")
        let rest=item("fixture-rest","Отдых",30,"rest")
        let short=item("fixture-short","Разобрать почту и ответить команде",15)
        let long=item("fixture-long","Проверить проект и подготовить материалы",30)
        let items=[work,study,meeting,edit,walk,rest,short,long]
        let localPlan=ActivityPlan(item:work,day:LocalDay.string(tomorrow),startMinute:600)
        let currentWorkspace=state.proWorkspaceGeneration
        precondition(!state.saveCalendarPlan(localPlan,workspace:UUID()),"A retired workspace cannot accept a new draft")
        precondition(state.saveCalendarPlan(localPlan,workspace:currentWorkspace))
        var updated=localPlan;updated.startMinute=720
        precondition(state.saveCalendarPlan(updated,replacing:localPlan,workspace:currentWorkspace))
        precondition(!state.saveCalendarPlan(localPlan,replacing:localPlan,workspace:currentWorkspace))
        precondition(!state.removeCalendarPlan(localPlan,workspace:currentWorkspace))
        precondition(state.day.plans(on:tomorrow)==[updated])
        precondition(!state.removeCalendarPlan(updated,workspace:UUID()))
        precondition(state.removeCalendarPlan(updated,workspace:currentWorkspace))
        let saved=try JSONDecoder().decode(DayBook.self,from:defaults.data(forKey:"dayBook.v1")!)
        precondition(saved.plans(on:tomorrow).isEmpty,"Calendar mutation persisted before reporting success")
        // Real AppState entry points reject a stale account workspace and
        // preserve time history when the custom activity is removed from the shelf.
        let originalBook = state.day
        var shelf = originalBook
        shelf.own = [work]; shelf.activityPlans = [localPlan]
        state.day = shelf
        precondition(!state.setHabitMembership(work.id,enabled:true,workspace:UUID()))
        precondition(state.setHabitMembership(work.id,enabled:true,workspace:currentWorkspace))
        let habitNow = Date()
        let displayedDay = LocalDay.string(habitNow)
        precondition(!state.setTodayHabitMark(work.id,checked:true,displayedDay:displayedDay,workspace:UUID(),now:habitNow))
        precondition(state.setTodayHabitMark(work.id,checked:true,displayedDay:displayedDay,workspace:currentWorkspace,now:habitNow))
        precondition(!state.setShelfPreference(work,favorite:true,workspace:UUID()))
        precondition(state.setShelfPreference(work,favorite:true,workspace:currentWorkspace))
        precondition(!state.link(work,to:nil,replacing:"wrong",workspace:currentWorkspace))
        precondition(!state.link(work,to:nil,replacing:nil,workspace:UUID()))
        precondition(!state.removeShelfItem(work,workspace:UUID()))
        precondition(state.removeShelfItem(work,workspace:currentWorkspace))
        precondition(state.day.plans(on:tomorrow)==[localPlan] && state.day.habitChecks?[work.id]==[displayedDay])
        state.day = originalBook
        var book=state.day;book.own=items;book.dayEndMinutes=23*60
        var plans=[ActivityPlan]()
        for (i,date) in dates.enumerated() {
            let key=LocalDay.string(date)
            plans.append(.init(item:i%2==0 ? work:edit,day:key,startMinute:9*60+(i%2==0 ? 30:0)))
            plans.append(.init(item:i%2==0 ? study:meeting,day:key,startMinute:11*60+30))
            if i%2==0 {plans.append(.init(item:rest,day:key,startMinute:13*60))}
            if i != 5 {plans.append(.init(item:i%2==0 ? edit:work,day:key,startMinute:14*60))}
            plans.append(.init(item:walk,day:key,startMinute:17*60))
        }
        let selected=LocalDay.string(tomorrow)
        for i in plans.indices where plans[i].day<LocalDay.string(Date()) {
            if let date=LocalDay.date(plans[i].day),let start=plans[i].startMinute {
                plans[i].completedAt=date.addingTimeInterval(Double((start+plans[i].item.minutes)*60))
            }
        }
        let visibleDays=Set(dates.map{LocalDay.string($0)})
        for (i,date) in month.enumerated() where !visibleDays.contains(LocalDay.string(date)) && date<Date() && i%3 != 0 {
            let item=i%2==0 ? work:study
            plans.append(.init(item:item,day:LocalDay.string(date),startMinute:540,completedAt:date.addingTimeInterval(Double((540+item.minutes)*60))))
            if i%4==0 {plans.append(.init(item:walk,day:LocalDay.string(date),startMinute:1020,completedAt:date.addingTimeInterval(1065*60)))}
        }
        plans.append(.init(item:study,day:selected,startMinute:nil))
        plans.append(.init(item:short,day:selected,startMinute:8*60+45))
        plans.append(.init(item:long,day:selected,startMinute:13*60+15))
        book.activityPlans=plans
        state.day=book;state.openPlanner();state.plannerDate=tomorrow
        let a=ActivityPlan(item:work,day:selected,startMinute:540)
        let b=ActivityPlan(item:meeting,day:selected,startMinute:570)
        let c=ActivityPlan(item:rest,day:selected,startMinute:660)
        let placements=PlannerCalendarGeometry.placements([a,b,c])
        precondition(placements.count==3 && placements[0].lanes==2 && placements[1].lane != placements[0].lane && placements[2].lanes==1)
        precondition(PlannerCalendarGeometry.destinationMinute(y:64*10+16,hourHeight:64)==615)
        precondition(PlannerCalendarGeometry.destinationMinute(y:64*24,hourHeight:64)==(-1))
        let target=PlannerCalendarGeometry.dragTarget(pointerX:68+2*120+40,translationY:64,originalStart:570,gutter:68,columnWidth:120,dayCount:7,hourHeight:64)
        precondition(target?.dayIndex==2 && target?.minute==630,"Preserve original grab offset; one hour is exactly one hour")
        precondition(PlannerCalendarGeometry.dragTarget(pointerX:67,translationY:0,originalStart:570,gutter:68,columnWidth:120,dayCount:7,hourHeight:64)==nil)
        precondition(PlannerCalendarGeometry.dragTarget(pointerX:68+40,translationY:15,originalStart:570,gutter:68,columnWidth:120,dayCount:7,hourHeight:64)?.minute==585)
        precondition(PlannerCalendarGeometry.dragTarget(pointerX:68+40,translationY:-15,originalStart:570,gutter:68,columnWidth:120,dayCount:7,hourHeight:64)?.minute==555)

        let movable=book.plans(on:tomorrow).first{$0.startMinute != nil}!
        let moved=PlannerCalendarGeometry.moved(movable,in:book,to:tomorrow,minute:19*60,now:Date())
        precondition(moved?.id==movable.id && moved?.item==movable.item)
        let other=book.plans(on:tomorrow).first{ $0.startMinute != nil && $0.id != movable.id }!
        precondition(PlannerCalendarGeometry.moved(movable,in:book,to:tomorrow,minute:other.startMinute!,now:Date())==nil)
        let past=cal.date(byAdding:.day,value:-1,to:Date())!
        precondition(PlannerCalendarGeometry.moved(movable,in:book,to:past,minute:600,now:Date())==nil)
        var stale=movable;stale.item.minutes+=1
        precondition(PlannerCalendarGeometry.moved(stale,in:book,to:tomorrow,minute:1140,now:Date())==nil)
        let noon=cal.date(bySettingHour:12,minute:0,second:0,of:Date())!
        var activeBook=DayBook();activeBook.dayEndMinutes=23*60
        activeBook.active=DayEntry(item:meeting,start:noon,end:noon.addingTimeInterval(3600))
        let blocked=ActivityPlan(item:rest,day:LocalDay.string(noon),startMinute:12*60+30)
        let available=ActivityPlan(item:rest,day:LocalDay.string(noon),startMinute:13*60+15)
        precondition(!PlannerCalendarGeometry.slotAvailable(blocked,in:activeBook,date:noon,now:noon))
        precondition(PlannerCalendarGeometry.slotAvailable(available,in:activeBook,date:noon,now:noon))
        var lateBook=DayBook();lateBook.dayEndMinutes=18*60
        let late=cal.date(bySettingHour:22,minute:49,second:20,of:Date())!
        precondition(PlannerCalendarGeometry.earliestManualMinute(date:late,now:late)==22*60+50)
        precondition(CalendarQuickPlan.make(name:"Утро",selectedID:nil,start:9*60,end:9*60+15,date:late,book:lateBook,items:[],now:late,title:state.title)==nil)
        let remaining=CalendarQuickPlan.make(name:"Вечер",selectedID:nil,start:23*60+45,end:1440,date:late,book:lateBook,items:[],now:late,title:state.title)!
        precondition(!lateBook.canSchedule(remaining.plan) && lateBook.canSchedule(remaining.plan,dayLimit:1440))
        precondition(remaining.book.dayEndMinutes==18*60)
        precondition(CalendarQuickPlan.make(name:"Пересечение",selectedID:nil,start:23*60+50,end:1440,date:late,book:remaining.book,items:[],now:late,title:state.title)==nil)
        precondition(PlannerCalendarGeometry.availableMinute(in:22*60+30..<23*60,gaps:PlannerCalendarGeometry.manualGaps(remaining.book,date:late,now:late))==22*60+50)
        precondition(PlannerCalendarGeometry.availableMinute(in:540..<570,gaps:PlannerCalendarGeometry.manualGaps(remaining.book,date:late,now:late))==nil)
        precondition(CalendarQuickPlan.make(name:"Прошлое",selectedID:nil,start:540,end:555,date:past,book:lateBook,items:[],now:late,title:state.title)==nil)
        precondition(CalendarQuickPlan.formatTyping("1733")=="17:33" && CalendarQuickPlan.formatTyping("173")=="17:3" && CalendarQuickPlan.formatTyping("905")=="09:05")

        let fromQueue=book.plans(on:tomorrow).first{$0.startMinute==nil}!
        var assigned=fromQueue;assigned.startMinute=book.availableStart(on:tomorrow,minutes:fromQueue.item.minutes,after:13*60)!
        precondition(PlannerCalendarGeometry.slotAvailable(assigned,in:book,date:tomorrow,now:Date()))
        var copied=book;precondition(copied.savePlan(assigned))
        precondition(copied.plans(on:tomorrow).count==book.plans(on:tomorrow).count)
        for dark in [false,true] {
            for mode in PlannerCalendarMode.allCases {
                let size=CGSize(width:1120,height:800)
                let view=ActivityPlannerView(state:state,contentHeight:size.height,wide:true,catalogWidth:380,initialMode:mode)
                    .padding(24).background(FocusPalette(phase:.focus,dark:dark).background)
                try await render(view,size:size,dark:dark,to:out.appendingPathComponent("calendar-\(mode.rawValue)-\(dark ? "dark":"light").png"))
            }
            let size=CGSize(width:340,height:650)
            let view=ActivityPlannerView(state:state,contentHeight:size.height,wide:false,catalogWidth:130,initialMode:.day)
                .padding(16).background(FocusPalette(phase:.focus,dark:dark).background)
            try await render(view,size:size,dark:dark,to:out.appendingPathComponent("calendar-compact-\(dark ? "dark":"light").png"))
        }
        let rare=item("rare-study","Английские субтитры",25,"learn")
        let all=state.pastimes+[rare]
        let options=CalendarQuickPlan.suggestions(query:"АНГ",items:all,book:book,date:tomorrow,now:Date(),title:state.title)
        precondition(options.first?.id==study.id && options.contains{$0.id==rare.id})
        let slot=assigned.startMinute!,finish=slot+assigned.item.minutes
        let exact=CalendarQuickPlan.make(name:"  АНГЛИЙСКИЙ ",selectedID:nil,start:slot,end:finish,date:tomorrow,book:book,items:all,now:Date(),title:state.title)!
        precondition(exact.plan.id==fromQueue.id && exact.plan.item.id==study.id && exact.book.own.count==book.own.count)
        precondition(exact.book.plans(on:tomorrow).count==book.plans(on:tomorrow).count)
        let unique="Сверить монтаж с ТЗ"
        let new=CalendarQuickPlan.make(name:unique,selectedID:nil,start:19*60,end:19*60+45,date:tomorrow,book:book,items:all,now:Date(),title:state.title)!
        precondition(new.plan.item.name==unique && new.book.own.count==book.own.count+1 && new.plan.item.minutes==45)
        precondition(CalendarQuickPlan.make(name:unique,selectedID:nil,start:other.startMinute!,end:other.startMinute!+15,date:tomorrow,book:book,items:all,now:Date(),title:state.title)==nil)
        precondition(CalendarQuickPlan.make(name:unique,selectedID:nil,start:700,end:700,date:tomorrow,book:book,items:all,now:Date(),title:state.title)==nil)
        precondition(CalendarQuickPlan.endMinute("00:00")==1440 && CalendarQuickPlan.endMinute("0000")==1440)
        precondition(CalendarQuickPlan.endMinute("24:00")==1440 && CalendarQuickPlan.endMinute("24:30")==nil)
        precondition(CalendarQuickPlan.displayTime(1440)=="00:00" && planMinute("00:00")==0)
        precondition(book.own.count==items.count && book.plans(on:tomorrow).contains(fromQueue))
        for dark in [false,true] {
            let palette=FocusPalette(phase:.focus,dark:dark)
            let editor=CalendarQuickEditor(state:state,date:tomorrow,initialMinute:slot,palette:palette,initialTitle:"анг"){_ in}
            try await render(editor.background(palette.panel),size:CGSize(width:342,height:390),dark:dark,to:out.appendingPathComponent("calendar-quick-\(dark ? "dark":"light").png"))
            let unscheduled=CalendarQuickEditor(state:state,date:tomorrow,initialMinute:0,palette:palette,initialTitle:"Подготовить материалы",untimed:true){_ in}
            try await render(unscheduled.background(palette.panel),size:CGSize(width:342,height:386),dark:dark,to:out.appendingPathComponent("calendar-unscheduled-\(dark ? "dark":"light").png"))
        }
        // A genuine repeat conflict preview using temporary fixture data.
        let firstDate=Calendar.current.date(byAdding:.day,value:5,to:tomorrow)!
        let secondDate=Calendar.current.date(byAdding:.day,value:1,to:firstDate)!
        let repeatItem=item("fixture-repeat","Английский",30,"learn")
        let fixtureBusy=item("fixture-busy","Встреча",45,"work")
        var repeatBook=DayBook();repeatBook.dayEndMinutes=1440
        repeatBook.own=[repeatItem,fixtureBusy]
        repeatBook.activityPlans=[ActivityPlan(item:fixtureBusy,day:LocalDay.string(secondDate),startMinute:10*60)]
        let base=ActivityPlan(item:repeatItem,day:LocalDay.string(firstDate),startMinute:10*60)
        let repeatPreview=CalendarRecurrence.prepare(base:base,expected:nil,cadence:.daily,count:4,limit:1440,book:repeatBook,now:.now)!
        precondition(repeatPreview.preview.added.count==3 && repeatPreview.preview.skipped.count==1)
        for dark in [false,true] {
            let palette=FocusPalette(phase:.focus,dark:dark)
            let preview=CalendarRepeatPreview(state:state,palette:palette,pending:repeatPreview,back:{},apply:{})
                .padding(16).background(palette.panel)
            try await render(preview,size:CGSize(width:342,height:350),dark:dark,to:out.appendingPathComponent("calendar-repeat-\(dark ? "dark":"light").png"))
        }
        let fresh=CalendarQuickPlan.makeUntimed(name:"Проверка без времени",selectedID:nil,duration:25,date:tomorrow,book:book,items:all,now:Date(),title:state.title)!
        precondition(fresh.plan.startMinute==nil && fresh.plan.item.minutes==25 && fresh.book.own.contains(fresh.plan.item))
        let reused=CalendarQuickPlan.makeUntimed(name:study.name!,selectedID:study.id,duration:45,date:tomorrow,book:book,items:all,now:Date(),title:state.title)!
        precondition(reused.plan.id==fromQueue.id && reused.book.plans(on:tomorrow).count==book.plans(on:tomorrow).count)
        precondition(CalendarQuickPlan.makeUntimed(name:"Прошлое",selectedID:nil,duration:25,date:past,book:book,items:all,now:Date(),title:state.title)==nil)
        precondition(!CalendarQuickPlan.canMakeUntimed(name:"Некорректно",selectedID:nil,duration:Int.max,date:tomorrow,book:book,items:all,now:Date(),title:state.title))
        // Launch a real plan through the same AppState entry point as the calendar.
        var liveBook=DayBook()
        liveBook.dayEndMinutes=1440
        let liveItem=item("fixture-active","Чтение",5,"learn")
        liveBook.own=[liveItem]
        let livePlan=ActivityPlan(item:liveItem,day:LocalDay.string(.now),startMinute:nil)
        liveBook.activityPlans=[livePlan]
        state.day=liveBook
        state.screen = .planner
        state.launch(liveItem,from:livePlan)
        precondition(state.screen == .home && state.day.active?.planID==livePlan.id)
        for dark in [false,true] {
            let palette=FocusPalette(phase:.focus,dark:dark)
            let todayView=TodayView(state:state,wide:false,contentHeight:680)
                .padding(16).background(palette.background)
            try await render(todayView,size:CGSize(width:480,height:680),dark:dark,to:out.appendingPathComponent("today-running-\(dark ? "dark":"light").png"))
        }
        precondition(state.day.active?.planID==livePlan.id)
        print("PASS calendar modes, manual today future, elapsed rejection and beyond cutoff, auto time separator, move constraints, duplicate prevention, quick-create exact reuse, frequency matching, new activity, invalid time and overlap, light/dark/compact/quick editor rendering")
    }
    static func render<V:View>(_ content:V,size:CGSize,dark:Bool,to:URL) async throws {
        let host=NSHostingView(rootView:content.environment(\.colorScheme,dark ? .dark:.light).frame(width:size.width,height:size.height))
        let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
        window.contentView=host
        window.setFrameOrigin(NSPoint(x:-10000,y:-10000));host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(380))
        guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw CocoaError(.fileWriteUnknown)}
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:to)
        window.orderOut(nil)
    }
}
