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
