import SwiftUI
private typealias ModalState<T> = SwiftUI.State<T>

/// The scrim is a sibling, not an ancestor gesture. The card consumes its
/// entire rectangle independently of its buttons, including empty padding.
struct WorkspaceModalBackdrop<Content: View>: View {
    let palette: FocusPalette
    let preferredWidth: CGFloat
    let preferredHeight: CGFloat
    let canDismiss: Bool
    var discardPrompt:String? = nil
    var discardTitle:String = "Discard changes?"
    var discardAction:String = "Discard"
    var cancelAction:String = "Cancel"
    let close: () -> Void
    @ModalState private var confirmsDiscard=false
    private func requestClose(){
        if canDismiss { close() }
        else if discardPrompt != nil { confirmsDiscard=true }
    }
    @ViewBuilder let content: () -> Content
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(palette.dark ? 0.60 : 0.36)
                    .contentShape(Rectangle())
                    .onTapGesture(perform:requestClose)
                    .accessibilityHidden(true)
                ZStack {
                    RoundedRectangle(cornerRadius:20)
                        .fill(palette.panel)
                        .contentShape(Rectangle())
                        .onTapGesture {}
                    content()
                }
                .frame(width:max(1,min(preferredWidth,geo.size.width-32)),
                       height:max(1,min(preferredHeight,geo.size.height-32)))
                .background(palette.panel,in:RoundedRectangle(cornerRadius:20))
                .clipShape(RoundedRectangle(cornerRadius:20))
                .overlay(RoundedRectangle(cornerRadius:20).strokeBorder(palette.border,lineWidth:1).allowsHitTesting(false))
                .shadow(color:.black.opacity(0.23),radius:20,y:6)
                .accessibilityElement(children:.contain)
            }
        }
        .onExitCommand(perform:requestClose)
        .alert(discardTitle,isPresented:$confirmsDiscard) {
            Button(cancelAction,role:.cancel) {}
            Button(discardAction,role:.destructive,action:close)
        } message:{Text(discardPrompt ?? "")}
    }
}

/// The same quiet header and close control for all workspace panels.
struct WorkspaceModalHeader: View {
    let title: String
    let closeLabel: String
    let palette: FocusPalette
    let close: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 22, weight: .medium)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.secondary).frame(width: 30, height: 30).contentShape(Rectangle())
            }.buttonStyle(WorkspaceRowStyle(palette: palette)).accessibilityLabel(closeLabel)
        }.foregroundStyle(palette.ink)
    }
}

/// Consistent in-panel search (the same palette, spacing and clear affordance).
struct WorkspaceSearchField: View {
    let title:String
    @Binding var query:String
    let palette:FocusPalette
    var body:some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").font(.system(size:13,weight:.medium)).foregroundStyle(palette.secondary)
            TextField(title,text:$query).textFieldStyle(.plain).font(.system(size:14))
            if !query.isEmpty {
                Button {query=""} label:{Image(systemName:"xmark.circle.fill").foregroundStyle(palette.secondary)}
                    .buttonStyle(.plain).accessibilityLabel(title)
            }
        }.padding(.horizontal,12).frame(minHeight:36)
            .background(palette.elevated,in:palette.actionShape).tint(palette.accent)
    }
}

/// Selection is a full-size row, not a tiny native checkbox.
struct WorkspaceSelectionRow<Content:View>:View {
    let selected:Bool
    let palette:FocusPalette
    let action:()->Void
    @ViewBuilder let content:()->Content
    var body:some View {
        Button(action:action) {
            HStack(spacing:12) {
                content()
                Image(systemName:selected ? "checkmark.circle.fill":"circle")
                    .font(.system(size:20,weight:.regular)).foregroundStyle(selected ? palette.accentLabel : palette.secondary.opacity(0.65))
                    .frame(width:24)
            }.padding(.horizontal,10).frame(minHeight:42).contentShape(Rectangle())
                .background(selected ? palette.elevated:.clear,in:RoundedRectangle(cornerRadius:10))
        }.buttonStyle(WorkspaceRowStyle(palette:palette))
            .accessibilityAddTraits(selected ? .isSelected:[])
    }
}

extension View {
    @MainActor func workspaceModalHost(state:AppState,palette:FocusPalette)->some View {
        WorkspaceModalHost(state:state,palette:palette,content:self)
    }
}

/// Observe route changes independently of the caller's own body updates.
private struct WorkspaceModalHost<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let content: Content
    var body: some View {
        let close={state.workspaceModal=nil}
        return content
            .allowsHitTesting(state.workspaceModal == nil)
            .accessibilityHidden(state.workspaceModal != nil)
            .onChange(of:state.hasPro) { _, pro in
                if !pro && state.workspaceModal?.requiresPro == true {close()}
            }
            .overlay {
                ZStack {
                switch state.workspaceModal {
                case .daySummary:
                    WorkspaceModalBackdrop(palette:palette,preferredWidth:550,preferredHeight:610,canDismiss:true,close:close) {
                        TodaySummarySheet(state:state,palette:palette,close:close)
                    }.transition(.opacity.combined(with:.scale(scale:reduceMotion ? 1 : 0.99)))
                case .calendarImport:
                    CalendarImportPanel(state:state,palette:palette,close:close)
                        .transition(.opacity.combined(with:.scale(scale:reduceMotion ? 1 : 0.99)))
                case .calendarCopy:
                    if state.hasPro {
                        CalendarCopyPanel(state:state,palette:palette,close:close)
                            .id(state.proWorkspaceGeneration)
                            .transition(.opacity.combined(with:.scale(scale:reduceMotion ? 1 : 0.99)))
                    }
                case .protection(let route):
                    if state.hasPro,route.workspace==state.proWorkspaceGeneration,let settings=state.activity.proProtectionSettings {
                        WorkspaceProtectionPanel(state:state,tracker:state.activity,palette:palette,route:route,settings:settings,close:close)
                            .id(state.proWorkspaceGeneration)
                            .transition(.opacity.combined(with:.scale(scale:reduceMotion ? 1:0.99)))
                    } else {
                        WorkspaceModalBackdrop(palette:palette,preferredWidth:440,preferredHeight:200,canDismiss:true,close:close) {
                            VStack(alignment:.leading,spacing:14) {
                                HStack {
                                    Spacer()
                                    Button(action:close) {
                                        Image(systemName:"xmark").font(.system(size:13,weight:.medium))
                                            .foregroundStyle(palette.secondary).frame(width:32,height:32)
                                    }.buttonStyle(WorkspaceRowStyle(palette:palette)).accessibilityLabel(state.text("cancel"))
                                }
                                Text(state.language=="ru" ? "Защита фокуса":"Focus protection")
                                    .font(.system(size:24,weight:.semibold)).accessibilityAddTraits(.isHeader)
                                Text(state.language=="ru" ? "Войди в аккаунт и дождись проверки Pro.":"Sign in and wait for Pro verification.").foregroundStyle(palette.secondary)
                            }.padding(20)
                        }
                    }
                case nil: EmptyView()
                }
                }
                .animation(reduceMotion ? nil : .focuselle(0.20),value:state.workspaceModal)
            }
    }
}

// App-owned editors use the same backdrop, while standalone/native contexts
// retain SwiftUI's sheet behavior. Native permission prompts and file pickers
// remain native; no global mouse event monitor is installed.
private struct WorkspaceDialogRequest: Identifiable {
    let id: UUID
    let width: CGFloat
    let height: CGFloat
    let confirmOnBackdrop: Bool
    let content: AnyView
    let dismissed: () -> Void
}

#if PRO_FLOW_TESTS
@MainActor enum WorkspaceDialogProbe { static var activeCount=0 }
#endif
@MainActor private final class WorkspaceDialogRouter: ObservableObject {
    @Published private(set) var requests: [WorkspaceDialogRequest] = []
    func show(_ request: WorkspaceDialogRequest) {
        guard !requests.contains(where: {$0.id == request.id}) else { return }
        requests.append(request)
        #if PRO_FLOW_TESTS
        WorkspaceDialogProbe.activeCount=requests.count
        #endif
    }
    func close(_ id: UUID) {
        guard let index = requests.firstIndex(where:{$0.id == id}) else { return }
        let ending = Array(requests[index...]).reversed()
        requests.removeSubrange(index...)
        #if PRO_FLOW_TESTS
        WorkspaceDialogProbe.activeCount=requests.count
        #endif
        for request in ending { request.dismissed() }
    }
    func closeAll() { if let first=requests.first {close(first.id)} }
}

private struct WorkspaceRouterKey: EnvironmentKey { static let defaultValue: WorkspaceDialogRouter? = nil }
private struct WorkspaceDismissKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private extension EnvironmentValues {
    var workspaceDialogRouter: WorkspaceDialogRouter? {
        get { self[WorkspaceRouterKey.self] }
        set { self[WorkspaceRouterKey.self] = newValue }
    }
    var workspaceDialogDismiss: (() -> Void)? {
        get { self[WorkspaceDismissKey.self] }
        set { self[WorkspaceDismissKey.self] = newValue }
    }
}

extension View {
    /// Host the same editor in a native menu popover without opening the workspace.
    func focuselleExternalDismiss(_ close: @escaping () -> Void) -> some View {
        environment(\.workspaceDialogDismiss, close)
    }
}

/// Works in the root workspace overlay and in an ordinary SwiftUI sheet.
@propertyWrapper struct FocuselleDismiss: DynamicProperty {
    @Environment(\.dismiss) private var native
    @Environment(\.workspaceDialogDismiss) private var custom
    var wrappedValue: () -> Void { custom ?? { native() } }
}
private struct WorkspaceDraftKey: PreferenceKey {
    static var defaultValue: Bool? = nil
    static func reduce(value: inout Bool?,nextValue:()->Bool?) {
        if let next=nextValue() {value=(value ?? false) || next}
    }
}
private struct WorkspaceDialogHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat,nextValue:()->CGFloat) { value=max(value,nextValue()) }
}

private struct WorkspaceDialogCard: View {
    let request: WorkspaceDialogRequest
    let palette: FocusPalette
    let isRussian: Bool
    let close: () -> Void
    @ModalState private var measuredHeight: CGFloat = 0
    @ModalState private var dirty: Bool? = nil
    var body: some View {
        WorkspaceModalBackdrop(palette:palette,preferredWidth:request.width,
            preferredHeight:measuredHeight > 0 ? min(request.height,max(140,measuredHeight)) : request.height,
            canDismiss:!(dirty ?? request.confirmOnBackdrop),
            discardPrompt:isRussian ? "Несохранённые изменения будут потеряны.":"Unsaved changes will be lost.",
            discardTitle:isRussian ? "Закрыть без сохранения?":"Close without saving?",
            discardAction:isRussian ? "Закрыть":"Discard",cancelAction:isRussian ? "Отмена":"Cancel",close:close) {
            ScrollView {
                request.content
                    .environment(\.workspaceDialogDismiss,close)
                    .fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.center)
                    .background {GeometryReader { geo in Color.clear.preference(key:WorkspaceDialogHeightKey.self,value:geo.size.height) }}
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
              .onPreferenceChange(WorkspaceDialogHeightKey.self) { height in if height.isFinite && height>0 {measuredHeight=height} }
              .onPreferenceChange(WorkspaceDraftKey.self) { dirty=$0 }
        }.foregroundStyle(palette.ink).tint(palette.accent)
    }
}

private struct WorkspaceDialogHost<Content:View>: View {
    @StateObject private var router=WorkspaceDialogRouter()
    @ObservedObject var state:AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let palette:FocusPalette
    let content:Content
    var body:some View {
        content
            .allowsHitTesting(router.requests.isEmpty)
            .accessibilityHidden(!router.requests.isEmpty)
            .overlay {
                ZStack {
                    ForEach(router.requests) { request in
                        let top=router.requests.last?.id==request.id
                        WorkspaceDialogCard(request:request,palette:palette,isRussian:state.language=="ru",close:{router.close(request.id)})
                            .allowsHitTesting(top).accessibilityHidden(!top)
                            .zIndex(Double(router.requests.firstIndex(where:{$0.id==request.id}) ?? 0)+1)
                            .transition(.opacity.combined(with:.scale(scale:reduceMotion ? 1 : 0.99)))
                    }
                }.animation(reduceMotion ? nil : .focuselle(0.20),value:router.requests.map(\.id))
            }
            .environment(\.workspaceDialogRouter,router)
            .onChange(of:state.proWorkspaceGeneration){_,_ in router.closeAll()}
            .onChange(of:state.screen){_,_ in router.closeAll()}
    }
}

private struct FocuselleSheetModifier<Presented: View>: ViewModifier {
    @Environment(\.workspaceDialogRouter) private var router
    @ModalState private var id=UUID()
    @Binding var isPresented:Bool
    let width:CGFloat
    let height:CGFloat
    let confirmOnBackdrop:Bool
    let onDismiss:(()->Void)?
    let presented:()->Presented
    func body(content:Content)->some View {
        if let router {
            content
                .onChange(of:isPresented,initial:true) {_,shown in
                    if shown {
                        router.show(WorkspaceDialogRequest(id:id,width:width,height:height,confirmOnBackdrop:confirmOnBackdrop,
                            content:AnyView(presented()),dismissed:{isPresented=false;onDismiss?()}))
                    } else {router.close(id)}
                }
                .onDisappear {router.close(id)}
        } else {
            content.sheet(isPresented:$isPresented,onDismiss:onDismiss,content:presented)
        }
    }
}

extension View {
    @MainActor func workspaceDialogHost(state:AppState,palette:FocusPalette)->some View {
        WorkspaceDialogHost(state:state,palette:palette,content:self)
    }
    func workspaceDraftDirty(_ dirty:Bool)->some View {preference(key:WorkspaceDraftKey.self,value:dirty)}
    func focuselleSheet<Presented:View>(isPresented:Binding<Bool>,width:CGFloat=500,height:CGFloat=640,
                                         confirmOnBackdrop:Bool=true,onDismiss:(()->Void)?=nil,@ViewBuilder content:@escaping()->Presented)->some View {
        modifier(FocuselleSheetModifier(isPresented:isPresented,width:width,height:height,confirmOnBackdrop:confirmOnBackdrop,onDismiss:onDismiss,presented:content))
    }
    func focuselleSheet<Item:Identifiable,Presented:View>(item:Binding<Item?>,width:CGFloat=500,height:CGFloat=640,
                                         confirmOnBackdrop:Bool=true,onDismiss:(()->Void)?=nil,@ViewBuilder content:@escaping(Item)->Presented)->some View {
        focuselleSheet(isPresented:Binding(get:{item.wrappedValue != nil},set:{if !$0{item.wrappedValue=nil}}),width:width,height:height,
            confirmOnBackdrop:confirmOnBackdrop,onDismiss:onDismiss) {
            if let value=item.wrappedValue {content(value).id(value.id)}
        }
    }
}
