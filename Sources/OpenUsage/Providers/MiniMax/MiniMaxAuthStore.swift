import Foundation

struct MiniMaxAuth: Hashable, Sendable {
    var apiKey: String
}

enum MiniMaxAuthError: Error, LocalizedError, Equatable {
    case missingKey
    case invalidKey
    case saveFailed
    case deleteFailed

    init(_ failure: UserAPIKeyStore.Failure) {
        switch failure {
        case .missingKey: self = .missingKey
        case .saveFailed: self = .saveFailed
        case .deleteFailed: self = .deleteFailed
        }
    }

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "No MiniMax API key. Set MINIMAX_API_KEY or add it to ~/.config/openusage/minimax.json."
        case .invalidKey:
            return "MiniMax API key invalid. Check your Coder Plan key at platform.minimax.io."
        case .saveFailed:
            return "Couldn't save the MiniMax API key."
        case .deleteFailed:
            return "Couldn't remove the saved MiniMax API key."
        }
    }
}

/// Reads a MiniMax Coder/Token Plan Subscription Key already on the machine. Like Z.ai and OpenRouter,
/// MiniMax has no companion CLI that stashes a credential in a known spot, so the key comes from an
/// environment variable or a small config file. A GUI app launched from Finder/Dock doesn't inherit the
/// interactive shell environment, so `ProcessEnvironmentReader` captures the login shell's environment at
/// launch — meaning an env var exported in a shell profile is honored even in a packaged build; the
/// config file remains the explicit path.
struct MiniMaxAuthStore: Sendable {
    static let configPaths = [
        "~/.config/openusage/minimax.json",
        "~/.config/minimax/key.json"
    ]
    static let environmentNames = ["MINIMAX_API_KEY"]

    private let store: UserAPIKeyStore

    init(
        files: TextFileAccessing = LocalTextFileAccessor(),
        environment: EnvironmentReading = ProcessEnvironmentReader()
    ) {
        store = UserAPIKeyStore(
            configPaths: Self.configPaths,
            environmentNames: Self.environmentNames,
            files: files,
            environment: environment,
            makeError: { MiniMaxAuthError($0) }
        )
    }

    func loadAPIKey() -> MiniMaxAuth? { store.loadKey().map(MiniMaxAuth.init(apiKey:)) }
    func currentAPIKey() -> String? { store.loadKey() }
    func keyStatus() -> APIKeyStatus { store.keyStatus() }
    func saveAPIKey(_ key: String) throws { try store.saveKey(key) }
    func deleteAPIKey() throws { try store.deleteKey() }
}
