import AppKit
import SwiftUI
private typealias FixtureState<T> = SwiftUI.State<T>

// Compile the real workspace router without network, storage or user settings.
struct FocusPalette {
    let dark:Bool
    var panel:Color { dark ? .black:.white }
    var border:Color {.gray}
    var ink:Color {dark ? .white:.black}
    var secondary:Color {.gray}
    var accent:Color {ink}
    var accentLabel:Color {ink}
    var elevated:Color {ink.opacity(0.08)}
    var actionShape:RoundedRectangle {RoundedRectangle(cornerRadius:10)}
}
struct WorkspaceRowStyle:ButtonStyle {
    let palette:FocusPalette
    func makeBody(configuration:Configuration)->some View {configuration.label}
}
extension Animation {static func focuselle(_ duration:Double)->Animation {.easeInOut(duration:duration)}}
@MainActor final class AppState:ObservableObject {
    enum Route:Equatable {
        case daySummary,calendarImport,calendarCopy,protection(ProtectionPanelRoute)
        var requiresPro:Bool {
            switch self {case .calendarCopy,.protection:return true;default:return false}
        }
    }
    @Published var workspaceModal:Route?
    @Published var hasPro=true
    @Published var proWorkspaceGeneration=UUID()
    @Published var screen=0
    var language="en"
    let activity=FixtureActivityTracker()
    func text(_ key:String)->String {key}
}
struct ProtectionPanelRoute:Equatable {let workspace:UUID}
struct FixtureProtectionSettings {}
final class FixtureActivityTracker {
    var proProtectionSettings:FixtureProtectionSettings? = .init()
}
struct WorkspaceProtectionPanel:View {
    let state:AppState
    let tracker:FixtureActivityTracker
    let palette:FocusPalette
    let route:ProtectionPanelRoute
    let settings:FixtureProtectionSettings
    let close:()->Void
    var body:some View {EmptyView()}
}
struct TodaySummarySheet:View {let state:AppState;let palette:FocusPalette;let close:()->Void;var body:some View {EmptyView()}}
struct CalendarImportPanel:View {let state:AppState;let palette:FocusPalette;let close:()->Void;var body:some View {EmptyView()}}
struct CalendarCopyPanel:View {let state:AppState;let palette:FocusPalette;let close:()->Void;var body:some View {EmptyView()}}

private struct ChildPanel:View {
    @FocuselleDismiss private var dismiss
    var body:some View {Button("Close child",action:dismiss).frame(width:250,height:140)}
}
private struct ParentPanel:View {
    @FixtureState private var child=false
    var body:some View {
        Button("Open child") {child=true}.frame(width:280,height:180)
            .focuselleSheet(isPresented:$child,width:250,height:180,confirmOnBackdrop:false){ChildPanel()}
    }
}
private struct RouterFixture:View {
    let state:AppState
    @FixtureState private var parent=false
    var body:some View {
        Button("Open parent") {parent=true}.frame(maxWidth:.infinity,maxHeight:.infinity)
            .focuselleSheet(isPresented:$parent,width:300,height:220,confirmOnBackdrop:false){ParentPanel()}
            .workspaceDialogHost(state:state,palette:FocusPalette(dark:true))
    }
}
@main @MainActor struct WorkspaceDialogRouterTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let state=AppState()
        let window=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:780,height:500),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView=NSHostingView(rootView:RouterFixture(state:state).frame(width:780,height:500))
        window.orderFront(nil)
        try await Task.sleep(for:.milliseconds(500))
        try await click(window,NSPoint(x:390,y:250));precondition(WorkspaceDialogProbe.activeCount==1,"parent opens")
        try await click(window,NSPoint(x:390,y:250));precondition(WorkspaceDialogProbe.activeCount==2,"nested child opens")
        try await click(window,NSPoint(x:10,y:250));precondition(WorkspaceDialogProbe.activeCount==1,"scrim closes only top child")
        try await click(window,NSPoint(x:390,y:250));precondition(WorkspaceDialogProbe.activeCount==2,"nested child reopens")
        try await click(window,NSPoint(x:390,y:250));precondition(WorkspaceDialogProbe.activeCount==1,"explicit dismiss closes only child")
        try await click(window,NSPoint(x:10,y:250));precondition(WorkspaceDialogProbe.activeCount==0,"parent scrim closes")
        try await click(window,NSPoint(x:390,y:250));precondition(WorkspaceDialogProbe.activeCount==1,"parent reopens")
        state.proWorkspaceGeneration=UUID()
        try await Task.sleep(for:.milliseconds(420));precondition(WorkspaceDialogProbe.activeCount==0,"account scope change discards overlay stack")
        window.orderOut(nil)
        print("PASS router: nested child close/reopen, outside click, explicit dismiss, account scope invalidation")
    }
    static func click(_ w:NSWindow,_ p:NSPoint) async throws {
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event=NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            w.sendEvent(event)
        }
        try await Task.sleep(for:.milliseconds(440))
    }
}
