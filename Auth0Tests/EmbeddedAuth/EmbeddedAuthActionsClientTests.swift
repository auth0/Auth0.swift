import Testing
import Foundation
#if PASSKEYS_PLATFORM
import AuthenticationServices
#endif
@testable import Auth0

// Dedicated mock — never share static state with other test suites.
private final class EmbeddedAuthActionsMockProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data?))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // A request nothing expected fails this one test instead of crashing the whole test process.
        guard let handler = EmbeddedAuthActionsMockProtocol.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        var req = request
        if req.httpBody == nil, let stream = req.httpBodyStream {
            stream.open()
            var bodyData = Data()
            let bufferSize = 4096
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: bufferSize)
                if read > 0 { bodyData.append(buffer, count: read) }
            }
            stream.close()
            req.httpBody = bodyData
        }
        do {
            let (response, data) = try handler(req)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let data { client?.urlProtocol(self, didLoad: data) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private typealias Mock = EmbeddedAuthActionsMockProtocol

private let actionsClientId = "TEST_CLIENT_ID"
private let actionsDomain   = "test.auth0.com"

// Dummy fixture values only.
private let dummyPassword = "Dummy-Password-123"
private let otherDummyPassword = "Another-Dummy-456"

// MARK: - Helpers

private func makeClient() -> EmbeddedAuth {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Mock.self]
    return Auth0.embeddedAuth(clientId: actionsClientId, domain: actionsDomain, session: URLSession(configuration: config))
}

private func jsonData(_ json: [String: Any]) -> Data {
    // swiftlint:disable:next force_try
    try! JSONSerialization.data(withJSONObject: json)
}

/// The custom error an Action adds to an answer. A `nil` field is left out, as the server leaves out an empty one.
private func customError(code: String? = "bad_name", message: String? = "Name is invalid.") -> [String: Any] {
    var fields: [String: Any] = [:]
    if let code { fields["custom_error_code"] = code }
    if let message { fields["custom_error_message"] = message }
    return fields
}

/// A `403 insufficient_authorization` answer on the rotated `session` that offers `next`.
private func continuation(session: String,
                          description: String? = nil,
                          next: [[String: Any]],
                          extra: [String: Any] = [:]) -> Data {
    var json: [String: Any] = ["error": "insufficient_authorization", "auth_session": session, "next": next]
    if let description { json["error_description"] = description }
    return jsonData(json.merging(extra) { current, _ in current })
}

/// A terminal `403 access_denied` answer: no session and no `next`.
private func denied(_ description: String, extra: [String: Any] = [:]) -> Data {
    jsonData(["error": "access_denied", "error_description": description].merging(extra) { current, _ in current })
}

private func authCode(_ code: String = "auth0_ac_test123") -> Data {
    jsonData(["authorization_code": code])
}

private func credentialsBody(accessToken: String = "test_access_token") -> Data {
    jsonData(["access_token": accessToken, "token_type": "Bearer", "id_token": "test_id_token", "expires_in": 86400])
}

private func response(_ status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "https://\(actionsDomain)/")!, statusCode: status, httpVersion: nil, headerFields: nil)!
}

private func isTokenRequest(_ request: URLRequest) -> Bool {
    request.url?.path.hasSuffix("/oauth/token") == true
}

/// The JSON body of a request.
private func bodyJSON(_ request: URLRequest) -> [String: Any] {
    request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
}

private let identifyEmailAction: [String: Any] = ["action": "action:identify:email:v1"]

/// The confirm-sign-up entry of a connection that collects a password with these hints.
private func confirmAction() -> [String: Any] {
    ["action": "action:signup:confirm:v1",
     "password_complexity_options": ["min_length": 8, "character_types": ["lowercase", "number"]]]
}

/// What the client delivers for `confirmAction()`: the same hints, with the flag it learned from the sign-up offer.
private func expectedConfirm(isRequired: Bool) -> NextAction {
    .confirmSignup(password: SignupPassword(isRequired: isRequired,
                                            complexity: SignupPasswordComplexity(minLength: 8,
                                                                                 characterTypes: [.lowercase, .number])),
                   passkey: nil)
}

/// The name of the sub-reason and the offered actions, when the error is a continuation.
private func continuationInfo(_ error: EmbeddedAuthError?) -> (sub: String, actions: [NextAction])? {
    guard case .insufficientAuthorization(let sub, let actions)? = error?.reason else { return nil }
    return (String(describing: sub), actions)
}

/// The name of a reason's case, since `EmbeddedAuthErrorReason` is not `Equatable`.
private func reasonName(_ reason: EmbeddedAuthErrorReason?) -> String? {
    reason.map { String(describing: $0).prefix { $0 != "(" }.description }
}

/// Walks authorize -> signup -> identify -> verify OTP, so the client stands at the confirm step on the session
/// `sess_4`. The sign-up offer says whether the connection requires a password.
private func clientAtConfirm(passwordRequired: Bool = true) async -> EmbeddedAuth {
    let sut = makeClient()
    let signupOffer: [String: Any] = [
        "action": "action:signup:v1",
        "identifiers": ["email": ["required": true]],
        "authentication_methods": ["password": ["required": passwordRequired]]
    ]
    let steps: [(session: String, next: [[String: Any]])] = [
        ("sess_1", [identifyEmailAction, signupOffer]),
        ("sess_2", [identifyEmailAction]),
        ("sess_3", [["action": "action:verify:otp:v1", "channel": "email"]]),
        ("sess_4", [confirmAction()])
    ]
    nonisolated(unsafe) var index = 0
    Mock.requestHandler = { _ in
        let step = steps[min(index, steps.count - 1)]
        index += 1
        return (response(403), continuation(session: step.session, next: step.next))
    }
    _ = try? await sut.authorize(connection: "test-connection").start()
    _ = try? await sut.signup().start()
    _ = try? await sut.identify("new.user@example.com", type: .email).start()
    _ = try? await sut.verifyOtp("123456", type: .oob).start()
    return sut
}

/// Asserts the flow has ended: any further step fails locally.
private func expectNoSession(_ sut: EmbeddedAuth, sourceLocation: SourceLocation = #_sourceLocation) async {
    let next = await #expect(throws: EmbeddedAuthError.self, sourceLocation: sourceLocation) {
        _ = try await sut.confirmSignup(password: dummyPassword).start()
    }
    #expect(next?.code == "no_active_session", sourceLocation: sourceLocation)
}

/// Answers a confirm with an authorization code and the token call with credentials, and keeps what each one sent.
private final class ConfirmRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var lastConfirmBody: [String: Any]?
    private var lastTokenBody: [String: Any]?

    /// The body of the last `/e/authorize` request.
    var confirmBody: [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        return lastConfirmBody
    }

    /// The body of the last `/oauth/token` request.
    var tokenBody: [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        return lastTokenBody
    }

    init() {
        Mock.requestHandler = { [self] request in
            lock.lock()
            defer { lock.unlock() }
            if isTokenRequest(request) {
                lastTokenBody = bodyJSON(request)
                return (response(200), credentialsBody())
            }
            lastConfirmBody = bodyJSON(request)
            return (response(200), authCode())
        }
    }
}

#if PASSKEYS_PLATFORM
@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
private struct MockSignupPasskey: SignupPasskey {
    var credentialID = Data([0xfb, 0xff, 0xbf])
    var attachment: ASAuthorizationPublicKeyCredentialAttachment = .platform
    var rawClientDataJSON = Data(#"{"type":"webauthn.create"}"#.utf8)
    var rawAttestationObject: Data? = Data([0xa3, 0x63, 0x66, 0x6d, 0x74, 0xfb, 0xff])
}

/// The confirm-sign-up entry of a connection that also offers a passkey: the password hints and the creation options. The
/// server sends the same options again with every confirm it offers again.
private func confirmActionWithPasskey() -> [String: Any] {
    var entry = confirmAction()
    entry["authn_params_public_key"] = [
        "challenge": "Y2hhbGxlbmdl",
        "rp": ["id": "login.example.com", "name": "Example"],
        "user": ["id": "dXNlci1oYW5kbGU", "name": "user@example.com", "displayName": "User"],
        "pubKeyCredParams": [["type": "public-key", "alg": -7], ["type": "public-key", "alg": -257]],
        "authenticatorSelection": ["residentKey": "required", "userVerification": "preferred"],
        "timeout": 900000
    ] as [String: Any]
    return entry
}
#endif

// MARK: - Suite

@Suite(.serialized)
struct EmbeddedAuthActionsClientTests {

    init() {
        Mock.requestHandler = nil
    }

    // MARK: Custom fields in the request

    @Test func confirmSignupSendsTheCustomFieldsNextToThePassword() async throws {
        let sut = await clientAtConfirm()
        let sent = ConfirmRecorder()

        _ = try await sut.confirmSignup(password: dummyPassword, customFields: ["ulp_name": "Jane", "ulp_plan": "pro"]).start()

        let body = try #require(sent.confirmBody)
        #expect(Set(body.keys) == ["action", "client_id", "auth_session", "password", "custom_fields"])
        #expect(body["custom_fields"] as? [String: String] == ["ulp_name": "Jane", "ulp_plan": "pro"])
        #expect(body["password"] as? String == dummyPassword)
        #expect(body["auth_session"] as? String == "sess_4")
    }

    @Test func anEmptyCustomFieldsDictionarySendsNoCustomFields() async throws {
        let sut = await clientAtConfirm()
        let sent = ConfirmRecorder()

        _ = try await sut.confirmSignup(password: dummyPassword, customFields: [:]).start()

        let body = try #require(sent.confirmBody)
        #expect(Set(body.keys) == ["action", "client_id", "auth_session", "password"])
    }

    @Test func customFieldsAreSentWithoutAPassword() async throws {
        let sut = await clientAtConfirm(passwordRequired: false)
        let sent = ConfirmRecorder()

        _ = try await sut.confirmSignup(password: nil, customFields: ["ulp_name": "Jane"]).start()

        let body = try #require(sent.confirmBody)
        #expect(Set(body.keys) == ["action", "client_id", "auth_session", "custom_fields"])
        #expect(body["custom_fields"] as? [String: String] == ["ulp_name": "Jane"])
    }

    @Test func customFieldValuesAreSentAsTheyAre() async throws {
        let sut = await clientAtConfirm()
        let sent = ConfirmRecorder()
        // Nothing is trimmed, escaped, truncated or dropped: the server decides what it accepts.
        let fields = [
            "note": "line1\nline2",
            "long": String(repeating: "x", count: 2000),
            "padded": "  padded  ",
            "empty": "",
            "emoji": "👩🏽‍💻",
            "ключ": "значение"
        ]

        _ = try await sut.confirmSignup(password: dummyPassword, customFields: fields).start()

        let body = try #require(sent.confirmBody)
        #expect(body["custom_fields"] as? [String: String] == fields)
    }

    @Test func customFieldsAreNotSentWithTheTokenExchange() async throws {
        let sut = await clientAtConfirm()
        let sent = ConfirmRecorder()

        _ = try await sut.confirmSignup(password: dummyPassword, customFields: ["ulp_name": "Jane"]).start()

        #expect(sent.confirmBody?["custom_fields"] != nil)
        let token = try #require(sent.tokenBody)
        #expect(token["code"] as? String == "auth0_ac_test123")
        #expect(token["custom_fields"] == nil)
    }

    @Test func theClientDoesNotKeepTheCustomFieldsForARetry() async throws {
        let sut = await clientAtConfirm()
        nonisolated(unsafe) var failedBody: [String: Any] = [:]
        Mock.requestHandler = { request in
            failedBody = bodyJSON(request)
            throw URLError(.timedOut)
        }
        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(password: dummyPassword, customFields: ["ulp_name": "Jane"]).start()
        }
        #expect(reasonName(error?.reason) == "network")
        #expect(failedBody["custom_fields"] as? [String: String] == ["ulp_name": "Jane"])

        // The session is kept, but whatever is not passed again is not sent.
        let sent = ConfirmRecorder()
        _ = try await sut.confirmSignup(password: dummyPassword).start()

        #expect(sent.confirmBody?["auth_session"] as? String == "sess_4")
        #expect(sent.confirmBody?["custom_fields"] == nil)
    }

    @Test func confirmSignupWithCustomFieldsSupportsTheCallbackAPI() async {
        let sut = await clientAtConfirm()
        let sent = ConfirmRecorder()

        let credentials = await withCheckedContinuation { continuation in
            sut.confirmSignup(password: dummyPassword, customFields: ["ulp_name": "Jane"]).start { result in
                continuation.resume(returning: try? result.get())
            }
        }

        #expect(credentials?.accessToken == "test_access_token")
        #expect(sent.confirmBody?["custom_fields"] as? [String: String] == ["ulp_name": "Jane"])
    }

    @Test func confirmSignupWithCustomFieldsFailsLocallyWithNoSessionAndMakesNoRequest() async {
        let sut = makeClient()
        nonisolated(unsafe) var requestCount = 0
        Mock.requestHandler = { _ in
            requestCount += 1
            return (response(200), authCode())
        }

        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(password: dummyPassword, customFields: ["ulp_name": "Jane"]).start()
        }

        #expect(error?.code == "no_active_session")
        #expect(requestCount == 0)
    }

    // MARK: The flow stays open

    @Test(arguments: [
        ("bad_name" as String?, "Name is invalid." as String?),
        (nil, "Name is invalid."),
        ("bad_name", nil),
        (nil, nil)
    ])
    func aValidationErrorKeepsTheFlowOpenAndCarriesTheCustomError(code: String?, message: String?) async throws {
        let sut = await clientAtConfirm()
        Mock.requestHandler = { _ in
            (response(403), continuation(session: "sess_5", description: "validation_error",
                                         next: [confirmAction()], extra: customError(code: code, message: message)))
        }
        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(password: dummyPassword, customFields: ["ulp_name": "J"]).start()
        }
        #expect(continuationInfo(error)?.sub == "validationError")
        #expect(error?.customErrorCode == code)
        #expect(error?.customErrorMessage == message)

        // The flow is still open: the next confirm goes out on the rotated session.
        let sent = ConfirmRecorder()
        _ = try await sut.confirmSignup(password: dummyPassword, customFields: ["ulp_name": "Jane"]).start()
        #expect(sent.confirmBody?["auth_session"] as? String == "sess_5")
        #expect(sent.confirmBody?["custom_fields"] as? [String: String] == ["ulp_name": "Jane"])
    }

    // The client corrects `isRequired` of the re-offered confirm, which makes the error it delivers a rebuilt one. With an
    // optional password nothing needs correcting and the error is delivered as it came.
    @Test(arguments: [true, false])
    func theCustomErrorSurvivesTheReofferedConfirm(passwordRequired: Bool) async {
        let sut = await clientAtConfirm(passwordRequired: passwordRequired)
        Mock.requestHandler = { _ in
            (response(403), continuation(session: "sess_5", description: "validation_error",
                                         next: [confirmAction()], extra: customError()))
        }

        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(password: dummyPassword).start()
        }

        #expect(continuationInfo(error)?.actions == [expectedConfirm(isRequired: passwordRequired)])
        #expect(error?.customErrorCode == "bad_name")
        #expect(error?.customErrorMessage == "Name is invalid.")
    }

    @Test func aLeakedSignupPasswordKeepsTheFlowOpen() async throws {
        let sut = await clientAtConfirm()
        Mock.requestHandler = { _ in
            (response(403), continuation(session: "sess_5", description: "password_leaked", next: [confirmAction()]))
        }
        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(password: dummyPassword).start()
        }
        let info = continuationInfo(error)
        #expect(info?.sub == "passwordLeaked")
        #expect(info?.actions == [expectedConfirm(isRequired: true)])

        let sent = ConfirmRecorder()
        let credentials = try await sut.confirmSignup(password: otherDummyPassword).start()
        #expect(credentials.accessToken == "test_access_token")
        #expect(sent.confirmBody?["auth_session"] as? String == "sess_5")
        #expect(sent.confirmBody?["password"] as? String == otherDummyPassword)
    }

    @Test func tooLargeCustomFieldsKeepTheFlowOpen() async throws {
        let sut = await clientAtConfirm()
        let tooLarge = ["big": String(repeating: "x", count: 1001)]
        nonisolated(unsafe) var firstBody: [String: Any] = [:]
        Mock.requestHandler = { request in
            firstBody = bodyJSON(request)
            return (response(403), continuation(session: "sess_5", description: "custom_fields_max_size_exceeded",
                                                next: [confirmAction()]))
        }
        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(password: dummyPassword, customFields: tooLarge).start()
        }
        #expect(continuationInfo(error)?.sub == "customFieldsMaxSizeExceeded")
        // The SDK doesn't check the limits: the server got the fields exactly as given.
        #expect(firstBody["custom_fields"] as? [String: String] == tooLarge)

        let sent = ConfirmRecorder()
        _ = try await sut.confirmSignup(password: dummyPassword, customFields: ["big": "x"]).start()
        #expect(sent.confirmBody?["auth_session"] as? String == "sess_5")
        #expect(sent.confirmBody?["custom_fields"] as? [String: String] == ["big": "x"])
    }

    // MARK: The flow ends

    @Test func aSignupDenyEndsTheFlowAndKeepsTheCustomError() async {
        let sut = await clientAtConfirm()
        Mock.requestHandler = { _ in
            (response(403), denied("denied", extra: customError(code: nil, message: "Sign-ups are closed.")))
        }

        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(password: dummyPassword, customFields: ["ulp_name": "Jane"]).start()
        }

        #expect(reasonName(error?.reason) == "accessDenied")
        #expect(error?.customErrorCode == nil)
        #expect(error?.customErrorMessage == "Sign-ups are closed.")
        await expectNoSession(sut)
    }

    @Test func aPostLoginValidationErrorEndsTheFlowAsAccessDenied() async {
        let sut = makeClient()
        Mock.requestHandler = { _ in
            (response(403), continuation(session: "sess_1", next: [["action": "action:verify:password:v1"]]))
        }
        _ = try? await sut.authorize(connection: "test-connection").start()
        Mock.requestHandler = { _ in (response(403), denied("validation_error", extra: customError())) }

        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.verifyPassword(dummyPassword).start()
        }

        #expect(reasonName(error?.reason) == "accessDenied")
        #expect(error?.info["error_description"] as? String == "validation_error")
        #expect(error?.customErrorCode == "bad_name")
        #expect(error?.customErrorMessage == "Name is invalid.")
        await expectNoSession(sut)
    }

    @Test func invalidCustomFieldsEndTheFlow() async {
        let sut = await clientAtConfirm()
        nonisolated(unsafe) var rejectedBody: [String: Any] = [:]
        Mock.requestHandler = { request in
            rejectedBody = bodyJSON(request)
            return (response(400), jsonData(["error": "invalid_request", "error_description": "invalid_custom_fields"]))
        }

        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(password: dummyPassword, customFields: ["k": "v"]).start()
        }

        #expect(rejectedBody["custom_fields"] as? [String: String] == ["k": "v"])
        #expect(reasonName(error?.reason) == "invalidRequest")
        #expect(error?.statusCode == 400)
        #expect(error?.info["error_description"] as? String == "invalid_custom_fields")
        await expectNoSession(sut)
    }

    // MARK: Logging

    @Test func loggingRedactsTheCustomFieldsAndTheCustomError() async {
        let sut = await clientAtConfirm()

        // Attach the logger only now, so everything it records belongs to the confirm call.
        let output = CapturingOutput()
        let logged = sut.using(logger: DefaultLogger(output: output))
        Mock.requestHandler = { _ in
            (response(403), continuation(session: "sess_5", description: "validation_error", next: [confirmAction()],
                                         extra: customError(code: "dummy_policy_code", message: "Dummy message from an Action.")))
        }
        let failure = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await logged.confirmSignup(password: dummyPassword, customFields: ["ulp_name": "Dummy-Jane-Name"]).start()
        }
        #expect(continuationInfo(failure)?.sub == "validationError")

        // The logger writes asynchronously, in order: wait for the response to be logged too.
        await output.waitUntilLogged("validation_error")
        #expect(output.text.contains("action:signup:confirm:v1"))
        #expect(output.text.contains("<REDACTED>"))
        #expect(!output.text.contains("Dummy-Jane-Name"))
        #expect(!output.text.contains("dummy_policy_code"))
        #expect(!output.text.contains("Dummy message from an Action."))
    }

    // MARK: Passkey

    #if PASSKEYS_PLATFORM
    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    @Test func confirmSignupWithAPasskeySendsTheCustomFieldsNextToThePasskey() async throws {
        let sut = await clientAtConfirm()
        let sent = ConfirmRecorder()

        _ = try await sut.confirmSignup(passkey: MockSignupPasskey(), customFields: ["ulp_name": "Jane", "ulp_plan": "pro"]).start()

        let body = try #require(sent.confirmBody)
        #expect(Set(body.keys) == ["action", "client_id", "auth_session", "passkey", "custom_fields"])
        #expect(body["custom_fields"] as? [String: String] == ["ulp_name": "Jane", "ulp_plan": "pro"])
        #expect(sent.tokenBody?["custom_fields"] == nil)
    }

    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    @Test func anEmptyCustomFieldsDictionarySendsNoCustomFieldsWithAPasskey() async throws {
        let sut = await clientAtConfirm()
        let sent = ConfirmRecorder()

        _ = try await sut.confirmSignup(passkey: MockSignupPasskey(), customFields: [:]).start()

        let body = try #require(sent.confirmBody)
        #expect(Set(body.keys) == ["action", "client_id", "auth_session", "passkey"])
    }

    // An Action can reject a sign-up with a passkey as it rejects one with a password.
    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    @Test(arguments: [
        ("validation_error", "validationError", true),
        ("custom_fields_max_size_exceeded", "customFieldsMaxSizeExceeded", false)
    ])
    func anActionRejectionOfAPasskeySignupKeepsTheFlowOpen(description: String, sub: String, hasCustomError: Bool) async throws {
        let sut = await clientAtConfirm()
        Mock.requestHandler = { _ in
            (response(403), continuation(session: "sess_5", description: description, next: [confirmActionWithPasskey()],
                                         extra: hasCustomError ? customError() : [:]))
        }
        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(passkey: MockSignupPasskey(), customFields: ["ulp_name": "J"]).start()
        }
        let info = continuationInfo(error)
        #expect(info?.sub == sub)
        #expect(error?.customErrorCode == (hasCustomError ? "bad_name" : nil))
        #expect(error?.customErrorMessage == (hasCustomError ? "Name is invalid." : nil))

        // The confirm step comes again with the passkey options, so the user can create a new passkey and retry.
        guard case .confirmSignup(_, let offer?)? = info?.actions.first else {
            Issue.record("Expected a confirm step with a passkey offer, got \(String(describing: info?.actions))")
            return
        }
        #expect(offer.options.relyingPartyId == "login.example.com")
        #expect(offer.options.challengeData == Data("challenge".utf8))

        // The flow is still open: the next confirm goes out on the rotated session.
        let sent = ConfirmRecorder()
        _ = try await sut.confirmSignup(passkey: MockSignupPasskey(), customFields: ["ulp_name": "Jane"]).start()
        let body = try #require(sent.confirmBody)
        #expect(body["auth_session"] as? String == "sess_5")
        #expect(body["custom_fields"] as? [String: String] == ["ulp_name": "Jane"])
        #expect(body["passkey"] != nil)
    }

    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    @Test func aSignupDenyOnThePasskeyPathEndsTheFlowAndKeepsTheCustomError() async {
        let sut = await clientAtConfirm()
        Mock.requestHandler = { _ in
            (response(403), denied("denied", extra: customError(code: "closed", message: "Sign-ups are closed.")))
        }

        let error = await #expect(throws: EmbeddedAuthError.self) {
            _ = try await sut.confirmSignup(passkey: MockSignupPasskey(), customFields: ["ulp_name": "Jane"]).start()
        }

        #expect(reasonName(error?.reason) == "accessDenied")
        #expect(error?.customErrorCode == "closed")
        #expect(error?.customErrorMessage == "Sign-ups are closed.")
        await expectNoSession(sut)
    }
    #endif
}
