import Foundation
import Observation

@MainActor @Observable
final class SettingsModel {
    enum State: Equatable {
        case idle, busy, cacheCleared, failed(String)
    }
    private(set) var state = State.idle
    var username = ""
    var password = ""
    var busy: Bool { state == .busy }
    var canSignIn: Bool { !busy && !trimmedUsername.isEmpty && !password.isEmpty }
    private var trimmedUsername: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–" }

    func signIn(_ model: AppModel) async {
        guard canSignIn else { return }
        await perform {
            try await model.login(username: trimmedUsername, password: password)
            password = ""
            return .idle
        }
    }

    func signOut(_ model: AppModel) async {
        await perform {
            try await model.logout()
            return .idle
        }
    }

    func clearCache(_ model: AppModel) async {
        guard let core = model.core else { return }
        await perform {
            let _: CoreStatus = try await core.call(.clearCache)
            ImageLoading.session.configuration.urlCache?.removeAllCachedResponses()
            return .cacheCleared
        }
    }

    private func perform(_ action: () async throws -> State) async {
        guard !busy else { return }
        state = .busy
        do { state = try await action() }
        catch { state = .failed(error.localizedDescription) }
    }
}
