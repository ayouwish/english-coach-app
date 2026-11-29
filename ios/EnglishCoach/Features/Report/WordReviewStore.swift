import Foundation
import Observation

/// 单词复习计划状态：错音本的高频错词 + 本地间隔重复排期。
///
/// 不新增后端接口：词表来自 `GET /review`（`word_level_errors` 与卡片里的 `practice_words`），
/// 排期与档位记录只存在本机（`WordReviewPlanStore`）。
@MainActor
@Observable
final class WordReviewStore {
    enum Phase: Equatable {
        case idle
        case loading
        case reviewing
        case finished
        case failed(UIMessage)
    }

    let services: AppServices
    let audio: AudioCoordinator
    let session: SessionStore

    private(set) var phase: Phase = .idle
    private(set) var entries: [WordReviewEntry] = []
    /// 本次会话的复习队列（进入时按到期时间排序，最多 `sessionLimit` 个）。
    private(set) var queue: [WordReviewEntry] = []
    private(set) var queueIndex = 0
    private(set) var reviewedCount = 0
    private(set) var totalDueAtStart = 0
    private(set) var isPlayingWord = false
    private(set) var errorMessage: UIMessage?
    private(set) var lastGradeNotice = ""
    private(set) var ipaText = ""

    let sessionLimit = 20

    init(services: AppServices, audio: AudioCoordinator, session: SessionStore) {
        self.services = services
        self.audio = audio
        self.session = session
    }

    var isChild: Bool { session.isChild }
    var caps: RoleCapabilities { session.capabilities }
    var userId: String { session.user?.id ?? "" }

    var current: WordReviewEntry? {
        guard queue.indices.contains(queueIndex) else { return nil }
        return queue[queueIndex]
    }

    var progressText: String {
        guard !queue.isEmpty else { return "" }
        return "\(min(queueIndex + 1, queue.count)) / \(queue.count)"
    }

    var dueCount: Int {
        let now = Date()
        return entries.filter { $0.dueAt <= now }.count
    }

    var totalCount: Int { entries.count }

    var scheduledText: String {
        "计划 \(totalCount) 个词 · 现在该复习 \(dueCount) 个"
    }

    // MARK: - 加载

    func load() async {
        guard phase != Phase.loading else { return }
        phase = .loading
        errorMessage = nil
        defer { if phase == .loading { phase = .idle } }
        do {
            let response = try await services.stats.review(limit: 40)
            var plan = WordReviewPlanStore.load(userId: userId)
            WordReviewPlanStore.seed(words: seedWords(from: response), into: &plan)
            WordReviewPlanStore.save(plan, userId: userId)
            entries = plan.sorted { $0.dueAt < $1.dueAt }
            phase = .idle
        } catch {
            errorMessage = ErrorMapper.message(for: error, isChild: isChild)
            phase = .failed(errorMessage ?? UIMessage.silent())
        }
    }

    /// 词表来源：① 高频错词；② 卡片里的练习词（音素卡片自带 3–4 个词）。
    private func seedWords(from response: ReviewResponseDTO) -> [(word: String, hint: String)] {
        var result: [(word: String, hint: String)] = []
        var seen: Set<String> = []
        for item in response.wordLevelErrors ?? [] {
            let word = (item.word ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, !seen.contains(word.lowercased()) else { continue }
            seen.insert(word.lowercased())
            var hint = "\(item.count ?? 0) 次"
            if let avg = item.avgScore {
                hint += " · \(EcFormat.scoreText(avg)) 分"
            }
            result.append((word, hint))
        }
        for card in response.dueCards ?? [] {
            let hint = (card.label ?? "").isEmpty ? (card.hintKey ?? "") : (card.label ?? "")
            for raw in card.practiceWords ?? [] {
                let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !word.isEmpty, !seen.contains(word.lowercased()) else { continue }
                seen.insert(word.lowercased())
                result.append((word, hint))
            }
        }
        return result
    }

    // MARK: - 复习会话

    func startSession() {
        let now = Date()
        let due = entries
            .filter { $0.dueAt <= now }
            .sorted { $0.dueAt < $1.dueAt }
            .prefix(sessionLimit)
        queue = Array(due)
        queueIndex = 0
        reviewedCount = 0
        totalDueAtStart = queue.count
        lastGradeNotice = ""
        errorMessage = nil
        ipaText = ""
        phase = queue.isEmpty ? .finished : .reviewing
    }

    func startAgain() {
        startSession()
    }

    /// 听这个词的发音（TTS，慢速；孩子默认更慢的语速）。
    func playWord() async {
        guard let word = current?.word, !word.isEmpty, !isPlayingWord else { return }
        isPlayingWord = true
        defer { isPlayingWord = false }
        do {
            let data = try await services.practice.synthesize(
                text: word,
                rate: isChild ? .slow : .normal,
                voice: nil,
                format: .wav
            )
            try await audio.play(data: data, formatHint: "wav")
        } catch {
            errorMessage = ErrorMapper.message(for: error, isChild: isChild)
        }
    }

    /// 查音标（仅成人；儿童不显示）。
    func loadIPAIfNeeded() async {
        guard !isChild, ipaText.isEmpty, let word = current?.word, !word.isEmpty else { return }
        guard let dto = try? await services.dictionary.wordIpa(word: word) else { return }
        let ipa = (dto.ipa ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ipa.isEmpty else { return }
        ipaText = "/\(ipa)/"
    }

    /// 提交一次自评：按 SM-2 简化版更新本地排期，然后进入下一个词。
    func grade(_ grade: WordReviewGrade) {
        guard let entry = current else { return }
        let updated = WordReviewPlanStore.grade(entry, grade: grade)
        if let index = entries.firstIndex(where: { $0.word == entry.word }) {
            entries[index] = updated
        } else {
            entries.append(updated)
        }
        WordReviewPlanStore.save(entries, userId: userId)
        reviewedCount += 1
        lastGradeNotice = "「\(entry.word)」下次复习：\(WordReviewPlanStore.dueText(updated))"
        queueIndex += 1
        ipaText = ""
        if queueIndex >= queue.count {
            phase = .finished
        }
    }

    func skipSession() {
        phase = entries.isEmpty ? .finished : .idle
    }

    /// 重置本地排期（家长/本人在设置里用；孩子页面不提供）。
    func resetPlan() {
        WordReviewPlanStore.clear(userId: userId)
        entries = []
        queue = []
        queueIndex = 0
        phase = .idle
    }
}
