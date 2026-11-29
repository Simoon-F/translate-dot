import Foundation

struct SessionHistoryEntry: Identifiable, Equatable {
    let id: UUID
    let original: String
    let result: TranslationResult
    let direction: QuickTranslationDirection?
    let engine: String
    let date: Date
}

struct SessionHistory {
    static let limit = 20
    private(set) var entries: [SessionHistoryEntry] = []

    mutating func append(original: String, result: TranslationResult, direction: QuickTranslationDirection?, engine: String) {
        entries.removeAll {
            $0.original == original && $0.result.sourceLanguage == result.sourceLanguage
                && $0.result.targetLanguage == result.targetLanguage
        }
        entries.insert(SessionHistoryEntry(id: UUID(), original: original, result: result,
                                          direction: direction, engine: engine, date: .now), at: 0)
        entries = Array(entries.prefix(Self.limit))
    }

    mutating func clear() { entries.removeAll() }
}

/// Session-only counters. Neither text nor screenshots are included.
struct SessionMetrics {
    private(set) var requests = 0
    private(set) var successes = 0
    private(set) var failures = 0
    private(set) var cancellations = 0
    private var preparationRequests: Set<UUID> = []
    private(set) var durations: [Double] = []
    private var started: Set<UUID> = []
    private var finished: Set<UUID> = []

    mutating func start(_ request: TranslationRequest) {
        guard started.insert(request.id).inserted else { return }
        requests += 1
    }

    mutating func finish(_ request: TranslationRequest, succeeded: Bool) {
        guard started.contains(request.id), finished.insert(request.id).inserted else { return }
        if succeeded {
            successes += 1
            let duration = request.createdAt.duration(to: .now).components
            if !preparationRequests.contains(request.id) {
                durations.append(Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
            }
        } else { failures += 1 }
    }

    mutating func cancel(_ request: TranslationRequest) {
        guard started.contains(request.id), finished.insert(request.id).inserted else { return }
        cancellations += 1
    }
    mutating func excludePreparationLatency(_ request: TranslationRequest) { preparationRequests.insert(request.id) }

    var medianSeconds: Double? {
        guard !durations.isEmpty else { return nil }
        let sorted = durations.sorted()
        return sorted[sorted.count / 2]
    }
}
