#if os(tvOS)
import SwiftUI

struct TVSettingsPanel<Rows: View>: View {
    let title: String
    let symbol: String
    let explanation: String
    var search: Binding<String>? = nil
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        HStack(alignment: .top, spacing: 100) {
            VStack(spacing: 56) {
                Image(systemName: symbol)
                    .resizable().scaledToFit().fontWeight(.thin).foregroundStyle(.secondary)
                    .frame(width: 440, height: 440).accessibilityHidden(true)
                Text(explanation)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(5)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 68)
            VStack(spacing: 20) {
                if let search {
                    TVSearchField(prompt: "Пошук", text: search)
                        .padding(.horizontal, 24).accessibilityIdentifier("filter-search")
                }
                List { rows() }
                    .listStyle(.grouped)
                    .contentMargins(.horizontal, 24, for: .scrollContent)
            }
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 52) {
            Text(title).font(.title2.bold()).foregroundStyle(.secondary)
                .padding(.top, 54)
        }
        .ignoresSafeArea(.container, edges: .top)
    }
}

struct SettingsView: View {
    private enum Row {
        case account, appearance, cache, licenses
        var symbol: String {
            switch self {
            case .account: "person.crop.circle"
            case .appearance: "circle.lefthalf.filled"
            case .cache: "internaldrive"
            case .licenses: "doc.text"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @State private var settings = SettingsModel()
    @FocusState private var focus: Row?

    var body: some View {
        TVSettingsPanel(title: "Налады", symbol: (focus ?? .account).symbol, explanation: explanation) {
            Section("Уліковы запіс") {
                if model.session?.authenticated == true {
                    Button("Выйсці", role: .destructive) { Task { await settings.signOut(model) } }
                        .focused($focus, equals: .account)
                } else {
                    NavigationLink("Увайсці") { TVSignInView() }
                        .focused($focus, equals: .account).accessibilityIdentifier("settings-login")
                }
            }
            Section("Праграма") {
                NavigationLink {
                    TVSettingsPanel(title: "Выгляд", symbol: Row.appearance.symbol,
                                    explanation: "Выберыце светлую ці цёмную тэму або выкарыстоўвайце налады Apple TV.") {
                        Picker("Тэма", selection: $appearance) {
                            ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
                        }.pickerStyle(.inline)
                    }
                } label: {
                    LabeledContent("Выгляд", value: appearance.label)
                }
                .focused($focus, equals: .appearance).accessibilityIdentifier("settings-appearance")

                Button("Ачысціць кэш") { Task { await settings.clearCache(model) } }
                    .focused($focus, equals: .cache)
            }
            Section("Пра \(AnibelApp.displayName)") {
                NavigationLink("Ліцэнзіі") { LicenseView() }
                    .focused($focus, equals: .licenses)
                LabeledContent("Версія", value: SettingsModel.version)
            }
        }
        .disabled(settings.busy)
        .overlay { if settings.busy { ProgressView() } }
        .task { await model.refreshSession() }
    }

    private var explanation: String {
        if case .failed(let message) = settings.state { return message }
        switch focus ?? .account {
        case .account:
            if let notice = model.accountNotice { return notice }
            if let username = model.session?.username { return username }
            return "Увайдзіце ў \(AnibelApp.displayName), каб адкрыць сваю калекцыю і захаваць гісторыю праглядаў."
        case .appearance: return "Выберыце тэму праграмы \(AnibelApp.displayName) на гэтай прыладзе."
        case .cache:
            return settings.state == .cacheCleared ? "Кэш ачышчаны." : "Выдаліць часовыя даныя і выявы з гэтай прылады. Гісторыя праглядаў застанецца."
        case .licenses: return "Ліцэнзіі бібліятэк, якія выкарыстоўвае \(AnibelApp.displayName)."
        }
    }
}

struct TVSignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var form = SettingsModel()

    var body: some View {
        @Bindable var form = form
        HStack(spacing: 96) {
            VStack(spacing: 40) {
                Text("Уваход у \(AnibelApp.displayName)").font(.largeTitle.bold())
                Text("Увядзіце імя карыстальніка і пароль ад уліковага запісу \(AnibelApp.displayName).")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                VStack(spacing: 20) {
                    TextField("Імя карыстальніка", text: $form.username)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("login-username")
                    SecureField("Пароль", text: $form.password)
                        .textContentType(.password).accessibilityIdentifier("login-password")
                }.padding(.top, 68)
                VStack {
                    if case .failed(let message) = form.state { Text(message).foregroundStyle(.red) }
                    else if form.busy { ProgressView() }
                }.frame(minHeight: 74)
                Button("Увайсці") {
                    Task {
                        await form.signIn(model)
                        if model.session?.authenticated == true { dismiss() }
                    }
                }.disabled(!form.canSignIn).buttonBorderShape(.capsule)
            }
            .disabled(form.busy)
            .frame(maxWidth: .infinity)
            Image(systemName: "person.crop.circle")
                .resizable().scaledToFit().fontWeight(.ultraLight).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: 600).accessibilityHidden(true)
        }
    }
}
#endif
