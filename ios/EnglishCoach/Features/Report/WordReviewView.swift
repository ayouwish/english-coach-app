import SwiftUI

/// 单词复习计划（路由 `.wordReview`）：错音本高频错词 + 本地间隔重复排期。
///
/// 交互：一次一个词 → 🔊 听发音 → 三档自评（不认识 / 有点难 / 认识）→ 下一个；
/// 完成后显示本次复习数量与下次到期时间。排期只存本机，不上传。
struct WordReviewView: View {
    private let services: AppServices
    private let audio: AudioCoordinator

    @Environment(SessionStore.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.roleCapabilities) private var caps

    @State private var store: WordReviewStore?

    init(services: AppServices, audio: AudioCoordinator) {
        self.services = services
        self.audio = audio
    }

    var body: some View {
        Group {
            if let store {
                content(store)
            } else {
                LoadingBlock(text: "正在整理单词计划…")
            }
        }
        .background(Tokens.Colors.canvas.ignoresSafeArea())
        .navigationTitle("单词复习")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if store == nil {
                let created = WordReviewStore(services: services, audio: audio, session: session)
                store = created
                await created.load()
            }
        }
        .onDisappear {
            Task { await audio.stopPlayback() }
        }
    }

    @ViewBuilder
    private func content(_ store: WordReviewStore) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s16) {
                headerCard(store)

                switch store.phase {
                case .loading:
                    LoadingBlock(text: "正在取错词…")
                case .failed(let message):
                    ErrorStateView(
                        title: message.title,
                        message: message.body ?? "",
                        retryTitle: "重试",
                        onRetry: { Task { await store.load() } }
                    )
                case .reviewing:
                    if let entry = store.current {
                        wordCard(store, entry)
                        gradeButtons(store)
                    }
                case .finished:
                    finishedCard(store)
                case .idle:
                    idleCard(store)
                }

                if let error = store.errorMessage, store.phase != .failed(error) {
                    InlineErrorView(message: error.body ?? error.title)
                }

                Text("说明：单词计划只存在这台设备上；排期用简化 SM-2（不认识 10 分钟后再来，认识就按记忆曲线拉长间隔）。")
                    .font(AppFont.micro(caps))
                    .foregroundStyle(Tokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Tokens.Spacing.pageMargin(isChild: caps.isChild))
            .padding(.vertical, Tokens.Spacing.s16)
            .contentColumn()
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - 头部

    private func headerCard(_ store: WordReviewStore) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s4) {
            Text(caps.isChild ? "📅 我的单词小复习" : "📅 单词复习计划")
                .font(AppFont.title(caps))
                .foregroundStyle(Tokens.Colors.textPrimary)
            Text(store.totalCount == 0 ? "还没有可以复习的词，先去错音本读几句吧" : store.scheduledText)
                .font(AppFont.caption(caps))
                .foregroundStyle(Tokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !store.lastGradeNotice.isEmpty {
                Text(store.lastGradeNotice)
                    .font(AppFont.micro(caps))
                    .foregroundStyle(Tokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Tokens.Spacing.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: - 复习卡

    private func wordCard(_ store: WordReviewStore, _ entry: WordReviewEntry) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s12) {
            HStack(spacing: Tokens.Spacing.s8) {
                Text(store.progressText)
                    .font(AppFont.micro(caps).weight(.semibold).monospacedDigit())
                    .foregroundStyle(Tokens.Colors.textSecondary)
                Spacer(minLength: 0)
                if !entry.hint.isEmpty {
                    Text(entry.hint)
                        .font(AppFont.micro(caps))
                        .foregroundStyle(Tokens.Colors.textTertiary)
                        .lineLimit(1)
                }
            }

            Text(entry.word)
                .font(AppFont.sentence(caps))
                .foregroundStyle(Tokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if !store.ipaText.isEmpty {
                Text(store.ipaText)
                    .font(AppFont.ipa)
                    .foregroundStyle(Tokens.Colors.textSecondary)
            }

            HStack(spacing: Tokens.Spacing.s8) {
                AppButton(
                    title: store.isPlayingWord ? "正在播放…" : "🔊 听发音",
                    kind: .tonal,
                    isLoading: store.isPlayingWord
                ) {
                    Task { await store.playWord() }
                }
                Spacer(minLength: 0)
                Text("第 \(entry.reps + 1) 次复习")
                    .font(AppFont.micro(caps))
                    .foregroundStyle(Tokens.Colors.textTertiary)
            }

            if !store.isChild {
                Text("想不起来就点「不认识」，10 分钟后会再来一次。")
                    .font(AppFont.micro(caps))
                    .foregroundStyle(Tokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Tokens.Spacing.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .task(id: entry.word) {
            await store.loadIPAIfNeeded()
        }
    }

    private func gradeButtons(_ store: WordReviewStore) -> some View {
        VStack(spacing: Tokens.Spacing.s8) {
            ForEach(WordReviewGrade.allCases, id: \.self) { grade in
                AppButton(
                    title: grade.shortTitle,
                    kind: grade == .good ? .primary : .tonal
                ) {
                    store.grade(grade)
                }
                .accessibilityHint(Text(grade.accessibilityHint))
            }
        }
    }

    // MARK: - 空闲 / 完成

    private func idleCard(_ store: WordReviewStore) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s12) {
            Text(store.dueCount == 0 ? "今天的词都复习完啦 🎉" : "有 \(store.dueCount) 个词等着复习")
                .font(AppFont.bodyEmphasis(caps))
                .foregroundStyle(Tokens.Colors.textPrimary)
            if let next = store.entries.filter({ $0.dueAt > Date() }).min(by: { $0.dueAt < $1.dueAt }) {
                Text("下次到期：「\(next.word)」\(WordReviewPlanStore.dueText(next))")
                    .font(AppFont.caption(caps))
                    .foregroundStyle(Tokens.Colors.textSecondary)
            }
            AppButton(title: "开始复习", kind: .primary, isEnabled: store.dueCount > 0) {
                store.startSession()
            }
            AppButton(title: "回错音本看看", kind: .ghost) {
                router.pop()
            }
        }
        .padding(Tokens.Spacing.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func finishedCard(_ store: WordReviewStore) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s12) {
            Text(store.reviewedCount == 0 ? "今天没有到期要复习的词 🙂" : "这次复习了 \(store.reviewedCount) 个词 🎉")
                .font(AppFont.bodyEmphasis(caps))
                .foregroundStyle(Tokens.Colors.textPrimary)
            if !store.lastGradeNotice.isEmpty {
                Text(store.lastGradeNotice)
                    .font(AppFont.caption(caps))
                    .foregroundStyle(Tokens.Colors.textSecondary)
            }
            AppButton(title: "再来一轮", kind: .primary, isEnabled: store.dueCount > 0) {
                store.startAgain()
            }
            AppButton(title: "回错音本看看", kind: .ghost) {
                router.pop()
            }
        }
        .padding(Tokens.Spacing.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}
