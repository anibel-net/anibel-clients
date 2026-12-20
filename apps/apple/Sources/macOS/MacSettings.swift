#if os(macOS)
import SwiftUI

struct MacSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @State private var settings = SettingsModel()
    @State private var signingIn = false
    @State private var licenses = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    AccountAvatar(address: model.session?.avatar, name: model.session?.username, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.session?.username ?? AnibelApp.displayName).font(.headline)
                        Text(model.session?.authenticated == true ? "Ваш уліковы запіс" : "Калекцыя і гісторыя прагляду")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.session?.authenticated == true {
                        Button("Выйсці") { Task { await settings.signOut(model) } }
                    } else {
                        Button("Увайсці…") { signingIn = true }
                    }
                }
                if let notice = model.accountNotice { Text(notice).foregroundStyle(.secondary) }
            }
            Section {
                Picker("Выгляд", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented).fixedSize()
                LabeledContent("Кэш") {
                    if settings.state == .cacheCleared {
                        Label("Ачышчаны", systemImage: "checkmark").foregroundStyle(.secondary)
                    }
                    Button("Ачысціць") { Task { await settings.clearCache(model) } }
                }
            }
            Section {
                LabeledContent(AnibelApp.displayName + " " + SettingsModel.version) {
                    Button("Ліцэнзіі…") { licenses = true }
                }
            }
            if case .failed(let message) = settings.state { Text(message).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .frame(width: 470, height: 252)
        .navigationTitle("Налады")
        .disabled(settings.busy || model.core == nil)
        .sheet(isPresented: $signingIn) { MacSignIn() }
        .sheet(isPresented: $licenses) {
            NavigationStack {
                LicenseView().toolbar {
                    Button("Гатова") { licenses = false }.keyboardShortcut(.cancelAction)
                }
            }.frame(width: 600, height: 460)
        }
        .task { await model.refreshSession() }
    }
}

struct MacSignIn: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var settings = SettingsModel()
    @FocusState private var usernameFocused: Bool

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Уваход у " + AnibelApp.displayName).font(.title2.bold())
                    Text("Калекцыя і гісторыя на ўсіх прыладах.").foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("Імя карыстальніка").gridColumnAlignment(.trailing)
                    TextField(text: $settings.username, prompt: Text("")) { Text("Імя карыстальніка") }
                        .textContentType(.username).focused($usernameFocused)
                }
                GridRow {
                    Text("Пароль")
                    SecureField(text: $settings.password, prompt: Text("")) { Text("Пароль") }.textContentType(.password)
                }
            }.labelsHidden().controlSize(.large).disabled(settings.busy)
            if case .failed(let message) = settings.state { Text(message).foregroundStyle(.red) }
            HStack {
                if settings.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Скасаваць") { dismiss() }.keyboardShortcut(.cancelAction).disabled(settings.busy)
                Button("Увайсці") {
                    Task {
                        await settings.signIn(model)
                        if model.session?.authenticated == true { dismiss() }
                    }
                }.keyboardShortcut(.defaultAction).disabled(!settings.canSignIn)
            }
        }
        .padding(24).frame(width: 422)
        .interactiveDismissDisabled(settings.busy)
        .onAppear { usernameFocused = true }
    }
}
#endif
