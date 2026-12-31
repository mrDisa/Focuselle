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

extension View {
    @MainActor func workspaceModalHost(state:AppState,palette:FocusPalette)->some View {
        WorkspaceModalHost(state:state,palette:palette,content:self)
    }
}

/// Observe route changes independently of the caller's own body updates.
private struct WorkspaceModalHost<Content: View>: View {
    @ObservedObject var state: AppState
    let palette: FocusPalette
    let content: Content
    var body: some View {
        let close={state.workspaceModal=nil}
        return content
            .allowsHitTesting(state.workspaceModal == nil)
            .accessibilityHidden(state.workspaceModal != nil)
            .onChange(of:state.hasPro) { _, pro in
                if !pro && state.workspaceModal == .calendarCopy { close() }
            }
            .overlay {
                switch state.workspaceModal {
                case .daySummary:
                    WorkspaceModalBackdrop(palette:palette,preferredWidth:510,preferredHeight:340,canDismiss:true,close:close) {
                        TodaySummarySheet(state:state,palette:palette,close:close)
                    }
                case .calendarImport:
                    CalendarImportPanel(state:state,palette:palette,close:close)
                case .calendarCopy:
                    if state.hasPro {
                        CalendarCopyPanel(state:state,palette:palette,close:close)
                            .id(state.proWorkspaceGeneration)
                    }
                case nil: EmptyView()
                }
            }
    }
}
