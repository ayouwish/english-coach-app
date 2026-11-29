import SwiftUI

/// 注册（公开注册，F-2026-11-01）：
/// - 🔑 用邀请码加入现有家庭（家长分享的家庭邀请码，一次性，每家庭最多 3 位家长）；
/// - 🆕 创建新家庭（服务端 `ALLOW_SELF_SIGNUP=0` 时需管理员发放的新家庭邀请码）。
///
/// 注册成功后自动用同一邮箱/密码登录（服务端注册返回的是 web 会话令牌，原生端仍走
/// `POST /auth/token` 换 Bearer）。
struct RegisterSheet: View {
    let session: SessionStore
    let config: AppConfig

    @Environment(\.dismiss) private var dismiss
    @Environment(\.roleCapabilities) private var caps

    @State private var viewModel: RegisterViewModel?

    var body: some View {
        NavigationStack {
            Group {
                if let viewModel {
                    content(viewModel)
                } else {
                    LoadingBlock(text: "准备中…")
                }
            }
            .background(Tokens.Colors.canvas.ignoresSafeArea())
            .navigationTitle("加入英语教练")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .accessibilityLabel(Text("取消注册"))
                }
            }
        }
        .task {
            guard viewModel == nil else { return }
            viewModel = RegisterViewModel(session: session, config: config)
        }
        .onChange(of: session.phase) { _, newValue in
            if case .signedIn = newValue {
                dismiss()
            }
        }
    }

    private func content(_ viewModel: RegisterViewModel) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s16) {
                modePicker(viewModel)
                fields(viewModel)

                if viewModel.error != nil {
                    Banner(message: viewModel.errorText, kind: .warning)
                }
                if !viewModel.notice.isEmpty {
                    Banner(message: viewModel.notice, kind: .info)
                }

                AppButton(
                    title: viewModel.isSubmitting ? "正在创建…" : (viewModel.mode == .join ? "用邀请码加入" : "创建家庭并开始"),
                    icon: "person.badge.plus",
                    kind: .primary,
                    isLoading: viewModel.isSubmitting,
                    isEnabled: viewModel.canSubmit
                ) {
                    Task { await viewModel.submit() }
                }

                Text(viewModel.helperText)
                    .font(AppFont.micro(caps))
                    .foregroundStyle(Tokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                if !viewModel.familyName.isEmpty || viewModel.mode == .join {
                    Text("说明：孩子账号不在这里创建——登录后在「家长面板 → 家庭成员」里添加。邀请码一次性使用，家长可在家长面板重置。")
                        .font(AppFont.micro(caps))
                        .foregroundStyle(Tokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Tokens.Spacing.s16)
            .padding(.vertical, Tokens.Spacing.s20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - 表单

    private func modePicker(_ viewModel: RegisterViewModel) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
            HStack(spacing: Tokens.Spacing.s8) {
                ForEach(RegisterMode.allCases, id: \.self) { mode in
                    Button {
                        viewModel.mode = mode
                    } label: {
                        Text(mode.title)
                            .font(AppFont.caption(caps).weight(.semibold))
                            .foregroundStyle(viewModel.mode == mode ? Tokens.Colors.onPrimary : Tokens.Colors.textSecondary)
                            .padding(.horizontal, Tokens.Spacing.s12)
                            .frame(minHeight: caps.minTapTarget)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(viewModel.mode == mode ? Tokens.Colors.primary : Tokens.Colors.surfaceSunken)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(mode.title))
                    .accessibilityAddTraits(viewModel.mode == mode ? [.isSelected] : [])
                }
                Spacer(minLength: 0)
            }
            Text(viewModel.mode.subtitle)
                .font(AppFont.micro(caps))
                .foregroundStyle(Tokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fields(_ viewModel: RegisterViewModel) -> some View {
        @Bindable var viewModel = viewModel
        return VStack(alignment: .leading, spacing: Tokens.Spacing.s12) {
            fieldLabel("你的名字")
            TextField("例如：爸爸", text: $viewModel.displayName)
                .textContentType(.name)
                .registerFieldStyle(caps: caps)
                .accessibilityLabel(Text("你的名字"))

            fieldLabel("邮箱")
            TextField("you@example.com", text: $viewModel.email)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .registerFieldStyle(caps: caps)
                .accessibilityLabel(Text("邮箱"))

            fieldLabel("密码（至少 8 位）")
            SecureField("密码", text: $viewModel.password)
                .textContentType(.newPassword)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .registerFieldStyle(caps: caps)
                .accessibilityLabel(Text("密码"))

            fieldLabel("再输一次密码")
            SecureField("再输一次", text: $viewModel.confirm)
                .textContentType(.newPassword)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .registerFieldStyle(caps: caps)
                .accessibilityLabel(Text("再输一次密码"))

            if viewModel.mode == .join {
                fieldLabel("家庭邀请码")
                TextField("8 位邀请码", text: $viewModel.inviteCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .registerFieldStyle(caps: caps)
                    .accessibilityLabel(Text("家庭邀请码"))
            } else {
                fieldLabel("家庭名称")
                TextField("例如：我家", text: $viewModel.familyName)
                    .registerFieldStyle(caps: caps)
                    .accessibilityLabel(Text("家庭名称"))

                fieldLabel("新家庭邀请码（管理员提供，可留空）")
                TextField("管理员给的邀请码", text: $viewModel.newFamilyCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .registerFieldStyle(caps: caps)
                    .accessibilityLabel(Text("新家庭邀请码"))
            }
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(AppFont.caption(caps).weight(.semibold))
            .foregroundStyle(Tokens.Colors.textSecondary)
    }
}

// MARK: - 字段样式

private extension View {
    func registerFieldStyle(caps: RoleCapabilities) -> some View {
        self
            .font(AppFont.body(caps))
            .foregroundStyle(Tokens.Colors.textPrimary)
            .padding(.horizontal, Tokens.Spacing.s12)
            .frame(minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous)
                    .fill(Tokens.Colors.surfaceSunken)
            )
    }
}

// MARK: - 状态

/// 注册方式。
enum RegisterMode: String, CaseIterable, Sendable {
    case join
    case create

    var title: String {
        switch self {
        case .join: return "🔑 用邀请码加入"
        case .create: return "🆕 创建新家庭"
        }
    }

    var subtitle: String {
        switch self {
        case .join: return "用另一位家长分享的家庭邀请码，加入同一个家庭（数据共享）。"
        case .create: return "创建一个全新家庭。站点关闭自助注册时，需要管理员发放的新家庭邀请码。"
        }
    }
}

@MainActor
@Observable
final class RegisterViewModel {
    let session: SessionStore
    let config: AppConfig

    var mode: RegisterMode = .join {
        didSet { error = nil; notice = "" }
    }
    var displayName = ""
    var email = ""
    var password = ""
    var confirm = ""
    var inviteCode = ""
    var familyName = ""
    var newFamilyCode = ""

    private(set) var isSubmitting = false
    private(set) var error: UIMessage?
    private(set) var notice = ""

    init(session: SessionStore, config: AppConfig) {
        self.session = session
        self.config = config
    }

    var errorText: String {
        guard let error else { return "" }
        return [error.title, error.body].compactMap { $0 }.joined(separator: "：")
    }

    var helperText: String {
        switch mode {
        case .join:
            return "加入后你和邀请你的家长看到同一批孩子、同一个家庭的故事与练习记录。"
        case .create:
            return "创建后你会成为这个家庭的家长；孩子的账号在家长面板里创建。"
        }
    }

    var canSubmit: Bool {
        !isSubmitting
            && !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && email.contains("@")
            && password.count >= 8
            && confirm == password
            && (mode == .create || !inviteCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func submit() async {
        error = nil
        notice = ""
        guard validate() else { return }
        guard let baseURLText = resolvedServerText else {
            error = UIMessage(
                title: "还没有服务器地址",
                body: "请先在登录页填写服务器地址（例如 https://english.dreamsearch.top/api）。",
                actionTitle: nil,
                action: UIMessage.Action.none,
                isRetryable: false,
                diagnosticID: nil
            )
            return
        }

        isSubmitting = true
        defer { isSubmitting = false }

        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await session.register(
                baseURLText: baseURLText,
                body: RegisterBodyDTO(
                    displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                    email: trimmedEmail,
                    password: password,
                    familyName: mode == .create ? normalized(familyName) : nil,
                    inviteCode: mode == .join ? normalized(inviteCode)?.uppercased() : nil,
                    newFamilyCode: mode == .create ? normalized(newFamilyCode)?.uppercased() : nil
                )
            )
            notice = "注册成功，正在登录…"
            try await session.signIn(
                baseURLText: baseURLText,
                email: trimmedEmail,
                password: password,
                remember: false
            )
        } catch let apiError as APIError {
            error = message(for: apiError)
        } catch {
            self.error = ErrorMapper.message(for: error, isChild: false)
        }
    }

    // MARK: - 校验

    private var resolvedServerText: String? {
        let configured = config.baseURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty { return configured }
        return AuthViewModel.defaultServerText
    }

    private func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func validate() -> Bool {
        guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error = UIMessage(title: "还差名字", body: "填一下你的名字吧（家人看到的就是这个名字）。", actionTitle: nil, action: UIMessage.Action.none, isRetryable: false, diagnosticID: nil)
            return false
        }
        guard email.contains("@") else {
            error = UIMessage(title: "邮箱格式不对", body: "请填写可用的邮箱，例如 you@example.com。", actionTitle: nil, action: UIMessage.Action.none, isRetryable: false, diagnosticID: nil)
            return false
        }
        guard password.count >= 8 else {
            error = UIMessage(title: "密码太短", body: "密码至少 8 位。", actionTitle: nil, action: UIMessage.Action.none, isRetryable: false, diagnosticID: nil)
            return false
        }
        guard confirm == password else {
            error = UIMessage(title: "两次密码不一致", body: "请确认两次输入的密码一样。", actionTitle: nil, action: UIMessage.Action.none, isRetryable: false, diagnosticID: nil)
            return false
        }
        if mode == .join, inviteCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            error = UIMessage(title: "还需要邀请码", body: "请向家里的另一位家长要家庭邀请码（家长面板里可以复制）。", actionTitle: nil, action: UIMessage.Action.none, isRetryable: false, diagnosticID: nil)
            return false
        }
        return true
    }

    /// 服务端 message 直出（已本地化），并按错误类型给更贴心的标题。
    private func message(for error: APIError) -> UIMessage {
        switch error {
        case .server(let code, let message, let status):
            if let message, !message.isEmpty {
                let title: String
                switch code {
                case .conflict:
                    title = "这个邮箱已经注册过"
                case .forbidden:
                    title = "站点未开放自助注册"
                case .badRequest:
                    title = "填写有误"
                default:
                    title = status == 409 ? "加入失败" : "注册失败"
                }
                return UIMessage(
                    title: title,
                    body: message,
                    actionTitle: "重试",
                    action: .retry,
                    isRetryable: false,
                    diagnosticID: nil
                )
            }
            return ErrorMapper.message(for: error, isChild: false)
        default:
            return ErrorMapper.message(for: error, isChild: false)
        }
    }
}
