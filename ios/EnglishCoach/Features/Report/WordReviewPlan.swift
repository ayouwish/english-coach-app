import Foundation

/// 单词复习计划的一条记录（SM-2 简化版，本地排期）。
struct WordReviewEntry: Codable, Sendable, Equatable, Identifiable {
    var id: String { word }
    let word: String
    /// 中文/音标等辅助信息（可选，来自错音本卡片）。
    var hint: String
    var ease: Double
    var intervalDays: Double
    var reps: Int
    var lapses: Int
    var dueAt: Date
    var lastGrade: String

    init(
        word: String,
        hint: String = "",
        ease: Double = 2.5,
        intervalDays: Double = 0,
        reps: Int = 0,
        lapses: Int = 0,
        dueAt: Date = Date(),
        lastGrade: String = ""
    ) {
        self.word = word
        self.hint = hint
        self.ease = ease
        self.intervalDays = intervalDays
        self.reps = reps
        self.lapses = lapses
        self.dueAt = dueAt
        self.lastGrade = lastGrade
    }
}

/// 单词复习排期与本地持久化。
///
/// - 排期：SM-2 简化版三档（again / hard / good，与错音本一致）：
///   again → 10 分钟后重来；hard → ×1.2（至少半天）；good → ×ease（首次 1 天）；
/// - 上限：`maxEntries` 条，按到期时间保留最近的，避免无限增长；
/// - 存储：`UserDefaults` 里按用户隔离的 JSON（与 `PracticeCursorStore` 同思路，
///   轻量、不需要文件迁移；退出登录时由 `SessionStore` 清用户级缓存）。
@MainActor
enum WordReviewPlanStore {
    static let maxEntries = 300

    private static func key(userId: String) -> String {
        "word_review_plan|\(userId)"
    }

    static func load(userId: String) -> [WordReviewEntry] {
        guard let data = UserDefaults.standard.data(forKey: key(userId: userId)) else { return [] }
        do {
            return try JSONDecoder().decode([WordReviewEntry].self, from: data)
        } catch {
            return []
        }
    }

    static func save(_ entries: [WordReviewEntry], userId: String) {
        let trimmed = Array(
            entries
                .sorted { $0.dueAt < $1.dueAt }
                .prefix(maxEntries)
        )
        guard let data = try? JSONEncoder().encode(trimmed) else { return }
        UserDefaults.standard.set(data, forKey: key(userId: userId))
    }

    static func clear(userId: String) {
        UserDefaults.standard.removeObject(forKey: key(userId: userId))
    }

    /// 把错音本里的高频错词补进计划（已在计划里的词不重复、不重置排期）。
    static func seed(
        words: [(word: String, hint: String)],
        into entries: inout [WordReviewEntry]
    ) {
        let existing = Set(entries.map { $0.word.lowercased() })
        for item in words where !item.word.isEmpty {
            let lowered = item.word.lowercased()
            guard !existing.contains(lowered) else { continue }
            entries.append(WordReviewEntry(word: item.word, hint: item.hint, dueAt: Date()))
        }
    }

    /// 应用一次评分，返回更新后的记录。
    static func grade(
        _ entry: WordReviewEntry,
        grade: WordReviewGrade,
        now: Date = Date()
    ) -> WordReviewEntry {
        var updated = entry
        updated.reps += 1
        updated.lastGrade = grade.rawValue

        switch grade {
        case .again:
            updated.lapses += 1
            updated.ease = max(1.3, updated.ease - 0.2)
            updated.intervalDays = 0
            updated.dueAt = now.addingTimeInterval(10 * 60)
        case .hard:
            updated.ease = max(1.3, updated.ease - 0.05)
            updated.intervalDays = max(0.5, updated.intervalDays * 1.2)
            updated.dueAt = now.addingTimeInterval(updated.intervalDays * 86_400)
        case .good:
            updated.intervalDays = updated.intervalDays < 1 ? 1 : updated.intervalDays * updated.ease
            updated.dueAt = now.addingTimeInterval(updated.intervalDays * 86_400)
        }
        return updated
    }

    static func dueText(_ entry: WordReviewEntry, now: Date = Date()) -> String {
        let seconds = entry.dueAt.timeIntervalSince(now)
        if seconds <= 0 { return "现在到期" }
        if seconds < 3600 { return "\(max(1, Int(seconds / 60))) 分钟后" }
        let days = seconds / 86_400
        if days < 1 { return "今天晚些时候" }
        if days < 2 { return "明天" }
        return "\(Int(days.rounded())) 天后"
    }
}

/// 单词复习的三档自评（与错音本一致：again / hard / good）。
enum WordReviewGrade: String, CaseIterable, Sendable {
    case again
    case hard
    case good

    var title: String {
        switch self {
        case .again: return "不认识"
        case .hard: return "有点难"
        case .good: return "认识"
        }
    }

    var shortTitle: String {
        switch self {
        case .again: return "😵 不认识"
        case .hard: return "🤔 有点难"
        case .good: return "😄 认识"
        }
    }

    var accessibilityHint: String {
        switch self {
        case .again: return "10 分钟后再出现"
        case .hard: return "明天再复习"
        case .good: return "按记忆曲线拉长间隔"
        }
    }
}
