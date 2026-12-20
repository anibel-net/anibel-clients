import Foundation
import CAnibelCore

enum JSONValue: Codable, Sendable, Equatable {
    case string(String), number(Double), integer(Int64), unsigned(UInt64), bool(Bool), array([JSONValue]), object([String: JSONValue]), null
    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let v = try? value.decode(Bool.self) { self = .bool(v) }
        else if let v = try? value.decode(Int64.self) { self = .integer(v) }
        else if let v = try? value.decode(UInt64.self) { self = .unsigned(v) }
        else if let v = try? value.decode(Double.self) { self = .number(v) }
        else if let v = try? value.decode(String.self) { self = .string(v) }
        else if let v = try? value.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }
    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let v): try value.encode(v)
        case .number(let v): try value.encode(v)
        case .integer(let v): try value.encode(v)
        case .unsigned(let v): try value.encode(v)
        case .bool(let v): try value.encode(v)
        case .array(let v): try value.encode(v)
        case .object(let v): try value.encode(v)
        case .null: try value.encodeNil()
        }
    }
}

enum CoreCommand: String, CaseIterable, Sendable {
    case continueEpisode, continueChapter, rememberEpisode, addComment, addFavorite, addHistoryRecord
    case capabilities, chapter, chapters, clearCache, clearPlaybackAssets, comments
    case downloadChange, downloadEnqueue, downloadExport, downloads, downloadsResume, downloadsSuspend
    case episodeChoices, episodes, episodesMatrix, favorites, filters, fontAssets, health
    case login, logout, markAs, marks, me, media, mediaKind, mediaList, personalList
    case playbackOpen, playbackReport, profile, profileHub, random, readerOpen, recommendations
    case removeFavorite, removeHistoryRecord, removeMark, resolveEpisode, schedule, search, searchHistory
    case selectTracks, session, setFavorite, setMark, setRating, setToken, setWatched, slider
    case statistics, status, trends, updateProfile, updates, updatesPage, user, version, videoInfo, videoQualities, videoUpscale
}

struct CoreFailure: Error, Decodable, Sendable, LocalizedError {
    let code: String
    let message: String
    var errorDescription: String? {
        switch code {
        case "unauthorized": "Увайдзіце ва ўліковы запіс."
        case "cancelled": "Запыт скасаваны."
        case "not_found": "Даныя не знойдзены."
        case "unsupported": "Гэтая крыніца пакуль не падтрымліваецца ў праграме Apple."
        case "subtitles": "Не ўдалося адкрыць субцітры."
        default: "Не ўдалося выканаць запыт. Паспрабуйце яшчэ раз."
        }
    }
}

private struct CoreRequest: Encodable {
    let id: Int64
    let op: String
    let args: [String: JSONValue]
    let cache: String
}

private struct CoreResponse<Value: Decodable>: Decodable {
    let id: Int64
    let ok: Bool
    let value: Value?
    let error: CoreFailure?
}

private final class RequestCancellation: @unchecked Sendable {
    private enum State { case waiting(Bool), running(Int64, Int64), finished }
    private let lock = NSLock()
    private var state = State.waiting(false)
    func bind(handle: Int64, id: Int64) {
        lock.withLock {
            if case .waiting(let cancelled) = state {
                if cancelled { anibel_core_cancel(handle, id); state = .finished }
                else { state = .running(handle, id) }
            }
        }
    }
    func cancel() {
        lock.withLock {
            switch state {
            case .waiting: state = .waiting(true)
            case .running(let handle, let id):
                anibel_core_cancel(handle, id)
                state = .finished
            case .finished: break
            }
        }
    }
    func finish() { lock.withLock { state = .finished } }
}

// The lock protects reservation and queue insertion together. The serial worker
// orders shutdown after every accepted call. Cancellation never waits for it.
final class CoreClient: @unchecked Sendable {
    private enum State { case open(Int64), closing([CheckedContinuation<Void, Never>]), closed }
    private let lock = NSLock()
    private let worker = DispatchQueue(label: "net.anibel.core", qos: .userInitiated)
    private var state: State
    private var nextID: Int64 = 0
    private init(handle: Int64) { state = .open(handle) }

    static func open(directory: URL, baseURL: String? = nil, videoBaseURL: String? = nil) async throws -> CoreClient {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    var config: [String: JSONValue] = ["dataDir": .string(directory.path)]
                    if let baseURL { config["baseUrl"] = .string(baseURL) }
                    if let videoBaseURL { config["videoBaseUrl"] = .string(videoBaseURL) }
                    let data = try JSONEncoder().encode(config)
                    let handle = String(decoding: data, as: UTF8.self).withCString { anibel_core_init($0) }
                    guard handle > 0 else { throw CoreFailure(code: "storage", message: "Core startup failed") }
                    continuation.resume(returning: CoreClient(handle: handle))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func call<Value: Decodable & Sendable>(_ command: CoreCommand, _ args: [String: JSONValue] = [:], reload: Bool = false, as: Value.Type = Value.self) async throws -> Value {
        let cancellation = RequestCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    do {
                        guard case .open(let handle) = state else { throw CoreFailure(code: "closed", message: "Core is closed") }
                        let (id, overflow) = nextID.addingReportingOverflow(1)
                        guard !overflow else { throw CoreFailure(code: "capacity", message: "Request IDs exhausted") }
                        let data = try JSONEncoder().encode(CoreRequest(id: id, op: command.rawValue, args: args, cache: reload ? "reload" : "default"))
                        guard anibel_core_request_begin(handle, id) == 1 else { throw CoreFailure(code: "busy", message: "Core is busy") }
                        nextID = id
                        cancellation.bind(handle: handle, id: id)
                        worker.async {
                            defer { cancellation.finish() }
                            do {
                                let pointer = String(decoding: data, as: UTF8.self).withCString { anibel_core_call(handle, $0) }
                                guard let pointer else { throw CoreFailure(code: "internal", message: "Empty core response") }
                                defer { anibel_core_free(pointer) }
                                let bytes = Data(bytes: pointer, count: strlen(pointer))
                                let response = try JSONDecoder().decode(CoreResponse<Value>.self, from: bytes)
                                guard response.id == id else { throw CoreFailure(code: "protocol", message: "Response ID mismatch") }
                                guard response.ok, let value = response.value else {
                                    throw response.error ?? CoreFailure(code: "protocol", message: "Missing response value")
                                }
                                continuation.resume(returning: value)
                            } catch { continuation.resume(throwing: error) }
                        }
                    } catch { cancellation.finish(); continuation.resume(throwing: error) }
                }
            }
        } onCancel: { cancellation.cancel() }
    }

    func close() async {
        await withCheckedContinuation { continuation in
            lock.withLock {
                switch state {
                case .closed: continuation.resume()
                case .closing(var waiters): waiters.append(continuation); state = .closing(waiters)
                case .open(let handle):
                    state = .closing([continuation])
                    worker.async {
                        anibel_core_shutdown(handle)
                        let waiters = self.lock.withLock {
                            guard case .closing(let waiters) = self.state else { return [CheckedContinuation<Void, Never>]() }
                            self.state = .closed
                            return waiters
                        }
                        for waiter in waiters { waiter.resume() }
                    }
                }
            }
        }
    }

    deinit {
        if case .open(let handle) = state { worker.async { anibel_core_shutdown(handle) } }
    }
}
