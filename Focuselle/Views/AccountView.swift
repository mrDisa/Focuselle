import SwiftUI

private typealias AccountViewState<Value> = SwiftUI.State<Value>

struct AccountView: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    @AccountViewState<Bool> private var registering = false
    @AccountViewState<String> private var username = ""
    @AccountViewState<String> private var password = ""
    @AccountViewState<String> private var confirmation = ""
    private var valid: Bool {
        AccountCredentials.valid(username: username, password: password) && (!registering || password == confirmation)
    }

    var body: some View {
        SettingsSection(palette: palette) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(palette.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.text(account.configuration == nil ? "accountLocal" : "accountTestMode"))
                            .font(.system(size: 16, weight: .semibold))
                        Text(state.text(account.configuration == nil ? "accountLocalDetail" : "accountTestDetail"))
                            .font(.callout).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if account.configuration != nil {
                    Divider()
                    if let session = account.session {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(session.account.username).font(.system(size: 19, weight: .medium))
                            Text(state.text("accountSessionDetail"))
                                .font(.callout).foregroundStyle(palette.secondary)
                            Button(state.text("accountSignOut")) {
                                Task { await account.logout() }
                            }.disabled(account.busy)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("", selection: $registering) {
                                Text(state.text("accountSignIn")).tag(false)
                                Text(state.text("accountRegister")).tag(true)
                            }.pickerStyle(.segmented).labelsHidden()
                                .accessibilityLabel(state.text("accountMethod"))
                                .onChange(of: registering) { _, _ in password = ""; confirmation = ""; account.clearFailure() }
                            TextField(state.text("accountUsername"), text: $username)
                                .textFieldStyle(.roundedBorder)
                            SecureField(state.text("accountPassword"), text: $password)
                                .textFieldStyle(.roundedBorder)
                            if registering {
                                SecureField(state.text("accountConfirmPassword"), text: $confirmation)
                                    .textFieldStyle(.roundedBorder)
                            }
                            Text(state.text("accountInputHint")).font(.caption).foregroundStyle(palette.secondary)
                            Button {
                                let enteredUsername = username, enteredPassword = password, create = registering
                                password = ""; confirmation = ""
                                Task { await account.authenticate(username: enteredUsername, password: enteredPassword, register: create) }
                            } label: {
                                Text(state.text(registering ? "accountRegister" : "accountSignIn"))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(palette.buttonInk)
                                    .padding(.horizontal, 18).frame(height: 34)
                                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(FocusPressStyle())
                            .disabled(account.busy || !valid)
                        }.disabled(account.busy)
                    }
                    if account.busy { ProgressView().controlSize(.small).accessibilityLabel(state.text("accountWorking")) }
                    if let failure = account.failure {
                        Text(state.text(failure.textKey)).font(.callout)
                            .foregroundStyle(palette.secondary)
                    }
                }
                Divider()
                Label(state.text("accountPrivacy"), systemImage: "lock")
                    .font(.callout).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 12)
        }
        .task { await account.refresh() }
        .onDisappear { password = ""; confirmation = "" }
    }
}


enum ProfileMenuEntry: CaseIterable {
    case profile, general
    var titleKey: String {
        switch self { case .profile: "accountMenuProfile"; case .general: "accountMenuSettings" }
    }
    var symbol: String {
        switch self { case .profile: "person.crop.circle"; case .general: "slider.horizontal.3" }
    }
    var destination: SettingsView.Area {
        switch self { case .profile: .account; case .general: .general }
    }

    @MainActor func open(in state: AppState) { state.openSettings(destination) }
}

/// The avatar deliberately uses only the authenticated username already available
/// from the account service. It never consults macOS contacts or profile photos.
struct ProfileAvatar: View {
    let identity: AccountIdentity?
    let palette: FocusPalette
    let size: CGFloat

    static func initials(for username: String) -> String {
        let words = username.split(whereSeparator: { $0 == "_" })
        if words.count >= 2 {
            return (String(words[0].prefix(1)) + String(words[1].prefix(1))).uppercased()
        }
        let mono = String(words.first?.prefix(2) ?? "").uppercased()
        return mono.isEmpty ? "?" : mono
    }

    var body: some View {
        ZStack {
            Circle().fill(identity == nil ? palette.selected : palette.accent)
            if let identity {
                Text(Self.initials(for: identity.username))
                    .font(.system(size: size * 0.39, weight: .semibold))
                    .foregroundStyle(palette.buttonInk)
                    .lineLimit(1)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(palette.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ProfileMenuButton: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    @AccountViewState<Bool> private var menuOpen = false

    var body: some View {
        Button {
            menuOpen.toggle()
        } label: {
            ProfileAvatar(identity: account.session?.account, palette: palette, size: 31)
                .frame(width: 40, height: 40)
                .background(state.screen == .settings || menuOpen ? palette.selected : .clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(WorkspaceRowStyle(palette: palette))
        .help(state.text("accountMenuTitle"))
        .accessibilityLabel(state.text("accountMenuTitle"))
        .accessibilityValue(account.session?.account.username ?? state.text("accountLocal"))
        .accessibilityAddTraits(state.screen == .settings ? .isSelected : [])
        .popover(isPresented: $menuOpen, arrowEdge: .leading) {
            ProfileMenuContent(state: state, account: account, palette: palette) { entry in
                menuOpen = false
                entry.open(in: state)
            }
        }
        .onChange(of: state.screen) { _, _ in menuOpen = false }
    }
}

/// A compact macOS popover: identity, then the two independent destinations.
struct ProfileMenuContent: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    let select: (ProfileMenuEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                ProfileAvatar(identity: account.session?.account, palette: palette, size: 35)
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.session?.account.username ?? state.text("accountMenuGuest"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(state.text(account.session == nil ? "accountLocal" : "accountTestMode"))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 7)
            .accessibilityElement(children: .combine)

            Divider().padding(.horizontal, 7)
            ForEach(ProfileMenuEntry.allCases, id: \.self) { entry in
                Button { select(entry) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: entry.symbol)
                            .font(.system(size: 15))
                            .frame(width: 22)
                            .foregroundStyle(palette.secondary)
                        Text(state.text(entry.titleKey))
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .foregroundStyle(palette.ink)
                        Spacer(minLength: 0)
                        if entry == .general {
                            Text(Screen.settings.shortcut)
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(WorkspaceRowStyle(palette: palette))
                .accessibilityHint(entry == .general ? Screen.settings.shortcut : "")
            }
        }
        .padding(8)
        .frame(width: 252)
        .accessibilityElement(children: .contain)
    }
}
