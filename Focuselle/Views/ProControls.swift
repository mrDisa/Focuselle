import SwiftUI

private typealias ProControlState<Value> = SwiftUI.State<Value>

/// The Pro workspace uses the same palette and shapes as the rest of Focuselle,
/// instead of inheriting the operating system's blue picker and checkbox tint.
struct ProSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    let palette: FocusPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                let selected = selection == option.0
                Button {
                    withAnimation(reduceMotion ? nil : .focuselle(0.18)) { selection = option.0 }
                } label: {
                    Text(option.1)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .foregroundStyle(selected ? palette.buttonInk : palette.secondary)
                        .background(selected ? palette.accent : .clear, in: palette.actionShape)
                        .contentShape(Rectangle())
                }.buttonStyle(FocusPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(3).background(palette.elevated, in: palette.actionShape)
            .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

struct ProToggleStyle: ToggleStyle {
    let palette: FocusPalette
    var checkbox: Bool = false
    var hidesLabel: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .focuselle(0.16)) {
                configuration.isOn.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                if checkbox { check(configuration.isOn) }
                if !hidesLabel {
                    configuration.label
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !checkbox { switchMark(configuration.isOn) }
            }
            .foregroundStyle(palette.ink)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette: palette))
            .opacity(enabled ? 1 : 0.48)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
                    .toggleStyle(.switch)
            }
    }

    private func check(_ on: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5)
                .fill(on ? palette.accent : palette.elevated)
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(on ? palette.accent : palette.border, lineWidth: 1)
            if on {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.buttonInk)
            }
        }.frame(width: 19, height: 19)
    }

    private func switchMark(_ on: Bool) -> some View {
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(on ? palette.accent : palette.elevated)
            Capsule().strokeBorder(on ? palette.accent : palette.border, lineWidth: 1)
            Circle().fill(on ? palette.buttonInk : palette.secondary)
                .frame(width: 16, height: 16).padding(3)
        }.frame(width: 38, height: 22)
    }
}

struct ProChoiceMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    let palette: FocusPalette
    var actionTitle: String? = nil
    var searchPlaceholder:String? = nil
    @ProControlState<Bool> private var showing = false
    @ProControlState private var query=""

    var body: some View {
        Button { query="";showing = true } label: {
            HStack(spacing: 8) {
                if actionTitle != nil { Image(systemName: "plus").font(.system(size: 12, weight: .medium)) }
                Text(actionTitle ?? options.first(where: { $0.0 == selection })?.1 ?? title)
                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.secondary)
            }.padding(.horizontal, 12).frame(minHeight: 32)
                .background(palette.elevated, in: palette.actionShape)
                .contentShape(Rectangle())
        }.buttonStyle(FocusPressStyle()).accessibilityLabel(title)
            .popover(isPresented: $showing, arrowEdge: .bottom) { menuContent }
    }

    private var menuContent: some View {
        let filtered=query.isEmpty ? options : options.filter{$0.1.localizedCaseInsensitiveContains(query)}
        return VStack(alignment:.leading,spacing:4) {
            if let searchPlaceholder {
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").foregroundStyle(palette.secondary)
                    TextField(searchPlaceholder,text:$query).textFieldStyle(.plain)
                }.padding(7).background(palette.elevated,in:RoundedRectangle(cornerRadius:7)).padding([.top,.horizontal],8)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:2) {
                    ForEach(filtered.indices,id:\.self) {i in optionRow(filtered[i])}
                    if filtered.isEmpty {Text("—").foregroundStyle(palette.secondary).padding(10)}
                }.padding(8)
            }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
        }.frame(minWidth:160,idealWidth:220,maxWidth:260,
            minHeight:48,idealHeight:CGFloat(min(options.count*36+16+(searchPlaceholder == nil ? 0:42),340)),maxHeight:340)
        .foregroundStyle(palette.ink).background(palette.panel).tint(palette.accent)
    }

    private func optionRow(_ option:(Value,String))->some View {
        let selected = actionTitle == nil && selection == option.0
        return Button {
            selection = option.0
            showing = false
        } label: {
            HStack(spacing: 8) {
                Text(option.1).font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if selected {Image(systemName: "checkmark").font(.system(size:11,weight:.semibold))}
            }.padding(.horizontal,8).frame(minHeight:32).contentShape(Rectangle())
        }.buttonStyle(WorkspaceRowStyle(palette:palette))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

}

struct ProDisclosure<Content: View>: View {
    let title: String
    let palette: FocusPalette
    @ViewBuilder let content: Content
    @ProControlState<Bool> private var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(title: String, palette: FocusPalette, initiallyExpanded: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title; self.palette = palette; self.content = content()
        _expanded = ProControlState(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .focuselle(0.20)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 14, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(palette.secondary)
                }.frame(minHeight: 34).contentShape(Rectangle())
            }.buttonStyle(WorkspaceRowStyle(palette: palette))
                .accessibilityRepresentation {
                    DisclosureGroup(title, isExpanded: $expanded) { EmptyView() }
                }
            if expanded {
                VStack(alignment: .leading, spacing: 10) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
    }
}

/// A text field with the same quiet surface and focus ring as the date and choice controls.
struct ProField: ViewModifier {
    let palette: FocusPalette
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 12).frame(minHeight: 34)
            .background(palette.elevated, in: palette.actionShape)
            .overlay(palette.actionShape.strokeBorder(focused ? palette.accent : .clear, lineWidth: 1.5).allowsHitTesting(false))
            .focused($focused).tint(palette.accent)
    }
}

extension View {
    func proField(_ palette: FocusPalette) -> some View { modifier(ProField(palette: palette)) }
}
