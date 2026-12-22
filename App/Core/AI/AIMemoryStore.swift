import Foundation
import Observation

enum AIMemoryCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case training = "Training"
    case sleep = "Schlaf"
    case health = "Gesundheit"
    case profile = "Profil"
    case preference = "Vorliebe"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .training: return "figure.run"
        case .sleep: return "moon.zzz.fill"
        case .health: return "heart.text.square"
        case .profile: return "person.fill"
        case .preference: return "slider.horizontal.3"
        }
    }
}

struct AIMemoryItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var text: String
    var category: AIMemoryCategory
    let createdAt: Date

    init(id: UUID = UUID(), text: String, category: AIMemoryCategory = .training, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.category = category
        self.createdAt = createdAt
    }
}

/// Persistent local store of user coaching facts so Gemini remembers personal goals,
/// injuries, preferences, and baseline notes across sessions.
@MainActor
@Observable
final class AIMemoryStore {
    static let shared = AIMemoryStore()

    private static let storageKey = "h10.aiMemoryItems"
    private static let maxItems = 40

    private(set) var items: [AIMemoryItem] = []

    private init() {
        load()
    }

    @discardableResult
    func add(_ rawText: String, category: AIMemoryCategory = .training) -> Bool {
        let cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 3 else { return false }
        let normalized = cleaned.lowercased()
        if items.contains(where: { $0.text.lowercased() == normalized }) {
            return false
        }
        items.insert(AIMemoryItem(text: cleaned, category: category), at: 0)
        if items.count > Self.maxItems {
            items = Array(items.prefix(Self.maxItems))
        }
        save()
        return true
    }

    /// Merges restored backup memories preserving original `id` and `createdAt`, sorted newest-first.
    @discardableResult
    func mergeRestored(_ restored: [AIMemoryItem]) -> Int {
        var existingTexts = Set(items.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var addedCount = 0
        for item in restored {
            let cleaned = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleaned.count >= 3 else { continue }
            let normalized = cleaned.lowercased()
            guard !existingTexts.contains(normalized) else { continue }
            existingTexts.insert(normalized)
            items.append(AIMemoryItem(id: item.id, text: cleaned, category: item.category, createdAt: item.createdAt))
            addedCount += 1
        }
        if addedCount > 0 {
            items.sort { $0.createdAt > $1.createdAt }
            if items.count > Self.maxItems {
                items = Array(items.prefix(Self.maxItems))
            }
            save()
        }
        return addedCount
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    func clearAll() {
        items = []
        save()
    }

    func formattedForPrompt() -> String {
        guard !items.isEmpty else { return "" }
        var lines: [String] = ["=== PERSÖNLICHES KI-GEDÄCHTNIS (vom Nutzer gespeichert) ==="]
        for item in items {
            lines.append("- [\(item.category.rawValue)] \(item.text)")
        }
        return lines.joined(separator: "\n")
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([AIMemoryItem].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

/// Parses optional `[MERKEN: ...]` lines emitted by Gemini when the user shares
/// new lasting personal facts, returning cleaned reply text + extracted facts.
enum AIMemoryParser {
    struct ParseResult: Equatable, Sendable {
        let cleanedText: String
        let extractedFacts: [String]
    }

    static func parse(reply: String) -> ParseResult {
        var keptLines: [String] = []
        var facts: [String] = []
        let lines = reply.components(separatedBy: .newlines)

        for line in lines {
            var normalized = line.trimmingCharacters(in: .whitespaces)
            // Strip optional markdown bullet or bold wrappers Gemini sometimes adds around [MERKEN: ...]
            if normalized.hasPrefix("- ") || normalized.hasPrefix("* ") || normalized.hasPrefix("• ") {
                normalized = String(normalized.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            if normalized.hasPrefix("**") && normalized.hasSuffix("**") && normalized.count >= 4 {
                normalized = String(normalized.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
            }
            if normalized.uppercased().hasPrefix("[MERKEN:") && normalized.hasSuffix("]") {
                let startIdx = normalized.index(normalized.startIndex, offsetBy: 8)
                let endIdx = normalized.index(before: normalized.endIndex)
                if startIdx < endIdx {
                    let fact = String(normalized[startIdx..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if fact.count >= 3 {
                        facts.append(fact)
                    }
                }
            } else {
                keptLines.append(line)
            }
        }

        let cleaned = keptLines
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return ParseResult(cleanedText: cleaned, extractedFacts: facts)
    }
}
