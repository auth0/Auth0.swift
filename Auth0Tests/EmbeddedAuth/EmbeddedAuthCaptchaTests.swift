import Testing
import Foundation
import CryptoKit
@testable import Auth0

// Bot detection (CAPTCHA) in Embedded Auth: the server answers a gated step with a `verify:captcha` entry that carries
// the address of a web page. The SDK shows the page, tells the server it was solved, and sends the refused step again.

// MARK: - Mock transport

// Dedicated mock — never share static state with other test suites.
private final class EmbeddedAuthCaptchaMockProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data?))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // A request nothing expected fails this one test instead of crashing the whole test process.
        guard let handler = EmbeddedAuthCaptchaMockProtocol.requestHandler else {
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

// MARK: - What the SDK sent

/// The fields these tests read from a request body.
private struct SentBody: Decodable {
    let action: String?
    let authSession: String?
    let clientId: String?
    let email: String?
    let password: String?
    let grantType: String?
    let capabilities: [String]?
    let codeChallenge: String?
    let codeVerifier: String?
    /// The names of every key the request carried.
    let keys: Set<String>

    /// Names the request in the script of the fake server: the action (or the grant) and the session it came with.
    var label: String { "\(action ?? grantType ?? "initiate")@\(authSession ?? "-")" }

    private struct Key: CodingKey {
        let stringValue: String
        let intValue: Int? = nil

        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
        init(_ name: String) { stringValue = name }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        action = try container.decodeIfPresent(String.self, forKey: Key("action"))
        authSession = try container.decodeIfPresent(String.self, forKey: Key("auth_session"))
        clientId = try container.decodeIfPresent(String.self, forKey: Key("client_id"))
        email = try container.decodeIfPresent(String.self, forKey: Key("email"))
        password = try container.decodeIfPresent(String.self, forKey: Key("password"))
        grantType = try container.decodeIfPresent(String.self, forKey: Key("grant_type"))
        capabilities = try container.decodeIfPresent([String].self, forKey: Key("capabilities"))
        codeChallenge = try container.decodeIfPresent(String.self, forKey: Key("code_challenge"))
        codeVerifier = try container.decodeIfPresent(String.self, forKey: Key("code_verifier"))
        keys = Set(container.allKeys.map(\.stringValue))
    }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [SentBody] = []

    func add(_ body: SentBody) {
        lock.lock()
        sent.append(body)
        lock.unlock()
    }

    var bodies: [SentBody] {
        lock.lock()
        defer { lock.unlock() }
        return sent
    }

    var labels: [String] { bodies.map(\.label) }
}

/// Starts a fake server that answers each request from `script`, which returns a status and a JSON body.
private func serve(_ script: @escaping @Sendable (SentBody) -> (Int, String)) -> Recorder {
    let recorder = Recorder()
    EmbeddedAuthCaptchaMockProtocol.requestHandler = { request in
        let body = try JSONDecoder().decode(SentBody.self, from: request.httpBody ?? Data())
        recorder.add(body)
        let (status, text) = script(body)
        if status == 0 { throw URLError(.notConnectedToInternet) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (response, Data(text.utf8))
    }
    return recorder
}

// MARK: - What the server says

private enum Wire {
    static let password = #"{"action":"action:verify:password:v1"}"#
    static let identifyEmail = #"{"action":"action:identify:email:v1"}"#
    static let invalidRequest = #"{"error":"invalid_request"}"#
    static let code = #"{"authorization_code":"code_1"}"#
    static let credentials = #"{"access_token":"access_1","token_type":"Bearer","id_token":"id_1","expires_in":86400}"#

    /// A continuation: the flow is alive, the rotated `session` comes with the steps in `next`.
    static func step(_ session: String, next: String) -> String {
        #"{"error":"insufficient_authorization","auth_session":"\#(session)","next":[\#(next)]}"#
    }

    /// The bot detection step: the refused request did not run, and only the CAPTCHA is offered.
    static func captcha(_ session: String,
                        href: String? = "https://test.auth0.com/e/captcha?client_id=TEST_CLIENT_ID&challenge_id=ch_1") -> String {
        let link = href.map { #","href":"\#($0)","expires_in":270"# } ?? ""
        return step(session, next: #"{"action":"action:verify:captcha:v1"\#(link)}"#)
    }

    /// The answer to `verify:captcha`: solved, so send the refused request again. `next` restores the earlier choices.
    static func retry(_ session: String, next: String) -> String {
        #"{"error":"insufficient_authorization","error_description":"retry","auth_session":"\#(session)","next":[\#(next)]}"#
    }
}

// MARK: - Fake browser

/// Stands in for the browser: records the pages it was asked to show and answers from a script.
private final class FakePresenter: EmbeddedCaptchaPresenter, @unchecked Sendable {

    enum Answer {
        /// The page redirected to the callback with `result=success`.
        case solved
        /// The page redirected to the callback with this query.
        case redirected(String)
        /// The user closed the browser.
        case cancelled
    }

    private let lock = NSLock()
    private var answers: [Answer]
    private var shown: [URL] = []
    private let whileOpen: (() -> Void)?

    /// Answers in order; the last one is repeated when the script runs out. `whileOpen` runs once the page is shown and
    /// before the answer, like something the app does while the user looks at the browser.
    init(_ answers: Answer..., whileOpen: (() -> Void)? = nil) {
        self.answers = answers
        self.whileOpen = whileOpen
    }

    var pages: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return shown
    }

    @MainActor
    func present(url: URL,
                 callbackURL: URL,
                 completion: @escaping @MainActor @Sendable (Result<URL, EmbeddedCaptchaPresentationError>) -> Void) {
        let answer: Answer = {
            lock.lock()
            defer { lock.unlock() }
            shown.append(url)
            return answers.count > 1 ? answers.removeFirst() : (answers.first ?? .cancelled)
        }()
        whileOpen?()
        switch answer {
        case .solved:
            completion(.success(URL(string: callbackURL.absoluteString + "?result=success")!))
        case .redirected(let query):
            completion(.success(URL(string: callbackURL.absoluteString + "?" + query)!))
        case .cancelled:
            completion(.failure(.cancelled))
        }
    }
}

// MARK: - Helpers

private let callbackString = "com.example.app://test.auth0.com/ios/com.example.app/callback"

private func makeClient(presenter: (any EmbeddedCaptchaPresenter)?) -> Auth0EmbeddedAuth {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [EmbeddedAuthCaptchaMockProtocol.self]
    let client = Auth0EmbeddedAuth(clientId: "TEST_CLIENT_ID",
                                   url: URL(string: "https://test.auth0.com/")!,
                                   session: URLSession(configuration: config))
    client.captchaPresenter = presenter
    client.captchaCallbackURL = URL(string: callbackString)
    return client
}

/// Runs `authorize`, which the server always answers with a continuation, so the client holds a session.
private func startFlow(_ client: Auth0EmbeddedAuth) async {
    _ = try? await client.authorize(connection: "db-connection").start()
}

private func failure<T: Sendable>(of request: Request<T, EmbeddedAuthError>) async -> EmbeddedAuthError? {
    do {
        _ = try await request.start()
        return nil
    } catch {
        return error as? EmbeddedAuthError
    }
}

/// The unpadded base64url encoding that PKCE uses for the S256 challenge.
private func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func query(of url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
}

private func isCaptchaFailed(_ error: EmbeddedAuthError?) -> Bool {
    if case .captchaFailed? = error?.reason { return true }
    return false
}

private func isCaptchaCancelled(_ error: EmbeddedAuthError?) -> Bool {
    if case .captchaCancelled? = error?.reason { return true }
    return false
}

// MARK: - Suites

@Suite(.serialized)
struct EmbeddedAuthCaptchaTests {

    init() {
        EmbeddedAuthCaptchaMockProtocol.requestHandler = nil
    }

    // MARK: Capability

    @Test func theCaptchaActionIsNamedLikeTheServerNamesIt() {
        #expect(EmbeddedAction.verifyCaptcha.rawValue == "action:verify:captcha:v1")
    }

    #if WEB_AUTH_PLATFORM
    @Test func theCaptchaCapabilityIsAdvertisedByDefault() {
        #expect(EmbeddedCapability.verifyCaptcha.action == .verifyCaptcha)
        #expect(EmbeddedCapability.all.contains(.verifyCaptcha))
    }

    @Test func authorizeSendsTheCaptchaCapability() async {
        let client = makeClient(presenter: FakePresenter(.solved))
        let server = serve { _ in (403, Wire.step("sess_001", next: Wire.password)) }
        await startFlow(client)
        #expect(server.bodies.first?.capabilities?.contains("action:verify:captcha:v1") == true)
    }
    #endif

    // MARK: Solving the challenge

    @Test func aGatedPasswordIsSentAgainOnceTheCaptchaIsSolved() async throws {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            case "action:verify:captcha:v1@sess_002": return (403, Wire.retry("sess_003", next: Wire.password))
            case "action:verify:password:v1@sess_003": return (200, Wire.code)
            case "authorization_code@-": return (200, Wire.credentials)
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let credentials = try await client.verifyPassword("hunter2").start()

        #expect(credentials.accessToken == "access_1")
        #expect(server.labels == ["initiate@-",
                                  "action:verify:password:v1@sess_001",
                                  "action:verify:captcha:v1@sess_002",
                                  "action:verify:password:v1@sess_003",
                                  "authorization_code@-"])
        // The server is told which session solved the challenge, and nothing else.
        let verify = try #require(server.bodies.dropFirst(2).first)
        #expect(verify.keys == ["client_id", "auth_session", "action"])
        #expect(verify.clientId == "TEST_CLIENT_ID")
        // The step that was refused is sent again with what the app gave, in the session the retry answer issued.
        let resent = try #require(server.bodies.dropFirst(3).first)
        #expect(resent.password == "hunter2")
        #expect(resent.clientId == "TEST_CLIENT_ID")
        // The code is exchanged with the verifier that pairs with the challenge of the first request.
        let initiate = try #require(server.bodies.first)
        let exchange = try #require(server.bodies.last)
        let verifier = try #require(exchange.codeVerifier)
        #expect(initiate.codeChallenge == base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))))
    }

    @Test func thePageOpensWithTheCallbackAddedToTheLinkTheServerGave() async throws {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        _ = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            case "action:verify:captcha:v1@sess_002": return (403, Wire.retry("sess_003", next: Wire.password))
            case "action:verify:password:v1@sess_003": return (200, Wire.code)
            default: return (200, Wire.credentials)
            }
        }
        await startFlow(client)
        _ = try await client.verifyPassword("hunter2").start()

        let page = try #require(presenter.pages.first)
        let components = try #require(URLComponents(url: page, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "https")
        #expect(components.host == "test.auth0.com")
        #expect(components.path == "/e/captcha")
        let parameters = query(of: page)
        #expect(parameters["client_id"] == "TEST_CLIENT_ID")
        #expect(parameters["challenge_id"] == "ch_1")
        #expect(parameters["callback_url"] == callbackString)
        #expect(presenter.pages.count == 1)
    }

    @Test func aGatedIdentifierIsSentAgainAndTheNextStepReachesTheApp() async throws {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        let next = Wire.password + "," + #"{"action":"action:challenge:email:v1","index":0,"identifier":"user@example.com"}"#
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.identifyEmail))
            case "action:identify:email:v1@sess_001": return (403, Wire.captcha("sess_002"))
            case "action:verify:captcha:v1@sess_002": return (403, Wire.retry("sess_003", next: Wire.identifyEmail))
            case "action:identify:email:v1@sess_003": return (403, Wire.step("sess_004", next: next))
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let error = await failure(of: client.identify("user@example.com", type: .email))

        guard case .insufficientAuthorization(_, let nextActions)? = error?.reason else {
            Issue.record("Expected the next step of the flow, got \(String(describing: error?.reason))")
            return
        }
        #expect(nextActions.contains(.verifyPassword))
        #expect(server.bodies.last?.email == "user@example.com")
        // The flow carries on in the session of the last answer, so the next step is not sent with a stale one.
        #expect(client.transactionState?.authSession == "sess_004")
    }

    @Test func aSecondCaptchaAfterTheFirstIsSolvedShowsThePageAgain() async throws {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            case "action:verify:captcha:v1@sess_002": return (403, Wire.captcha("sess_003"))
            case "action:verify:captcha:v1@sess_003": return (403, Wire.retry("sess_004", next: Wire.password))
            case "action:verify:password:v1@sess_004": return (200, Wire.code)
            default: return (200, Wire.credentials)
            }
        }
        await startFlow(client)

        _ = try await client.verifyPassword("hunter2").start()

        #expect(presenter.pages.count == 2)
        #expect(server.labels.contains("action:verify:password:v1@sess_004"))
    }

    @Test func aChallengeOnTheStepSentAgainShowsThePageAgain() async throws {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            case "action:verify:captcha:v1@sess_002": return (403, Wire.retry("sess_003", next: Wire.password))
            case "action:verify:password:v1@sess_003": return (403, Wire.captcha("sess_004"))
            case "action:verify:captcha:v1@sess_004": return (403, Wire.retry("sess_005", next: Wire.password))
            case "action:verify:password:v1@sess_005": return (200, Wire.code)
            default: return (200, Wire.credentials)
            }
        }
        await startFlow(client)

        _ = try await client.verifyPassword("hunter2").start()

        #expect(presenter.pages.count == 2)
        #expect(server.bodies.filter { $0.password == "hunter2" }.count == 3)
    }

    @Test func theThirdChallengeForOneStepFailsInsteadOfLooping() async {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        // The server never accepts the password: every attempt is challenged again, in the next session.
        let server = serve { body in
            let number = Int(body.authSession?.dropFirst("sess_".count) ?? "") ?? 0
            let next = String(format: "sess_%03d", number + 1)
            switch body.action {
            case nil where body.grantType == nil: return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1": return (403, Wire.captcha(next))
            case "action:verify:captcha:v1": return (403, Wire.retry(next, next: Wire.password))
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let error = await failure(of: client.verifyPassword("hunter2"))

        #expect(isCaptchaFailed(error))
        #expect(presenter.pages.count == 2)
        // The initiate request, three password requests (the last one is challenged and not answered) and two verifies.
        #expect(server.labels.count == 6)
    }

    // MARK: Not solving it

    @Test func closingTheBrowserFailsWithCaptchaCancelledAndKeepsTheFlowOpen() async {
        let presenter = FakePresenter(.cancelled)
        let client = makeClient(presenter: presenter)
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let error = await failure(of: client.verifyPassword("hunter2"))

        #expect(isCaptchaCancelled(error))
        // Nothing tells the server the challenge was solved.
        #expect(server.labels == ["initiate@-", "action:verify:password:v1@sess_001"])
        // The session of the challenge is kept, so the app can ask for the same step again.
        #expect(client.transactionState?.authSession == "sess_002")
    }

    @Test(arguments: ["result=failed&error_description=invalid_challenge", "error=captcha_failed", "result=", "unrelated=1"])
    func aPageThatDoesNotReportSuccessFailsWithCaptchaFailed(query: String) async {
        let presenter = FakePresenter(.redirected(query))
        let client = makeClient(presenter: presenter)
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let error = await failure(of: client.verifyPassword("hunter2"))

        #expect(isCaptchaFailed(error))
        #expect(server.labels == ["initiate@-", "action:verify:password:v1@sess_001"])
        #expect(client.transactionState?.authSession == "sess_002")
    }

    @Test func aFlowReplacedWhileTheBrowserIsOpenIsNotContinued() async {
        nonisolated(unsafe) var client: Auth0EmbeddedAuth?
        let presenter = FakePresenter(.solved) {
            // The app starts another flow while the user looks at the page of the first one.
            client?.transactionState = EmbeddedAuthState(authSession: "sess_new", verifier: "verifier_new")
        }
        client = makeClient(presenter: presenter)
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client!)

        let error = await failure(of: client!.verifyPassword("hunter2"))

        #expect(isCaptchaCancelled(error))
        // The old flow tells the server nothing, and leaves the new flow as it is.
        #expect(server.labels == ["initiate@-", "action:verify:password:v1@sess_001"])
        #expect(client?.transactionState?.authSession == "sess_new")
        #expect(client?.transactionState?.verifier == "verifier_new")
    }

    @Test func aNetworkFailureWhenVerifyingKeepsTheSessionOfTheChallenge() async {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            case "action:verify:captcha:v1@sess_002": return (0, "")
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let error = await failure(of: client.verifyPassword("hunter2"))

        if case .network? = error?.reason {} else { Issue.record("Expected a network error, got \(String(describing: error?.reason))") }
        // Nothing was sent again, and the session can still be used to ask for the challenge again.
        #expect(server.labels == ["initiate@-", "action:verify:password:v1@sess_001", "action:verify:captcha:v1@sess_002"])
        #expect(client.transactionState?.authSession == "sess_002")
    }

    @Test func aChallengeAnsweringTheFirstRequestReachesTheAppBecauseItHasNoSessionToContinue() async {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        _ = serve { _ in (403, Wire.captcha("sess_001")) }

        let error = await failure(of: client.authorize(connection: "db-connection"))

        guard case .insufficientAuthorization(_, let nextActions)? = error?.reason else {
            Issue.record("Expected the challenge as a continuation, got \(String(describing: error?.reason))")
            return
        }
        #expect(nextActions == [.unknown(rawAction: "action:verify:captcha:v1")])
        #expect(presenter.pages.isEmpty)
    }

    // MARK: Links the SDK does not open

    @Test(arguments: [
        "https://evil.example.com/e/captcha?client_id=TEST_CLIENT_ID",
        "https://test.auth0.com.evil.example.com/e/captcha",
        "https://test.auth0.com@evil.example.com/e/captcha",
        "http://test.auth0.com/e/captcha?client_id=TEST_CLIENT_ID",
        "/e/captcha?client_id=TEST_CLIENT_ID",
        "javascript:alert(1)"
    ])
    func aLinkOutsideTheTenantDomainIsNeverOpened(href: String) async {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002", href: href))
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let error = await failure(of: client.verifyPassword("hunter2"))

        #expect(isCaptchaFailed(error))
        #expect(presenter.pages.isEmpty)
        #expect(server.labels == ["initiate@-", "action:verify:password:v1@sess_001"])
    }

    @Test func aLinkOnAnotherPortOfTheTenantHostIsOpened() {
        let client = Auth0EmbeddedAuth(clientId: "TEST_CLIENT_ID", url: URL(string: "https://test.auth0.com/")!)
        let page = client.captchaPageURL(href: "https://test.auth0.com:8443/e/captcha?client_id=x", callbackURL: URL(string: callbackString)!)
        #expect(page?.port == 8443)
    }

    @Test func aChallengeWithoutALinkFailsWithCaptchaFailed() async {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        _ = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002", href: nil))
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let error = await failure(of: client.verifyPassword("hunter2"))

        #expect(isCaptchaFailed(error))
        #expect(presenter.pages.isEmpty)
    }

    // MARK: Where the SDK steps aside

    @Test func withoutABrowserTheChallengeReachesTheAppAsAnUnknownStep() async {
        let client = makeClient(presenter: nil)
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let error = await failure(of: client.verifyPassword("hunter2"))

        guard case .insufficientAuthorization(_, let nextActions)? = error?.reason else {
            Issue.record("Expected the challenge as a continuation, got \(String(describing: error?.reason))")
            return
        }
        #expect(nextActions == [.unknown(rawAction: "action:verify:captcha:v1")])
        #expect(server.labels == ["initiate@-", "action:verify:password:v1@sess_001"])
        #expect(client.transactionState?.authSession == "sess_002")
    }

    @Test func aRetryAnswerWithoutTheRefusedStepIsReturnedToTheApp() async {
        let presenter = FakePresenter(.solved)
        let client = makeClient(presenter: presenter)
        let other = #"{"action":"action:challenge:email:v1","index":0,"identifier":"user@example.com"}"#
        let server = serve { body in
            switch body.label {
            case "initiate@-": return (403, Wire.step("sess_001", next: Wire.password))
            case "action:verify:password:v1@sess_001": return (403, Wire.captcha("sess_002"))
            case "action:verify:captcha:v1@sess_002": return (403, Wire.retry("sess_003", next: other))
            default: return (400, Wire.invalidRequest)
            }
        }
        await startFlow(client)

        let error = await failure(of: client.verifyPassword("hunter2"))

        guard case .insufficientAuthorization(_, let nextActions)? = error?.reason else {
            Issue.record("Expected the steps the server restored, got \(String(describing: error?.reason))")
            return
        }
        #expect(nextActions == [.challengeEmail(index: 0, identifier: "user@example.com")])
        #expect(server.labels.last == "action:verify:captcha:v1@sess_002")
        #expect(client.transactionState?.authSession == "sess_003")
    }

    // MARK: Redirect that comes back through the app

    // A Safari view controller can't capture the redirect: the system opens the app with the callback URL, and the app
    // hands it to the SDK, which has to tell the callback it waits for from any other URL.
    @Test(arguments: [
        ("com.example.app://test.auth0.com/ios/com.example.app/callback?result=success", true),
        ("com.example.app://test.auth0.com/ios/com.example.app/callback", true),
        ("COM.EXAMPLE.APP://TEST.AUTH0.COM/ios/com.example.app/callback?result=failed", true),
        ("com.example.app://test.auth0.com/ios/com.example.app/other?result=success", false),
        ("com.example.app://test.auth0.com/ios/com.example.app/callback/extra?result=success", false),
        ("com.example.app://other.host/ios/com.example.app/callback?result=success", false),
        ("other.scheme://test.auth0.com/ios/com.example.app/callback?result=success", false)
    ])
    func aRedirectIsRecognisedBySchemeHostAndPath(redirect: String, expected: Bool) {
        let url = Auth0EmbeddedAuth.isCaptchaCallback(URL(string: redirect)!, expected: URL(string: callbackString)!)
        #expect(url == expected)
    }

    @Test func theFactoryTakesTheBrowserToShowTheChallengeIn() {
        let client = Auth0.embeddedAuth(clientId: "TEST_CLIENT_ID",
                                        domain: "samples.us.auth0.com",
                                        captchaBrowser: .webAuthenticationSession) as? Auth0EmbeddedAuth
        #if WEB_AUTH_PLATFORM
        #expect(client?.captchaPresenter is WebAuthenticationSessionCaptchaPresenter)
        #else
        #expect(client?.captchaPresenter == nil)
        #endif
    }

    @Test func theFactoryTakesTheCallbackTheChallengePageRedirectsTo() {
        let callback = URL(string: "https://samples.us.auth0.com/ios/com.example.app/callback")!
        let client = Auth0.embeddedAuth(clientId: "TEST_CLIENT_ID",
                                        domain: "samples.us.auth0.com",
                                        captchaCallbackURL: callback) as? Auth0EmbeddedAuth
        #expect(client?.captchaCallbackURL == callback)
    }

    // MARK: Callback address

    @Test func theDefaultCallbackFollowsTheWebAuthPattern() {
        let url = Auth0EmbeddedAuth.defaultCaptchaCallbackURL(for: URL(string: "https://test.auth0.com/")!,
                                                              bundleIdentifier: "com.example.app",
                                                              platform: "ios")
        #expect(url?.absoluteString == "com.example.app://test.auth0.com/ios/com.example.app/callback")
    }

    // MARK: Logs

    @Test func theLogsDoNotShowTheLinkOfAChallenge() throws {
        let body = Wire.captcha("sess_002", href: "https://test.auth0.com/e/captcha?challenge_id=ch_secret")
        let text = try #require(SensitiveDataRedactor.redact(Data(body.utf8)))
        #expect(!text.contains("ch_secret"))
    }
}

// MARK: - Mock server on the local network

/// The proof of concept talks to a mock server over plain HTTP, which the client only allows for the local network.
@Suite struct EmbeddedAuthLocalServerTests {

    @Test(arguments: [
        ("http://localhost:8787", "http://localhost:8787/"),
        ("http://127.0.0.1:8787/", "http://127.0.0.1:8787/"),
        ("http://192.168.29.10:8787", "http://192.168.29.10:8787/"),
        ("http://10.0.0.5:8080", "http://10.0.0.5:8080/"),
        ("http://172.16.0.1", "http://172.16.0.1/"),
        ("http://172.31.255.254:9000", "http://172.31.255.254:9000/"),
        ("http://169.254.1.2:8787", "http://169.254.1.2:8787/"),
        ("http://my-mac.local:8787", "http://my-mac.local:8787/"),
        ("http://[::1]:8787", "http://[::1]:8787/")
    ])
    func plainHTTPIsTakenForTheLocalNetwork(domain: String, expected: String) {
        #expect(URL.embeddedAuthURL(from: domain).absoluteString == expected)
    }

    @Test(arguments: ["http://example.com", "http://samples.us.auth0.com", "http://8.8.8.8", "http://172.32.0.1", "http://192.169.0.1",
                      "http://localhost.example.com", "http://192.168.1", "http://127.1", "http://0x7f.0.0.1", "http://localhost.",
                      "http://[::ffff:127.0.0.1]", "http://192.168.0.1.evil.com", "http://localhost@evil.example.com"])
    func plainHTTPForAnyOtherHostKeepsTheHTTPSBehavior(domain: String) {
        #expect(URL.embeddedAuthURL(from: domain) == URL.httpsURL(from: domain))
    }

    @Test(arguments: ["samples.us.auth0.com", "https://samples.us.auth0.com", "samples.us.auth0.com/"])
    func aTenantDomainStaysHTTPS(domain: String) {
        #expect(URL.embeddedAuthURL(from: domain).absoluteString == "https://samples.us.auth0.com/")
    }

    @Test func theClientTalksToTheLocalServerItIsGiven() {
        let client = Auth0.embeddedAuth(clientId: "TEST_CLIENT_ID", domain: "http://localhost:8787") as? Auth0EmbeddedAuth
        #expect(client?.url.absoluteString == "http://localhost:8787/")
    }

    @Test func theChallengePageMayBePlainHTTPOnlyWhenTheClientTalksPlainHTTP() {
        let local = Auth0EmbeddedAuth(clientId: "TEST_CLIENT_ID", url: URL(string: "http://localhost:8787/")!)
        let callback = URL(string: callbackString)!
        #expect(local.captchaPageURL(href: "http://localhost:8787/e/captcha?client_id=x", callbackURL: callback) != nil)
        #expect(local.captchaPageURL(href: "https://localhost:8787/e/captcha?client_id=x", callbackURL: callback) == nil)
    }
}
