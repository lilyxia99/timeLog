import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

/// Interactive sign-in for Microsoft Graph. This is a public native client:
/// PKCE protects the authorization-code exchange and no client secret is ever
/// embedded in TimeLog.
@MainActor
enum OutlookAuthenticationService {
    static let callbackScheme = "msauth.com.homarr.timelog"
    static let redirectURI = "\(callbackScheme)://auth"
    private static var activeSession: ASWebAuthenticationSession?

    enum AuthError: LocalizedError {
        case cancelled
        case invalidCallback
        case invalidState

        var errorDescription: String? {
            switch self {
            case .cancelled: return "已取消 Outlook 登录"
            case .invalidCallback: return "Outlook 登录回调无效"
            case .invalidState: return "Outlook 登录验证失败，请重试"
            }
        }
    }

    static func signIn(clientID rawClientID: String) async throws {
        let clientID = rawClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else { throw OutlookCalendarService.Error.missingClientID }

        let verifier = randomURLSafeString(length: 64)
        let state = randomURLSafeString(length: 32)
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var components = URLComponents(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_mode", value: "query"),
            URLQueryItem(name: "scope", value: "openid profile offline_access User.Read Calendars.Read"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        let callback = try await authenticate(components.url!)
        guard let callbackComponents = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              callbackComponents.queryItems?.first(where: { $0.name == "state" })?.value == state
        else { throw AuthError.invalidState }
        guard let code = callbackComponents.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw AuthError.invalidCallback
        }
        let token = try await redeem(code: code, verifier: verifier, clientID: clientID)
        OutlookCalendarService.clientID = clientID
        try OutlookCalendarService.save(token: token)
    }

    private static func authenticate(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callbackURL, error in
                activeSession = nil
                if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else if let error = error as? ASWebAuthenticationSessionError,
                          error.code == .canceledLogin {
                    continuation.resume(throwing: AuthError.cancelled)
                } else {
                    continuation.resume(throwing: error ?? AuthError.invalidCallback)
                }
            }
            session.presentationContextProvider = PresentationContext.shared
            session.prefersEphemeralWebBrowserSession = false
            activeSession = session
            if !session.start() {
                activeSession = nil
                continuation.resume(throwing: AuthError.invalidCallback)
            }
        }
    }

    private static func redeem(code: String, verifier: String, clientID: String) async throws -> OutlookCalendarService.Token {
        var request = URLRequest(url: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let values = [
            "client_id": clientID,
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "code_verifier": verifier,
            "scope": "openid profile offline_access User.Read Calendars.Read"
        ]
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = values.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "授权令牌请求失败"
            throw OutlookCalendarService.Error.http((response as? HTTPURLResponse)?.statusCode ?? -1, message)
        }
        let result = try JSONDecoder().decode(AuthorizationTokenResponse.self, from: data)
        return OutlookCalendarService.Token(
            accessToken: result.accessToken,
            refreshToken: result.refreshToken,
            expiresAt: .now.addingTimeInterval(TimeInterval(result.expiresIn))
        )
    }

    private static func randomURLSafeString(length: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

private final class PresentationContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = PresentationContext()
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: { $0.isKeyWindow }) ?? ASPresentationAnchor()
    }
}

private struct AuthorizationTokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int
    enum CodingKeys: String, CodingKey { case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in" }
}
