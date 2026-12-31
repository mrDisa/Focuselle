import AppKit
import SwiftUI

@main @MainActor struct FunctionalUXTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let suite="focuselle.functionalUX."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let output=root.appendingPathComponent(".build/functional-ux")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        defer {defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:dir)}
        let tracker=ActivityTracker(defaults:defaults,url:dir.appendingPathComponent("apps.json"),
            source:{ActivitySample(date:Date(),uptime:0,status:"unknown",bundleID:nil)},systemEvents:false)
        let state=AppState(defaults:defaults,storageURL:dir.appendingPathComponent("guest.sqlite"),
            resourceBundle:Bundle(url:root.appendingPathComponent(".build/Focuselle.app"))!,
            accountConfiguration:nil,supabaseProject:nil,accountSessionStore:MemoryAccountSessionStore(),activityTracker:tracker)
        state.closeOnboarding();state.language="ru";state.soundEnabled=false
        let item=Pastime(id:"fixture-manual-read",category:"learn",minutes:25,energy:1,resource:"book",name:"Чтение")
        let day=Calendar.current.date(byAdding:.day,value:-1,to:Date())!
        let plan=ActivityPlan(item:item,day:LocalDay.string(day),startMinute:10*60)
        var book=state.day;book.own=[item];book.activityPlans=[plan]
        precondition(state.commitCalendarEdit(book,workspace:state.proWorkspaceGeneration))
        // Show a real native manual log editor using isolated data.
        let parentWindow:NSWindow
        let manualWindow:NSWindow
        if ProcessInfo.processInfo.environment["FOCUSELLE_DIRECT_EDITOR"] == "1" {
            // Hosts with no sheet presentation service can still exercise the actual controls.
            let host=NSHostingView(rootView:PlanLogEditor(state:state,plan:plan).environment(\.colorScheme,.dark))
            parentWindow=window(host,dark:true,size:host.fittingSize)
            manualWindow=parentWindow
            print("LIMIT direct editor host, no sheet presentation")
        } else {
            let parent=NSHostingView(rootView:ManualLogFixture(state:state,plan:plan).environment(\.colorScheme,.dark))
            parentWindow=window(parent,dark:true,size:NSSize(width:440,height:430))
            for _ in 0..<40 where parentWindow.attachedSheet==nil {
                try await Task.sleep(for:.milliseconds(50))
            }
            guard let sheet=parentWindow.attachedSheet else { fatalError("Manual editor sheet did not attach") }
            manualWindow=sheet
        }
        guard let manual=manualWindow.contentView else { fatalError("Missing editor content") }
        try await Task.sleep(for:.milliseconds(350))
        try capture(manual,output.appendingPathComponent("manual-before.png"))
        let first=CommandLine.arguments.dropFirst().first.flatMap(Double.init) ?? 190
        PlanNavigationTests.click(manualWindow,at:NSPoint(x:73,y:manual.bounds.height-first))
        try await Task.sleep(for:.milliseconds(350))
        try capture(manual,output.appendingPathComponent("manual-selected.png"))
        PlanNavigationTests.click(manualWindow,at:NSPoint(x:335,y:38))
        try await Task.sleep(for:.milliseconds(450))
        precondition(state.day.history.first(where:{$0.planID==plan.id})?.loggedMinutes==30,
                     "Quick 30-minute choice must create the exact manual record")
        parentWindow.orderOut(nil)
        // Smoke-render the ordinary (Free/guest) focus, today and settings
        // screens with the user-facing entry point. No app tracking starts.
        for dark in [false,true] {
            for screen in [Screen.home,.focus,.activity] {
                state.screen=screen;state.progressSection = .apps
                let h=NSHostingView(rootView:WorkspaceView(state:state).environment(\.colorScheme,dark ? .dark:.light)
                    .frame(width:900,height:850))
                let w=window(h,dark:dark,size:NSSize(width:900,height:850))
                try await Task.sleep(for:.milliseconds(500))
                try capture(h,output.appendingPathComponent(screen.rawValue+"-"+(dark ? "dark":"light")+".png"))
                w.orderOut(nil)
            }
            let h=NSHostingView(rootView:ActivityTrackingSettings(state:state,tracker:tracker)
                .environment(\.colorScheme,dark ? .dark:.light).padding(18).frame(width:500))
            let w=window(h,dark:dark,size:NSSize(width:500,height:h.fittingSize.height))
            try await Task.sleep(for:.milliseconds(300))
            try capture(h,output.appendingPathComponent("settings-"+(dark ? "dark":"light")+".png"))
            w.orderOut(nil)
        }
        precondition(!state.hasPro && !tracker.enabled)
        print("PASS quick manual log click, ordinary Focus/Today/Apps/Settings rendered in light and dark, no tracking")
    }
    static func window(_ host:NSView,dark:Bool,size:NSSize)->NSWindow {
        let w=NSWindow(contentRect:NSRect(origin:NSPoint(x:-5000,y:-5000),size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false
        w.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
        w.contentView=host;w.orderFront(nil);host.layoutSubtreeIfNeeded()
        return w
    }
    static func capture(_ view:NSView,_ url:URL)throws {
        view.layoutSubtreeIfNeeded()
        guard let image=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{throw CocoaError(.fileWriteUnknown)}
        view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:url)
    }
}

private typealias FunctionalState<Value> = SwiftUI.State<Value>
private struct ManualLogFixture:View {
    @ObservedObject var state:AppState
    let plan:ActivityPlan
    @FunctionalState private var showing=true
    var body:some View {
        Color.clear.frame(width:440,height:430).sheet(isPresented:$showing) {
            PlanLogEditor(state:state,plan:plan)
        }
    }
}
