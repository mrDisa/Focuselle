import SwiftUI
import AuthenticationServices
import UniformTypeIdentifiers

private typealias AccountViewState<Value> = SwiftUI.State<Value>

struct AccountView: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    var authPage = false
    @AccountViewState<Bool> private var showEmail = false
    @AccountViewState<Bool> private var registering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var activeField: CredentialField?
    private enum CredentialField: Hashable { case identity, password, confirmation, code }
    @AccountViewState<String> private var username = ""
    @AccountViewState<String> private var password = ""
    @AccountViewState<String> private var confirmation = ""
    @AccountViewState<String> private var code = ""
    @AccountViewState<Task<Void, Never>?> private var authTask = nil
    init(state: AppState, account: AccountController, palette: FocusPalette, authPage: Bool = false,
         initialEmail: Bool = false, initialRegister: Bool = false) {
        self.state = state; self.account = account; self.palette = palette; self.authPage = authPage
        _showEmail = AccountViewState(initialValue: initialEmail)
        _registering = AccountViewState(initialValue: initialRegister)
    }
    private var valid: Bool {
        let identity = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let credentials = account.isCloud
            ? SupabaseCredentials.valid(email: identity, password: password, register: registering)
            : AccountCredentials.valid(username: identity, password: password)
        return credentials && (!registering || password == confirmation)
    }
    private var titleKey: String {
        if account.session != nil { return account.menuDetailKey }
        if account.isCloud { return "accountCloudTitle" }
        return account.available ? "accountTestMode" : "accountLocal"
    }
    private var detailKey: String {
        if !account.available { return "accountLocalDetail" }
        if account.isCloud { return "accountCloudDetail" }
        return "accountTestDetail"
    }

    var body: some View {
        SettingsSection(palette: palette) {
            VStack(alignment: .leading, spacing: 16) {
                if !(authPage && (showEmail || account.confirmationEmail != nil) && account.session == nil) {
                    HStack(alignment: .top, spacing: 12) {
                    ProfileAvatar(identity: account.session?.account, image: state.displayedPhoto, palette: palette, size: 38, displayName: state.displayedName)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.text(titleKey)).font(.system(size: 16, weight: .semibold))
                        Text(state.text(detailKey)).font(.callout).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    }
                }
                if account.available {
                    if !(authPage && (showEmail || account.confirmationEmail != nil) && account.session == nil) { Divider() }
                    if let session = account.session {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(session.account.username).font(.system(size: 19, weight: .medium))
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            Text(state.text(account.isCloud ?
                                (account.offline ? "accountOfflineDetail" :
                                 account.persistent ? "accountCloudSessionDetail" : "accountMemorySession") :
                                "accountSessionDetail"))
                                .font(.callout).foregroundStyle(palette.secondary)
                            if account.isCloud && account.offline {
                                Button(state.text("accountRetry")) { Task { await account.refresh() } }.disabled(account.busy)
                            }
                            Button(state.text("accountSignOut")) {
                                Task { await account.logout() }
                            }.disabled(account.busy)
                        }
                    } else if !authPage {
                        primaryButton("accountOpenAuth", enabled: true) { state.openAccountAuth() }
                    } else if let email = account.confirmationEmail {
                        confirmationForm(email)
                    } else {
                        authChoices
                    }
                    if account.busy {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small).accessibilityLabel(state.text("accountWorking"))
                            if authPage && account.session == nil && authTask != nil {
                                Text(state.text("accountWorking")).font(.caption).foregroundStyle(palette.secondary)
                                Spacer()
                                Button(state.text("cancel")) { authTask?.cancel(); authTask = nil }
                                    .buttonStyle(.plain).foregroundStyle(palette.ink)
                            }
                        }
                    }
                    if let failure = account.failure {
                        Text(state.text(failure.textKey)).font(.callout)
                            .foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if authPage {
                    Divider()
                    authChoices
                }
                Divider()
                Label(state.text("accountPrivacy"), systemImage: "lock")
                    .font(.callout).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 12)
        }
        .task {
            await account.restoreOrRefresh()
        }
        .onDisappear {
            authTask?.cancel(); authTask = nil
            password = ""; confirmation = ""; code = ""
        }
    }

    private var authChoices: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showEmail {
                Button {
                    activeField = nil; password = ""; confirmation = ""; account.clearFailure()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { showEmail = false }
                } label: {
                    Label(state.text("accountAuthBack"), systemImage: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.secondary)
                        .frame(minHeight: 34, alignment: .leading)
                }.buttonStyle(.plain).disabled(account.busy)
                credentialsForm
            } else {
                Button {
                    authTask = Task {
                        await account.signInWithTelegram(openNativeBrowser: { NSWorkspace.shared.open($0) }) { url, scheme in
                            try await TelegramBrowserLogin.authenticatePreferred(url, scheme: scheme)
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "paperplane.fill").font(.system(size: 16, weight: .semibold))
                        Text(state.text("accountTelegram")).font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(palette.buttonInk)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(FocusPressStyle()).disabled(!account.telegramAvailable || account.busy)
                if !account.telegramAvailable {
                    Text(state.text("accountTelegramUnavailable")).font(.caption).foregroundStyle(palette.secondary)
                } else if account.telegramBotAvailable {
                    Text(state.text("accountTelegramBotHint"))
                        .font(.caption).foregroundStyle(palette.secondary)
                    if account.officialTelegramAvailable {
                        Button {
                            authTask = Task {
                                await account.signInWithTelegram(provider: .official) { url, scheme in
                                    try await TelegramBrowserLogin.authenticatePreferred(url, scheme: scheme)
                                }
                            }
                        } label: {
                            Text(state.text("accountTelegramOfficial"))
                                .font(.system(size: 13, weight: .medium))
                                .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.plain).foregroundStyle(palette.ink)
                        .disabled(account.busy)
                    }
                }
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { showEmail = true }
                    account.clearFailure()
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: account.isCloud ? "envelope" : "person.crop.circle")
                        Text(state.text(account.configuration != nil ? "accountTestAlternate" : "accountEmailAlternate"))
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(palette.selected, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(FocusPressStyle()).disabled(!account.available || account.busy)
            }
        }
    }

    private func modeButton(_ key: String, register: Bool) -> some View {
        Button {
            guard registering != register else { return }
            activeField = nil; password = ""; confirmation = ""; account.clearFailure()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { registering = register }
        } label: {
            Text(state.text(key)).font(.system(size: 13, weight: registering == register ? .semibold : .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(registering == register ? palette.ink : palette.secondary)
                .frame(maxWidth: .infinity, minHeight: 38)
                .padding(.horizontal, 4)
                .background(registering == register ? palette.panel : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    if registering == register {
                        RoundedRectangle(cornerRadius: 9).strokeBorder(palette.border, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(FocusPressStyle())
        .accessibilityAddTraits(registering == register ? .isSelected : [])
    }

    private func credentialInput(_ key: String, field: CredentialField, value: Binding<String>, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(state.text(key)).font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.ink)
                .accessibilityHidden(true)
            Group {
                if secure {
                    SecureField("", text: value)
                } else {
                    TextField("", text: value)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: field == .code ? 19 : 15, weight: .regular, design: field == .code ? .monospaced : .default))
            .foregroundStyle(palette.ink)
            .tint(palette.ink)
            .focused($activeField, equals: field)
            .accessibilityLabel(state.text(key))
            .padding(.horizontal, 13).frame(minHeight: 46)
            .frame(maxWidth: .infinity)
            .background(palette.selected, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(activeField == field ? palette.ink : palette.border, lineWidth: activeField == field ? 1.4 : 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private var credentialsForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(state.text(registering ? "accountRegister" : "accountSignIn"))
                .font(.system(size: 24, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 4) {
                modeButton("accountSignIn", register: false)
                modeButton("accountRegister", register: true)
            }
            .padding(4)
            .background(palette.selected, in: RoundedRectangle(cornerRadius: 13))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(state.text("accountMethod"))
            credentialInput(account.isCloud ? "accountEmail" : "accountUsername", field: .identity, value: $username)
            credentialInput("accountPassword", field: .password, value: $password, secure: true)
            if registering {
                credentialInput("accountConfirmPassword", field: .confirmation, value: $confirmation, secure: true)
            }
            if registering || !account.isCloud {
                Text(state.text(account.isCloud ? "accountCloudInputHint" : "accountInputHint"))
                    .font(.caption).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if registering && !confirmation.isEmpty && password != confirmation {
                Label(state.text("accountPasswordMismatch"), systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(palette.ink)
            }
            primaryButton(registering ? "accountRegister" : "accountSignIn", enabled: valid) {
                activeField = nil
                let identity = username, enteredPassword = password, create = registering
                password = ""; confirmation = ""
                authTask = Task { await account.authenticate(username: identity, password: enteredPassword, register: create) }
            }
        }.disabled(account.busy)
    }

    private func confirmationForm(_ email: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "envelope.badge.shield.half.filled")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(palette.ink)
            Text(state.text("accountVerifyTitle")).font(.system(size: 24, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(email).font(.system(size: 14, weight: .medium)).textSelection(.enabled)
            Text(state.text("accountVerifyDetail")).font(.callout).foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            credentialInput("accountOTP", field: .code, value: $code)
                .onChange(of: code) { _, new in code = String(new.filter { $0.isASCII && $0.isNumber }.prefix(6)) }
            primaryButton("accountVerify", enabled: SupabaseCredentials.otpValid(code)) {
                activeField = nil; let token = code; code = ""
                authTask = Task { await account.confirm(code: token) }
            }
            if account.resendNotice {
                Text(state.text("accountResendNotice")).font(.caption).foregroundStyle(palette.secondary)
            }
            Button(state.text("accountResend")) { authTask = Task { await account.resendConfirmation() } }
                .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(palette.ink)
                .frame(maxWidth: .infinity, minHeight: 36)
            Button(state.text("accountReturnToSignIn")) {
                activeField = nil; username = email; registering = false; code = ""; showEmail = true; account.cancelConfirmation()
            }
            .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(palette.secondary)
            .frame(maxWidth: .infinity, minHeight: 32)
        }.disabled(account.busy)
    }

    private func primaryButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(state.text(title)).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.buttonInk)
                .padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 46)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(FocusPressStyle())
        .disabled(account.busy || !enabled)
    }
}

/// Full native page, not a settings sheet. Closing it returns to the same local
/// workspace; sign-in is optional even if the user has never created an account.
struct AccountAuthPage: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    var initialEmail = false
    var initialRegister = false
    var initial = false

    private func leave() {
        account.cancelConfirmation()
        state.finishAccountAuth(initial: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if !initial {
                    Button(action: leave) {
                        Label(state.text("accountPageBack"), systemImage: "chevron.left")
                            .font(.system(size: 13, weight: .medium))
                    }.buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                        .disabled(account.busy)
                }
                Spacer()
                if initial {
                    Button(state.text("accountSkip"), action: leave)
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.secondary)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            .frame(maxWidth: 540)
            ScrollView {
                VStack(alignment: .center, spacing: 24) {
                    VStack(spacing: 10) {
                        if let icon = state.accountBrandImage {
                            Image(nsImage: icon).resizable().interpolation(.high)
                                .frame(width: 56, height: 56)
                        } else {
                            Image(systemName: "person.crop.circle").font(.system(size: 40))
                        }
                        Text(state.text("accountWelcome")).font(.system(size: 30, weight: .semibold))
                            .multilineTextAlignment(.center)
                        Text(state.text("accountWelcomeDetail")).font(.callout)
                            .foregroundStyle(palette.secondary).multilineTextAlignment(.center)
                    }
                    AccountView(state: state, account: account, palette: palette, authPage: true, initialEmail: initialEmail, initialRegister: initialRegister)
                        .frame(maxWidth: 430)
                    if !initial {
                        Button(state.text("accountContinueLocal"), action: leave)
                            .buttonStyle(.plain).foregroundStyle(palette.secondary)
                            .disabled(account.busy)
                    }
                }
                .padding(.horizontal, 22).padding(.bottom, 24)
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity)
            }
        }
        .background(palette.background)
        .onChange(of: account.session != nil && !account.offline, initial: true) { _, verified in
            if verified && (initial ? state.showsInitialAccountAuth : state.showsAccountAuth) {
                state.finishAccountAuth(initial: initial)
            }
        }
    }
}

/// Separate internal profile, entered from the avatar menu and independent of
/// general settings, with a guest path and no fabricated cloud data.
struct AccountProfilePage: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    @AccountViewState private var editing: AppState.ProfileSnapshot?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccountViewState<Bool> private var showSyncSetup = false
    @AccountViewState<Bool> private var showSyncDisable = false
    @AccountViewState<Bool> private var showSyncConflict = false
    @AccountViewState<Bool> private var syncActionFailed = false

    private var canSwitchWorkspace: Bool {
        !state.hasOpenInterval && state.day.active == nil && !account.busy
    }

    private var providerLabel: String {
        switch account.session?.account.provider {
        case "custom:telegram", "custom:telegram-bot": return "Telegram"
        case "email": return state.text("accountEmail")
        default: return state.text(account.session == nil ? "accountLocal" : "accountTestMode")
        }
    }

    var body: some View {
        ZStack {
            if let editing, editing.scope == state.profileSnapshot?.scope {
                ProfileEditor(state:state,palette:palette,original:editing) { setEditing(nil) }
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
                    .background(palette.background)
                    .transition(reduceMotion ? .identity : .opacity.combined(with:.offset(x:16)))
                    .zIndex(1)
            } else {
                overview
                    .transition(reduceMotion ? .identity : .opacity.combined(with:.offset(x:-8)))
                    .zIndex(0)
            }
        }
        .clipped()
        .onChange(of:state.profileSnapshot?.scope) { _,_ in
            // Never animate a previous account's profile over the next account.
            editing = nil
        }
    }

    private func setEditing(_ value:AppState.ProfileSnapshot?) {
        withAnimation(reduceMotion ? nil : .focuselle(0.26)) { editing=value }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(state.text("accountMenuProfile"))
                    .font(.system(size: 28, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) {
                    identity
                    if state.profileCacheIssue {
                        HStack(alignment:.top,spacing:8) {
                            Image(systemName:"exclamationmark.circle").accessibilityHidden(true)
                            Text(state.text("profileCacheUnavailable")).fixedSize(horizontal:false,vertical:true)
                            Spacer(minLength:0)
                            Button(state.text("retryStorage")){state.retryProfileCache()}
                                .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:28,compact:true))
                        }.font(.caption).foregroundStyle(palette.secondary).padding(.top,8)
                    }
                    Divider().padding(.vertical, 12)
                    ProfilePlanRow(state: state, palette: palette)
                }
                Divider()
                ProfileActivityCard(state: state, visits: state.profileVisitDays, plans: state.dailyGoalPlans,
                                    language: state.language, today: LocalDay.string(Date()), palette: palette)
                    .equatable()
                accountDetails
                if let date = account.session?.account.registeredAt {
                    Text(state.text("profileMemberSince") + " " + date.formatted(.dateTime.day().month(.wide).year().locale(state.locale)))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondary)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Label(state.text(state.accountSyncEnabled ? "profileSyncPrivacy" : "accountPrivacy"), systemImage: "lock")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                // Account sync is a device preference, not the primary profile action.
                if account.isCloud && account.session != nil { syncPanel }
            }
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 28).padding(.vertical, 24)
            .frame(maxWidth: 836, alignment: .leading)
            .frame(maxWidth: .infinity)
            .background(QuietScrollStyle())
        }
        .background(palette.background)
        .confirmationDialog(state.text("profileSyncSetupTitle"), isPresented: $showSyncSetup, titleVisibility: .visible) {
            Button(state.text("profileSyncImport")) { syncActionFailed = !state.enableAccountSync(importExisting: true) }
            Button(state.text("profileSyncAccountOnly")) { syncActionFailed = !state.enableAccountSync(importExisting: false) }
            Button(state.text("cancel"), role: .cancel) {}
        } message: { Text(state.text("profileSyncSetupMessage")) }
        .confirmationDialog(state.text("profileSyncDisableTitle"), isPresented: $showSyncDisable, titleVisibility: .visible) {
            Button(state.text("profileSyncDisable"), role: .destructive) { state.disableAccountSync() }
            Button(state.text("cancel"), role: .cancel) {}
        } message: { Text(state.text("profileSyncDisableMessage")) }
        .confirmationDialog(state.text("profileSyncConflictTitle"), isPresented: $showSyncConflict, titleVisibility: .visible) {
            Button(state.text("profileSyncKeepLocal")) { syncActionFailed = !state.resolveAccountSyncConflict(keepingLocal: true) }
            Button(state.text("profileSyncKeepCloud")) { syncActionFailed = !state.resolveAccountSyncConflict(keepingLocal: false) }
            Button(state.text("cancel"), role: .cancel) {}
        } message: { Text(state.text("profileSyncConflictMessage") + " (\(state.accountSyncConflictCount))") }
        .alert(state.text("profileSyncProblem"), isPresented: $syncActionFailed) {
            Button("OK", role: .cancel) {}
        } message: { Text(state.text("profileSyncProblemDetail")) }
        // The established session and avatar are rendered immediately. The app
        // owns refresh on launch/activation; navigating here never starts a request.
    }

    private var identity: some View {
        HStack(spacing: 14) {
            ProfileAvatar(identity: account.session?.account, image: state.displayedPhoto, palette: palette, size: 50, displayName: state.displayedName)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing:8) {
                    Text(state.displayedName ?? state.text("accountMenuGuest"))
                        .font(.system(size:19,weight:.semibold))
                }
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                if let nick = state.displayedNickname { Text(nick).foregroundStyle(palette.secondary).lineLimit(1) }
                Text(providerLabel)
                    .font(.system(size: 12)).foregroundStyle(palette.secondary)
                if account.offline {
                    Text(state.text("accountOffline")).font(.caption).foregroundStyle(palette.secondary)
                }
                if let profile=state.profileSnapshot,profile.cache.dirty && profile.cache.conflict == nil {
                    Text(state.language == "ru" ? "На этом Mac":"On this Mac").font(.caption).foregroundStyle(palette.secondary)
                }
            }
            Spacer(minLength: 0)
            if let profile=state.profileSnapshot {
                let title=profile.cache.conflict == nil
                    ? (state.language == "ru" ? "Изменить профиль":"Edit profile")
                    : (state.language == "ru" ? "Сравнить версии":"Compare versions")
                Button {setEditing(profile)} label:{
                    Image(systemName:profile.cache.conflict == nil ? "square.and.pencil":"arrow.triangle.branch")
                        .font(.system(size:16,weight:.medium))
                        .frame(width:36,height:36)
                }.buttonStyle(WorkspaceRowStyle(palette:palette))
                  .accessibilityLabel(title).help(title)
            }
        }
        .padding(.vertical, 4)
    }

    private var syncStatusKey: String {
        switch state.accountSyncStatus {
        case .disabled: "profileSyncOff"
        case .idle: "profileSyncPending"
        case .syncing: "profileSyncBusy"
        case .synced: state.tasks.isEmpty && state.goals.isEmpty && state.sessions.isEmpty && (state.day.activityPlans ?? []).isEmpty && state.day.history.isEmpty && (state.day.habitIDs ?? []).isEmpty ? "profileSyncEmpty" : "profileSyncReady"
        case .offline: "profileSyncOffline"
        case .conflict: "profileSyncConflictTitle"
        case .unavailable: "profileSyncUnavailable"
        case .localFailure: "profileSyncProblem"
        }
    }

    private var syncNeedsRetry: Bool {
        if account.offline { return true }
        switch state.accountSyncStatus {
        case .offline, .unavailable, .localFailure: return true
        case .idle: return state.accountCalendarSyncAvailable == false
        default: return false
        }
    }

    private var syncSymbol: String {
        if !state.accountSyncEnabled { return "icloud.slash" }
        switch state.accountSyncStatus {
        case .synced: return "checkmark.icloud"
        case .offline: return "icloud.slash"
        case .unavailable, .localFailure, .conflict: return "exclamationmark.circle"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var syncPanel: some View {
        SettingsSection(title: state.text("profileSyncTitle"), palette: palette) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: syncSymbol)
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(palette.secondary)
                        .frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(state.text(state.accountSyncEnabled ? "profileSyncAutomatic" : "profileSyncOff"))
                            .font(.system(size: 13, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        if state.accountSyncEnabled {
                            Text(state.text(syncStatusKey))
                                .font(.system(size: 12)).foregroundStyle(palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(state.text(state.accountCalendarSyncAvailable == true ? "profileCalendarSyncAvailable" :
                                state.accountCalendarSyncAvailable == false ? "profileCalendarSyncLocal" : "profileCalendarSyncChecking"))
                                .font(.system(size: 11)).foregroundStyle(palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let date = state.accountSyncLastSync {
                                Text(state.text("profileSyncLast") + " " + date.formatted(.dateTime.day().month().hour().minute().locale(state.locale)))
                                    .font(.system(size: 11)).foregroundStyle(palette.secondary)
                            }
                        } else {
                            if state.accountSyncStatus == .localFailure {
                                Text(state.text(syncStatusKey))
                                    .font(.system(size: 12)).foregroundStyle(palette.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(state.text("profileSyncAutomaticDetail"))
                                .font(.system(size: 12)).foregroundStyle(palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                // Normal sync requires no clicks. Actions only appear to set up
                // this device or when a concrete problem needs attention.
                if !state.accountSyncEnabled {
                    syncAction("profileSyncEnable") { showSyncSetup = true }
                        .disabled(!canSwitchWorkspace || account.offline)
                } else if state.accountSyncStatus == .conflict && !account.offline {
                    syncAction("profileSyncResolve") { showSyncConflict = true }
                        .disabled(!canSwitchWorkspace || account.offline)
                } else if syncNeedsRetry {
                    syncAction("profileSyncRetry") {
                        Task {
                            if account.offline { await account.restoreOrRefresh() }
                            state.syncAccountNow()
                        }
                    }.disabled(!canSwitchWorkspace || state.accountSyncStatus == .syncing)
                }
                if state.accountSyncEnabled {
                    Divider()
                    Button { showSyncDisable = true } label: {
                        HStack(spacing: 8) {
                            Label(state.text("profileSyncDisableOnMac"), systemImage: "icloud.slash")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.secondary)
                            Spacer(minLength: 0)
                        }.frame(minHeight: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(WorkspaceRowStyle(palette: palette)).disabled(!canSwitchWorkspace)
                }
                if state.hasOpenInterval || state.day.active != nil {
                    Text(state.text("profileSyncFinishSession")).font(.system(size: 11))
                        .foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 12)
        }
    }

    private func syncAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(state.text(title)).font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.buttonInk).lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 12).frame(height: 32)
                .background(palette.accent, in: Capsule())
        }.buttonStyle(FocusPressStyle())
    }

    private var accountDetails: some View {
        SettingsSection(title: state.text("accountTitle"), palette: palette) {
            VStack(alignment: .leading, spacing: 10) {
                if account.session == nil {
                    Text(state.text("accountProfileGuestDetail"))
                        .font(.callout).foregroundStyle(palette.secondary)
                    Button { state.openAccountAuth() } label: {
                        Text(state.text("accountOpenAuth"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.buttonInk)
                            .padding(.horizontal, 18).frame(height: 38)
                            .background(palette.accent, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(FocusPressStyle()).disabled(account.busy)
                } else {
                    if account.offline || !account.persistent {
                        Text(state.text(account.offline ? "accountOfflineDetail" : "accountMemorySession"))
                            .font(.callout).foregroundStyle(palette.secondary)
                        if account.offline && !state.accountSyncEnabled {
                            Button(state.text("accountRetry")) { Task { await account.restoreOrRefresh() } }
                                .disabled(account.busy)
                        }
                    }
                    if account.offline || !account.persistent { Divider() }
                    Button { Task { await account.logout() } } label: {
                        HStack {
                            Label(state.text("accountSignOut"), systemImage: "rectangle.portrait.and.arrow.right")
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                        }.frame(minHeight: 34).contentShape(Rectangle())
                    }.buttonStyle(WorkspaceRowStyle(palette: palette)).disabled(account.busy)
                }
                if let failure = account.failure, account.offline || !account.persistent || account.session == nil {
                    Text(state.text(failure.textKey)).font(.callout)
                        .foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.vertical, 12)
        }
    }
}

private struct ProfileActivityCard: View, Equatable {
    let state: AppState
    let visits: Set<String>
    let plans: [DailyGoalPlan]
    let language: String
    let today: String
    let palette: FocusPalette
    @AccountViewState<String?> private var selectedID: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // A running Pomodoro publishes timer changes four times a second.
    // The full calendar only needs to render when its real inputs change.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.visits == rhs.visits && lhs.plans == rhs.plans && lhs.language == rhs.language &&
        lhs.today == rhs.today && lhs.palette.dark == rhs.palette.dark &&
        lhs.palette.style == rhs.palette.style && lhs.palette.phase == rhs.palette.phase
    }

    private let cell: CGFloat = 10
    private let gap: CGFloat = 3

    var body: some View {
        let calendar = ProfileActivityCalendar(visits: visits, plans: plans, now: Date())
        let summary = ProfileActivitySummary(visits: visits, plans: plans, now: Date())
        let selected = calendar.days.first { $0.id == selectedID }
            ?? calendar.days.first { $0.id == calendar.todayID }
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(state.text("profileActivityTitle")).font(.system(size: 20, weight: .medium))
                Spacer(minLength: 4)
                Text(state.text("profileLastYear")).font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
            HStack(alignment: .top, spacing: 12) {
                metric("profileStreak", value: String(summary.streak))
                metric("profileGoalsYear", value: String(calendar.completedCount))
            }
            VStack(alignment: .leading, spacing: 12) {
                heatmap(calendar, selected: selected)
                HStack(spacing: 4) {
                    Text(state.text("profileNoRecord"))
                        .font(.system(size: 10)).foregroundStyle(palette.secondary)
                    ForEach(0..<4) { level in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(tone(level)).frame(width: 11, height: 11)
                            .accessibilityLabel(state.text(levelKey(level)))
                    }
                    Text(state.text("profileAllGoals"))
                        .font(.system(size: 10)).foregroundStyle(palette.secondary)
                    Spacer(minLength: 0)
                }
                Divider()
                if let selected {
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(tone(selected.strength)).frame(width: 12, height: 12).padding(.top, 3)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(selected.date.formatted(.dateTime.day().month(.wide).year().locale(state.locale)))
                                .font(.system(size: 13, weight: .medium))
                            Text(selectedDetail(selected))
                                .font(.system(size: 12)).foregroundStyle(palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 36, alignment: .topLeading)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
            .background(palette.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border, lineWidth: 1)
            }
            Text(state.text("profileCalendarNote"))
                .font(.system(size: 11)).foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tone(_ level: Int) -> Color {
        if palette.style == .midnight {
            return palette.midnightContribution(level == 3 ? 4 : level)
        }
        return switch level {
        case 1: palette.chartTone(palette.dark ? 0.30 : 0.27)
        case 2: palette.chartTone(0.61)
        case 3: palette.chartInk
        default: palette.ink.opacity(palette.dark ? 0.09 : 0.08)
        }
    }

    private func levelKey(_ level: Int) -> String {
        switch level {
        case 1: "profileActivityRecorded"
        case 2: "profileSomeGoals"
        case 3: "profileAllGoals"
        default: "profileNoRecord"
        }
    }

    private func selectedDetail(_ day: ProfileActivityCalendar.Day) -> String {
        let visit = state.text(day.visited ? "profileVisited" : "profileNoVisit")
        guard day.planned > 0 else { return visit + " · " + state.text("profileNoGoals") }
        return visit + " · " + state.text("profileGoalsDone") + " \(day.completed)/\(day.planned)"
    }

    private func heatmap(_ calendar: ProfileActivityCalendar, selected: ProfileActivityCalendar.Day?) -> some View {
        let gridWidth = CGFloat(calendar.weeks.count) * (cell + gap) - gap
        return HStack(alignment: .bottom, spacing: 6) {
            VStack(alignment: .leading, spacing: gap) {
                ForEach(0..<7) { row in
                    Text(row == 0 ? state.text("profileMon") : row == 2 ? state.text("profileWed") : row == 4 ? state.text("profileFri") : "")
                        .font(.system(size: 9)).foregroundStyle(palette.secondary)
                        .frame(height: cell, alignment: .center)
                }
            }.frame(width: 21, alignment: .leading).accessibilityHidden(true)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 4) {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        ForEach(calendar.monthStarts.keys.sorted(), id: \.self) { week in
                            if let date = calendar.monthStarts[week] {
                                Text(date.formatted(.dateTime.month(.abbreviated).locale(state.locale)))
                                    .font(.system(size: 10)).foregroundStyle(palette.secondary)
                                    .lineLimit(1).fixedSize()
                                    .offset(x: CGFloat(week) * (cell + gap))
                            }
                        }
                    }.frame(width: gridWidth, height: 13, alignment: .topLeading)
                    HStack(spacing: gap) {
                        ForEach(calendar.weeks.indices, id: \.self) { week in
                            VStack(spacing: gap) {
                                ForEach(0..<7) { row in
                                    if let day = calendar.weeks[week][row] {
                                        Button {
                                            if reduceMotion { selectedID = day.id }
                                            else { withAnimation(.focuselle(0.15)) { selectedID = day.id } }
                                        } label: {
                                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                .fill(tone(day.strength))
                                                .overlay {
                                                    if day.id == selected?.id {
                                                        RoundedRectangle(cornerRadius: 2).strokeBorder(palette.ink, lineWidth: 1)
                                                    }
                                                }
                                                .frame(width: cell, height: cell)
                                        }
                                        .buttonStyle(.plain)
                                        .help(day.date.formatted(.dateTime.day().month().year().locale(state.locale)) + " · " + selectedDetail(day))
                                        .accessibilityLabel(day.date.formatted(.dateTime.day().month().year().locale(state.locale)))
                                        .accessibilityValue(selectedDetail(day))
                                        .accessibilityAddTraits(day.id == selected?.id ? .isSelected : [])
                                    } else {
                                        Color.clear.frame(width: cell, height: cell).accessibilityHidden(true)
                                    }
                                }
                            }.id(week)
                        }
                    }
                }
                .padding(.trailing, 22)
                }
                .scrollIndicators(.automatic)
                .onAppear { proxy.scrollTo(calendar.currentWeek, anchor: .center) }
                .onChange(of: calendar.todayID) { _, _ in proxy.scrollTo(calendar.currentWeek, anchor: .center) }
            }
            .frame(height: 13 + 4 + 7 * cell + 6 * gap)
        }
    }

    private func metric(_ key: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 31, weight: .medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
            Text(state.text(key)).font(.system(size: 11)).foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// ASWebAuthenticationSession uses the OS/browser's authentication surface, not
/// an app-owned WebView. This object retains the session until it finishes.
@MainActor
private final class TelegramBrowserLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    /// A shared callback scheme may be registered to an older installed build.
    /// Use the normal browser only when Launch Services routes the exact URL to
    /// this bundle and no other same-identifier process is running. Otherwise
    /// the system auth session binds its callback to the requesting process.
    static func canUseExternalBrowser() -> Bool {
        let own = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
        guard let handler = NSWorkspace.shared.urlForApplication(toOpen: SupabaseAuthClient.OAuthAttempt.callbackURL),
              handler.standardizedFileURL.resolvingSymlinksInPath() == own,
              let identifier = Bundle.main.bundleIdentifier else { return false }
        let pid = NSRunningApplication.current.processIdentifier
        return !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains {
            $0.processIdentifier != pid && !$0.isTerminated
        }
    }

    static func authenticatePreferred(_ url: URL, scheme: String) async throws -> URL {
        try Task.checkCancellation()
        guard scheme == SupabaseAuthClient.OAuthAttempt.callbackScheme else { throw AccountFailure.oauthCallback }
        if canUseExternalBrowser() {
            return try await ExternalOAuthCallback.shared.authenticate(url) {
                // NSWorkspace opens https in the user's default browser, reusing
                // it when running. The browser controls tab/window preferences.
                NSWorkspace.shared.open($0)
            }
        }
        return try await TelegramBrowserLogin().authenticate(url, scheme: scheme)
    }

    private var session: ASWebAuthenticationSession?
    private var anchor: NSWindow?
    private var completion: CheckedContinuation<URL, Error>?
    private var deadline: Task<Void, Never>?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor!
    }

    private func finish(_ result: Result<URL, Error>) {
        guard let continuation = completion else { return }
        completion = nil; deadline?.cancel(); deadline = nil; session = nil; anchor = nil
        continuation.resume(with: result)
    }

    func authenticate(_ url: URL, scheme: String) async throws -> URL {
        try Task.checkCancellation()
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { throw AccountFailure.oauthCallback }
        anchor = window
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
            guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
            completion = continuation
            let active = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { [weak self] callback, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                        self.finish(.failure(CancellationError()))
                    } else if let callback {
                        self.finish(.success(callback))
                    } else {
                        self.finish(.failure(AccountFailure.oauthCallback))
                    }
                }
            }
                session = active
                active.presentationContextProvider = self
                if !active.start() { finish(.failure(AccountFailure.oauthCallback)) }
                else {
                    deadline = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(300)) } catch { return }
                        guard let self, self.completion != nil else { return }
                        let active = self.session
                        self.finish(.failure(AccountFailure.oauthCallback))
                        active?.cancel()
                    }
                }
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in
                self?.session?.cancel()
                self?.finish(.failure(CancellationError()))
            }
        })
    }
}

enum ProfileMenuEntry: CaseIterable {
    case profile, general, shortcuts
    var titleKey: String {
        switch self {
        case .profile: "accountMenuProfile"
        case .general: "accountMenuSettings"
        case .shortcuts: "desktopKeys"
        }
    }
    var symbol: String {
        switch self {
        case .profile: "person.crop.circle"
        case .general: "slider.horizontal.3"
        case .shortcuts: "keyboard"
        }
    }
    @MainActor func open(in state: AppState) {
        switch self {
        case .profile: state.openAccountProfile()
        case .general: state.openSettings(.general)
        case .shortcuts: state.openSettings(.shortcuts)
        }
    }
}

struct ProfileEditor: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    let original: AppState.ProfileSnapshot
    let dismiss: () -> Void
    @AccountViewState private var draft: ProfileCustomization
    @AccountViewState private var issue = false
    @AccountViewState private var picker = false
    private var ru: Bool { state.language == "ru" }
    private var telegram: Bool { TelegramLoginProvider.matches(account.session?.account.provider) }
    private let defaults:ProfileCustomization
    private let initialDraft:ProfileCustomization
    @AccountViewState private var resetRequested=false
    private var storedDraft:ProfileCustomization {draft.stored(against:defaults)}

    init(state: AppState, palette: FocusPalette, original: AppState.ProfileSnapshot, dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        self.state = state
        self.account = state.account
        self.palette = palette
        self.original = original
        let identity=state.account.session?.account
        defaults=ProfileCustomization().displayed(using:identity)
        initialDraft=original.cache.local.value.displayed(using:identity)
        _draft=AccountViewState(initialValue:initialDraft)
    }

    private func field(_ title: String, _ value: Binding<String>, nick: Bool = false) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(title).font(.system(size:13,weight:.medium))
            HStack(spacing:4) {
                if nick { Text("@").foregroundStyle(palette.secondary) }
                TextField("",text:value).textFieldStyle(.plain).accessibilityLabel(title)
                    .onChange(of:value.wrappedValue) { _,input in
                        if nick && input.hasPrefix("@") { value.wrappedValue = String(input.dropFirst()) }
                    }
            }.padding(.horizontal,12).frame(height:38)
                .background(palette.panel,in:RoundedRectangle(cornerRadius:11))
                .overlay(RoundedRectangle(cornerRadius:11).stroke(palette.border))
        }
    }

    private func version(_ value: ProfileCustomization, local: Bool) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text(local ? (ru ? "На этом Mac" : "On this Mac") : (ru ? "В облаке" : "In the cloud")).font(.headline)
            HStack {
                ProfileAvatar(identity: account.session?.account, image:value.image ?? account.avatar,
                              palette:palette,size:42,displayName:value.name)
                VStack(alignment:.leading) {
                    let shown=value.displayed(using:account.session?.account)
                    Text(shown.name)
                    if !shown.nickname.isEmpty { Text("@"+shown.nickname).foregroundStyle(palette.secondary) }
                }
            }
            Button(local ? (ru ? "Оставить мою версию" : "Keep my version") : (ru ? "Взять из облака" : "Use cloud version")) {
                if state.resolveProfile(original,keepingLocal:local) { dismiss() }
            }.buttonStyle(WorkspaceActionStyle(palette:palette))
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).workspacePanel(palette,radius:14)
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                HStack {
                    Text(ru ? "Изменить профиль" : "Edit profile")
                        .font(.system(size:28,weight:.medium)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {dismiss()} label:{ Image(systemName:"xmark").font(.system(size:13,weight:.semibold)).frame(width:32,height:32) }
                        .buttonStyle(WorkspaceRowStyle(palette:palette)).foregroundStyle(palette.secondary)
                        .keyboardShortcut(.cancelAction).accessibilityLabel(ru ? "Закрыть" : "Close")
                }
                VStack(alignment:.leading,spacing:18) {
                    if state.profileSnapshot != original {
                        Text(ru ? "Профиль изменился. Откройте редактор заново." : "Profile changed. Reopen the editor.")
                    } else if let other = original.cache.conflict {
                        Text(ru ? "Профиль изменён на двух устройствах. Выберите версию." : "Changes on two devices. Choose a version.")
                        version(original.cache.local.value,local:true)
                        version(other.value,local:false)
                    } else {
                        HStack(spacing:16) {
                            ProfileAvatar(identity:account.session?.account,image:draft.image ?? account.avatar,
                                          palette:palette,size:72,displayName:draft.name)
                            VStack(alignment:.leading,spacing:7) {
                                Button(ru ? "Выбрать фото" : "Choose photo") {picker=true}
                                    .buttonStyle(WorkspaceActionStyle(palette:palette,minimumHeight:32))
                                if draft.photo != nil {
                                    Button(telegram ? (ru ? "Вернуть фото Telegram" : "Restore Telegram photo")
                                           : (ru ? "Убрать фото" : "Remove photo")) {draft.photo=nil;issue=false}
                                        .buttonStyle(.plain).font(.callout)
                                } else {
                                    Text(ru ? "PNG или JPEG до 5 МБ" : "PNG or JPEG up to 5 MB").font(.caption).foregroundStyle(palette.secondary)
                                }
                            }
                        }
                        if issue {Text(ru ? "Не удалось открыть фото. Выберите PNG или JPEG до 5 МБ." : "Choose a valid PNG or JPEG up to 5 MB.").font(.caption)}
                        Divider()
                        field(ru ? "Отображаемое имя" : "Display name",$draft.name)
                        field(ru ? "Никнейм" : "Nickname",$draft.nickname,nick:true)
                        Text(ru ? "Имя до 60 символов. В нике до 32 латинских букв, цифр или знаков подчёркивания. Логин останется прежним."
                                : "Name up to 60 characters. Nickname up to 32 letters (A–Z), digits or _. Sign-in stays the same.")
                            .font(.caption).foregroundStyle(storedDraft.validText ? palette.secondary : palette.ink)
                            .fixedSize(horizontal:false,vertical:true)
                        Button(ru ? "Вернуть значения по умолчанию" : "Restore defaults") {draft=defaults;resetRequested=true;issue=false}
                            .buttonStyle(.plain).font(.callout).foregroundStyle(palette.secondary)
                        Divider()
                        Button {
                            if state.saveProfile(storedDraft,from:original) {dismiss()}
                        } label:{
                            Text(ru ? "Сохранить" : "Save").frame(minWidth:100)
                        }.buttonStyle(WorkspaceActionStyle(palette:palette,emphasized:true,minimumHeight:38))
                          .disabled(!storedDraft.validText || storedDraft==original.cache.local.value || (draft==initialDraft && !resetRequested))
                          .frame(maxWidth:.infinity,alignment:.trailing)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            .padding(.horizontal,28).padding(.vertical,24)
            .frame(maxWidth:836,alignment:.leading).frame(maxWidth:.infinity)
            .background(QuietScrollStyle())
        }.foregroundStyle(palette.ink).background(palette.background)
            .fileImporter(isPresented:$picker,allowedContentTypes:[.jpeg,.png]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do { draft.photo = try ProfileCustomization.photo(from:url); issue = false }
                catch { issue = true }
            }
    }
}

struct ProfileAvatar: View {
    let identity: AccountIdentity?
    var image: CGImage? = nil
    let palette: FocusPalette
    let size: CGFloat
    var displayName: String? = nil

    static func initials(for username: String) -> String {
        let localPart = username.split(separator: "@", maxSplits: 1).first.map(String.init) ?? username
        let words = localPart.split(whereSeparator: { $0 == "_" || $0 == "." || $0 == "-" || $0 == " " })
        if words.count >= 2 {
            return (String(words[0].prefix(1)) + String(words[1].prefix(1))).uppercased()
        }
        let mono = String(words.first?.prefix(2) ?? "").uppercased()
        return mono.isEmpty ? "?" : mono
    }

    var body: some View {
        ZStack {
            Circle().fill(identity == nil ? palette.selected : palette.accent)
            if identity != nil, let image {
                Image(decorative: image, scale: 1)
                    .resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else if let identity {
                let name = displayName ?? ""
                Text(Self.initials(for: name.isEmpty ? identity.username : name))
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
    @Binding var menuOpen: Bool

    var body: some View {
        Button {
            menuOpen.toggle()
        } label: {
            ProfileAvatar(identity: account.session?.account, image: state.displayedPhoto, palette: palette, size: 31, displayName: state.displayedName)
                .frame(width: 40, height: 40)
                .background(state.showsAccountProfile || state.screen == .settings || menuOpen ? palette.selected : .clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment:.bottomTrailing) {
                    if state.proVerified {
                        Text("PRO").font(.system(size:7,weight:.bold)).padding(.horizontal,4).padding(.vertical,2)
                            .background(palette.accent,in:Capsule()).foregroundStyle(palette.buttonInk)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(WorkspaceRowStyle(palette: palette))
        .help(state.text("accountMenuTitle"))
        .accessibilityLabel(state.text("accountMenuTitle"))
        .accessibilityValue(state.displayedName ?? state.text("accountLocal"))
        .accessibilityAddTraits(state.showsAccountProfile || state.screen == .settings ? .isSelected : [])
    }
}

/// Window-local menu. Its clear backdrop consumes outside clicks and the rounded
/// card never extends beyond the WorkspaceView geometry. No NSPopover is created.
struct ProfileMenuOverlay: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    let sidebarWidth: CGFloat
    let availableWidth: CGFloat
    let dismiss: () -> Void
    let select: (ProfileMenuEntry) -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear.contentShape(Rectangle())
                .onTapGesture(perform: dismiss)
                .accessibilityHidden(true)
            ProfileMenuContent(state: state, account: account, palette: palette, select: select)
                .frame(width: max(0, min(252, availableWidth - sidebarWidth - 24)))
                .padding(.leading, sidebarWidth + 8)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .onExitCommand(perform: dismiss)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(state.text("accountMenuTitle"))
        .accessibilityAction(.escape, dismiss)
    }
}

/// Opaque in-window card: identity and independent destinations.
struct ProfileMenuContent: View {
    @ObservedObject var state: AppState
    @ObservedObject var account: AccountController
    let palette: FocusPalette
    let select: (ProfileMenuEntry) -> Void
    @FocusState private var focusedEntry: ProfileMenuEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                ProfileAvatar(identity: account.session?.account, image: state.displayedPhoto, palette: palette, size: 35, displayName: state.displayedName)
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.displayedName ?? state.text("accountMenuGuest"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let nick = state.displayedNickname { Text(nick).font(.caption).foregroundStyle(palette.secondary).lineLimit(1) }
                    Text(account.session.map { session in
                        account.offline ? state.text("accountOffline") :
                        TelegramLoginProvider.matches(session.account.provider) ? "Telegram" :
                        state.text(session.account.provider == "email" ? "accountEmail" : "accountTestMode")
                    } ?? state.text("accountLocal"))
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
                .focused($focusedEntry, equals: entry)
                .accessibilityHint(entry == .general ? Screen.settings.shortcut : "")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.border, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {} // clicks on identity/header stay inside the card
        .shadow(color: .black.opacity(palette.dark ? 0.30 : 0.12), radius: 12, x: 0, y: 4)
        .onAppear { focusedEntry = .profile }
        .onMoveCommand { direction in
            switch direction {
            case .up, .down:
                let entries = ProfileMenuEntry.allCases
                let index = entries.firstIndex(of: focusedEntry ?? .profile) ?? 0
                let offset = direction == .up ? -1 : 1
                focusedEntry = entries[(index + offset + entries.count) % entries.count]
            default: break
            }
        }
        .accessibilityElement(children: .contain)
    }
}
