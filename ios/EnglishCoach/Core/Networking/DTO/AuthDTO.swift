import Foundation

// MARK: - 认证请求体 DTO
//
// 只用作 `JSONEncoder` 的入参（响应形状在 `SharedDTO.swift`：`AuthTokenDTO`/`MeResponseDTO`）。
// 编码时 Account/Auth Service 统一使用 `.convertToSnakeCase`，所以这里用 Swift 驼峰字段名；
// 服务端契约：`access_token`、`refresh_token`、`old_password`、`new_password`。

/// `POST /auth/token` 请求体。
struct LoginBodyDTO: Encodable, Sendable {
    let email: String
    let password: String
}

/// `POST /auth/refresh` 请求体。
struct RefreshBodyDTO: Encodable, Sendable {
    let refreshToken: String
}

/// `POST /auth/revoke` 请求体。
struct RevokeBodyDTO: Encodable, Sendable {
    let refreshToken: String
}

/// `POST /auth/password` 请求体（服务端字段 `current_password` / `new_password`）。
struct ChangePasswordBodyDTO: Encodable, Sendable {
    let currentPassword: String
    let newPassword: String
}

/// `POST /auth/register` 请求体（公开注册：加入家庭 / 创建新家庭）。
///
/// 三选一：`inviteCode`（加入现有家庭）、`newFamilyCode`（管理员发放的新家庭邀请码，需配 `familyName`）、
/// 都不传则走自助创建新家庭（服务端 `ALLOW_SELF_SIGNUP=0` 时返回 403 `signup_disabled`）。
struct RegisterBodyDTO: Encodable, Sendable {
    let displayName: String
    let email: String
    let password: String
    var familyName: String?
    var inviteCode: String?
    var newFamilyCode: String?
}

/// `POST /auth/register` 响应：`{ ok, user, token }`。
///
/// `token` 是 web 的 cookie 会话令牌；原生端不用它，注册成功后仍走 `POST /auth/token`
/// 换取 access/refresh（`AuthService.register` 只确认注册结果）。
struct RegisterResponseDTO: Decodable, Sendable {
    let ok: Bool?
    let token: String?
}
