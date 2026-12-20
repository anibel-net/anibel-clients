import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var failure: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 18) {
                    AccountAvatar(address: model.session?.avatar, name: model.session?.username, size: 64)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.session?.authenticated == true ? model.session?.username ?? "Anibel" : "Anibel").font(.title3.bold())
                        Text(model.session?.authenticated == true ? "Ваш уліковы запіс" : "Увайдзіце, каб захаваць калекцыю і гісторыю").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(.primary.opacity(0.06), in: .rect(cornerRadius: 24))
                if model.session?.authenticated != true {
                    VStack(spacing: 16) {
                        TextField("Імя карыстальніка", text: $username)
                            #if os(iOS) || os(tvOS)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            #endif
                            .textContentType(.username).disabled(busy)
                        Divider()
                        SecureField("Пароль", text: $password).textContentType(.password).disabled(busy)
                        Button("Увайсці") {
                            run { try await model.login(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password); password = "" }
                        }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                            .disabled(busy || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                    }.padding(20).background(.primary.opacity(0.06), in: .rect(cornerRadius: 24))
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                if let notice = model.accountNotice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                VStack(spacing: 18) {
                    NavigationLink {
                        Form {
                            Picker("Тэма", selection: $appearance) { ForEach(AppAppearance.allCases) { Text($0.label).tag($0) } }
                                .pickerStyle(.inline)
                        }.navigationTitle("Выгляд").inlinePageTitle().softScrollEdges()
                    } label: {
                        HStack { Label("Выгляд", systemImage: "circle.lefthalf.filled"); Spacer(); Text(appearance.label).foregroundStyle(.secondary); Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary) }
                    }.buttonStyle(.plain)
                    Divider()
                    Button { run {
                        let _: CoreStatus? = try await model.core?.call(.clearCache)
                        ImageLoading.session.configuration.urlCache?.removeAllCachedResponses()
                    } } label: {
                        HStack { Label("Ачысціць кэш", systemImage: "externaldrive"); Spacer() }
                    }.buttonStyle(.plain).disabled(busy)
                }.padding(20).background(.primary.opacity(0.06), in: .rect(cornerRadius: 24))
                VStack(spacing: 18) {
                    HStack { Label("Версія", systemImage: "info.circle"); Spacer(); Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0").foregroundStyle(.secondary) }
                    Divider()
                    NavigationLink { LicenseView() } label: {
                        HStack { Label("Ліцэнзіі", systemImage: "doc.text"); Spacer(); Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary) }
                    }.buttonStyle(.plain)
                }.padding(20).background(.primary.opacity(0.06), in: .rect(cornerRadius: 24))
                if model.session?.authenticated == true {
                    Button("Выйсці", role: .destructive) { run { try await model.logout() } }
                        .frame(maxWidth: .infinity).padding(20).background(.primary.opacity(0.06), in: .rect(cornerRadius: 24)).disabled(busy)
                }
            }.padding(20).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        .navigationTitle("Уліковы запіс").inlinePageTitle().softScrollEdges()
        .overlay { if busy { ProgressView().padding(20).background(.regularMaterial, in: .rect(cornerRadius: 16)).accessibilityLabel("Выконваецца…") } }
        .task { await model.refreshSession() }
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            do { try await action() } catch { failure = error.localizedDescription }
        }
    }
}

private struct LicenseView: View {
    private let files = ["ThirdPartyNotices", "License-libass", "License-libunibreak", "License-freetype", "License-fribidi", "License-harfbuzz", "License-mpvkit"]
    var body: some View {
        List(files, id: \.self) { name in
            NavigationLink(name.replacingOccurrences(of: "License-", with: "")) {
                ScrollView {
                    Text(contents(name)).font(.system(.caption, design: .monospaced)).padding()
                        #if !os(tvOS)
                        .textSelection(.enabled)
                        #endif
                }.navigationTitle(name).inlinePageTitle().softScrollEdges()
            }
        }.navigationTitle("Ліцэнзіі").inlinePageTitle().softScrollEdges()
    }
    private func contents(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource:name, withExtension:"txt"), let value = try? String(contentsOf:url, encoding:.utf8) else { return "Не ўдалося адкрыць тэкст ліцэнзіі." }
        return value
    }
}
