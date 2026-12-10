import Testing
import Foundation
@testable import Auth0

// Dedicated mock — never share static state with other test suites.
private final class EmbeddedAuthEnrollMockProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data?))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = EmbeddedAuthEnrollMockProtocol.requestHandler else {
            fatalError("EmbeddedAuthEnrollMockProtocol requires a requestHandler")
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

private let enrollDomain = "test.auth0.com"

// MARK: - Helpers

private func makeEnrollClient() -> EmbeddedAuth {
    // The handler is shared, so one that an earlier test left behind must not answer for this one: until a test sets its
    // own, any request is a failure.
    EmbeddedAuthEnrollMockProtocol.requestHandler = { request in
        Issue.record("Unexpected request: \(request.httpMethod ?? "") \(request.url?.path ?? "")")
        throw URLError(.cannotConnectToHost)
    }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [EmbeddedAuthEnrollMockProtocol.self]
    return Auth0.embeddedAuth(clientId: "TEST_CLIENT_ID", domain: enrollDomain, session: URLSession(configuration: config))
}

private func enrollResponse(status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "https://\(enrollDomain)/")!, statusCode: status, httpVersion: nil, headerFields: nil)!
}

private func enrollJSON(_ object: [String: Any]) -> Data {
    // swiftlint:disable:next force_try
    try! JSONSerialization.data(withJSONObject: object)
}

private func enrollContinuation(session: String, description: String? = nil, next: [[String: Any]]) -> Data {
    var json: [String: Any] = ["error": "insufficient_authorization", "auth_session": session, "next": next]
    if let description { json["error_description"] = description }
    return enrollJSON(json)
}

private func enrollCredentials() -> Data {
    enrollJSON(["access_token": "test_access_token", "token_type": "Bearer", "id_token": "test_id_token", "expires_in": 86400])
}

private func requestBody(_ request: URLRequest) -> [String: Any]? {
    request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
}

/// Starts a flow whose first menu is `next` and returns the session it opened.
private func startFlow(_ client: EmbeddedAuth, next: [[String: Any]] = [["action": "action:enroll:totp:v1"]]) async {
    EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
        (enrollResponse(status: 403), enrollContinuation(session: "sess_001", next: next))
    }
    _ = try? await client.authorize(connection: "test-connection").start()
}

/// Runs a step that has to fail with an `EmbeddedAuthError` and returns that error. It records an issue, and returns `nil`,
/// when the step succeeds or fails with another kind of error.
private func expectFailure<Value>(sourceLocation: SourceLocation = #_sourceLocation,
                                  _ step: () async throws -> Value) async -> EmbeddedAuthError? {
    do {
        _ = try await step()
        Issue.record("Expected failure", sourceLocation: sourceLocation)
    } catch let error as EmbeddedAuthError {
        return error
    } catch {
        Issue.record("Wrong error type: \(error)", sourceLocation: sourceLocation)
    }
    return nil
}

/// Runs a step that has to answer that the flow goes on with `reason`, and returns the next actions of the answer. It
/// records an issue, and returns none, when the step ends in anything else.
private func expectContinuation<Value>(_ reason: EmbeddedAuthErrorReason.InsufficientAuthorization,
                                       sourceLocation: SourceLocation = #_sourceLocation,
                                       _ step: () async throws -> Value) async -> [NextAction] {
    guard let error = await expectFailure(sourceLocation: sourceLocation, step) else { return [] }
    guard case .insufficientAuthorization(let actual, let next) = error.reason, actual == reason else {
        Issue.record("Unexpected reason: \(error.reason)", sourceLocation: sourceLocation)
        return []
    }
    return next
}

/// Answers the request of `confirm`, the step that confirms a factor, with the recovery code step and the session
/// `sess_003`, and checks that the next request carries that session.
private func expectRecoveryCodeStep(on sut: EmbeddedAuth,
                                    sourceLocation: SourceLocation = #_sourceLocation,
                                    after confirm: () async throws -> Credentials) async {
    EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
        (enrollResponse(status: 403), enrollContinuation(session: "sess_003", next: [["action": "action:enroll:recovery-code:v1"]]))
    }
    let next = await expectContinuation(.none, sourceLocation: sourceLocation, confirm)
    #expect(next == [.enrollRecoveryCode], sourceLocation: sourceLocation)

    var body: [String: Any]?
    EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
        body = requestBody(req)
        return (enrollResponse(status: 403), enrollContinuation(session: "sess_004", next: [["action": "action:confirm:recovery-code:v1", "new_code": "ABCD-1234"]]))
    }
    _ = try? await sut.enrollRecoveryCode().start()
    #expect(body?["auth_session"] as? String == "sess_003", sourceLocation: sourceLocation)
}

/// A request of the enrollment steps, for the tests that every one of them has to pass.
enum MFAEnrollmentStep: Sendable, CustomTestStringConvertible {
    case enrollTotp
    case confirmTotp
    /// The delivery method, and the string the request has to carry for it.
    case enrollPhone(PhoneDeliveryMethod, wire: String)
    case enrollPush
    case enrollRecoveryCode

    static let all: [MFAEnrollmentStep] = [
        .enrollTotp, .confirmTotp, .enrollPhone(.text, wire: "text"), .enrollPhone(.voice, wire: "voice"), .enrollPush, .enrollRecoveryCode
    ]

    var testDescription: String {
        switch self {
        case .enrollTotp: return "enrollTotp()"
        case .confirmTotp: return "confirmTotp(_:)"
        case .enrollPhone(let method, _): return "enrollPhone(_:deliveryMethod: .\(method))"
        case .enrollPush: return "enrollPush()"
        case .enrollRecoveryCode: return "enrollRecoveryCode()"
        }
    }

    /// Sends the request of this step.
    func start(on client: EmbeddedAuth) async throws {
        switch self {
        case .enrollTotp: _ = try await client.enrollTotp().start()
        case .confirmTotp: _ = try await client.confirmTotp("123456").start()
        case .enrollPhone(let method, _): _ = try await client.enrollPhone("+14155550123", deliveryMethod: method).start()
        case .enrollPush: _ = try await client.enrollPush().start()
        case .enrollRecoveryCode: _ = try await client.enrollRecoveryCode().start()
        }
    }

    /// What the request of this step carries besides the session and the client id.
    var expectedBody: [String: String] {
        switch self {
        case .enrollTotp: return ["action": "action:enroll:totp:v1"]
        case .confirmTotp: return ["action": "action:confirm:totp:v1", "otp": "123456"]
        case .enrollPhone(_, let wire):
            return ["action": "action:enroll:phone:v1", "phone": "+14155550123", "delivery_method": wire]
        case .enrollPush: return ["action": "action:enroll:push:v1"]
        case .enrollRecoveryCode: return ["action": "action:enroll:recovery-code:v1"]
        }
    }
}

/// The actions the SDK reads from `next` of an `insufficient_authorization` answer.
private func parsedActions(_ next: [[String: Any]]) -> [NextAction] {
    let error = EmbeddedAuthError(info: ["error": "insufficient_authorization", "auth_session": "s", "next": next], statusCode: 403)
    guard case .insufficientAuthorization(_, let actions) = error.reason else { return [] }
    return actions
}

/// The `TotpUri` of the `.confirmTotp` entry the SDK reads from a menu entry with this `uri`. Tests of the values it reads
/// compare its parts and not the whole action, because a next action prints without its secrets: two different ones
/// would look the same in a failure message.
private func confirmTotpEntry(forUri uri: String) -> TotpUri? {
    for case .confirmTotp(let totp) in parsedActions([["action": "action:confirm:totp:v1", "uri": uri]]) {
        return totp
    }
    return nil
}

private let totpUri = "otpauth://totp/Auth0:alice@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Auth0&algorithm=SHA1&digits=6&period=30"

/// What the SDK reads from `totpUri`.
private let expectedTotp = TotpUri(uri: totpUri, secret: "JBSWY3DPEHPK3PXP", issuer: "Auth0", accountName: "alice@example.com")

/// The issuer and the account name the SDK reads from the label and the `issuer` item of an `otpauth` URI: the URI
/// after `otpauth://totp/`, then the issuer, then the account name. The cases keep the secret out of the way, so that a
/// failure points at the label.
private let totpLabelCases: [(String, String?, String?)] = [
    // The shapes the server sends: a literal colon between the parts, each part percent-encoded.
    ("Auth0:alice@example.com?secret=S&issuer=Auth0", "Auth0", "alice@example.com"),
    ("The%20fabrikam%20app:foo%40bar.baz?secret=S&issuer=The%20fabrikam%20app&algorithm=SHA1&digits=6&period=30",
     "The fabrikam app", "foo@bar.baz"),
    // The issuer is the `issuer` item, or else the part of the label before the first colon.
    ("Auth0:alice?secret=S", "Auth0", "alice"),
    ("Label:alice?secret=S&issuer=Item", "Item", "alice"),
    ("Auth0:alice?secret=S&issuer=", "Auth0", "alice"),
    ("Auth0:alice?secret=S&issuer", "Auth0", "alice"),
    ("Auth0:alice?secret=S&issuer=%20", "Auth0", "alice"),
    ("Auth0:alice?secret=S&issuer=First&issuer=Second", "First", "alice"),
    ("Auth0:alice?secret=S&issuer=%zz", "Auth0", "alice"),
    ("Auth0:alice?secret=S&%69ssuer=Other", "Other", "alice"),
    // A name that isn't valid percent-encoding is nothing, as a value like that is: that item isn't the `issuer` one.
    ("Auth0:alice?secret=S&issuer%zz=Other", "Auth0", "alice"),
    // The account name is the part of the label after the first colon, or the whole label when it has none.
    ("alice@example.com?secret=S&issuer=Auth0", "Auth0", "alice@example.com"),
    ("alice@example.com?secret=S", nil, "alice@example.com"),
    ("Acme:team:alice?secret=S", "Acme", "team:alice"),
    // Only a literal colon splits the label: the server percent-encodes a colon that is part of a name.
    ("Acme%3Ateam:alice?secret=S", "Acme:team", "alice"),
    ("Auth0%3Aalice?secret=S", nil, "Auth0:alice"),
    // Whatever the label doesn't carry is nil.
    ("Auth0:?secret=S", "Auth0", nil),
    (":alice?secret=S", nil, "alice"),
    ("%20:%20?secret=S", nil, nil),
    ("?secret=S&issuer=Auth0", "Auth0", nil),
    // Percent-encoding is removed and the whitespace around a part is trimmed. A plus is a plus in a label and a space
    // in the `issuer` item.
    ("Caf%C3%A9:Zo%C3%AB?secret=S", "Café", "Zoë"),
    ("Auth0:%20alice%20?secret=S", "Auth0", "alice"),
    ("Acme+Inc:alice+tag@example.com?secret=S", "Acme+Inc", "alice+tag@example.com"),
    ("alice?secret=S&issuer=Acme+Inc", "Acme Inc", "alice"),
    ("alice?secret=S&issuer=Acme%2BInc", "Acme+Inc", "alice"),
    // Raw characters a strict URI parser rejects are read as they are.
    ("My Company:alice@example.com?secret=S&issuer=My Company", "My Company", "alice@example.com"),
    ("Café \"Ünï\":Zoë?secret=S", "Café \"Ünï\"", "Zoë"),
    // A part that isn't valid percent-encoding is nil on its own: the other values are still read.
    ("Auth0:%zz?secret=S", "Auth0", nil),
    ("Bad%zz:alice?secret=S", nil, "alice"),
    ("Auth0:alice%FF?secret=S", "Auth0", nil),
    // Everything from the first "#" is the fragment.
    ("Auth0:alice#fragment?issuer=Other", "Auth0", "alice"),
    ("Auth0:alice?secret=S#fragment", "Auth0", "alice")
]

// MARK: - Suite

@Suite(.serialized)
struct EmbeddedAuthMFAEnrollmentClientTests {

    // MARK: Capabilities

    @Test func capabilitiesAllIncludesEnrollmentActions() {
        let all = EmbeddedCapability.all.map { $0.action.rawValue }
        #expect(all.contains("action:enroll:totp:v1"))
        #expect(all.contains("action:confirm:totp:v1"))
        #expect(all.contains("action:enroll:phone:v1"))
        #expect(all.contains("action:enroll:push:v1"))
        #expect(all.contains("action:enroll:recovery-code:v1"))
    }

    @Test func authorizeAdvertisesEnrollmentCapabilities() async {
        let sut = makeEnrollClient()
        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_001", next: [["action": "action:identify:email:v1"]]))
        }
        _ = try? await sut.authorize(connection: "test-connection").start()

        let capabilities = body?["capabilities"] as? [String] ?? []
        #expect(capabilities.contains("action:enroll:totp:v1"))
        #expect(capabilities.contains("action:confirm:totp:v1"))
        #expect(capabilities.contains("action:enroll:phone:v1"))
        #expect(capabilities.contains("action:enroll:push:v1"))
        #expect(capabilities.contains("action:enroll:recovery-code:v1"))
    }

    // MARK: Parsing the menu

    @Test func parsesEnrollTotp() {
        #expect(parsedActions([["action": "action:enroll:totp:v1"]]) == [.enrollTotp])
    }

    @Test func parsesConfirmTotpWithTheSecretReadFromTheUri() throws {
        let entry = try #require(confirmTotpEntry(forUri: totpUri))
        #expect(entry.uri == totpUri)
        #expect(entry.secret == "JBSWY3DPEHPK3PXP")
    }

    @Test func parsesConfirmTotpWithTheIssuerAndTheAccountNameReadFromTheUri() throws {
        let entry = try #require(confirmTotpEntry(forUri: totpUri))
        #expect(entry.issuer == "Auth0")
        #expect(entry.accountName == "alice@example.com")
        #expect(entry == expectedTotp)
    }

    @Test(arguments: totpLabelCases)
    func confirmTotpReadsTheIssuerAndTheAccountNameFromTheLabel(labelAndQuery: String, issuer: String?, accountName: String?) throws {
        let entry = try #require(confirmTotpEntry(forUri: "otpauth://totp/" + labelAndQuery))
        #expect(entry.issuer == issuer)
        #expect(entry.accountName == accountName)
    }

    @Test func confirmTotpHasNoAccountNameWhenTheUriHasNoPath() throws {
        let entry = try #require(confirmTotpEntry(forUri: "otpauth://totp?secret=JBSWY3DPEHPK3PXP&issuer=Auth0"))
        #expect(entry.accountName == nil)
        #expect(entry.issuer == "Auth0")
        #expect(entry.secret == "JBSWY3DPEHPK3PXP")
    }

    @Test(arguments: ["not a uri", "", "Auth0:alice"])
    func confirmTotpKeepsAUriItCannotReadWithoutValues(uri: String) throws {
        let entry = try #require(confirmTotpEntry(forUri: uri))
        #expect(entry.uri == uri)
        #expect(entry.secret == nil)
        #expect(entry.issuer == nil)
        #expect(entry.accountName == nil)
    }

    @Test func confirmTotpReadsEachValueOnItsOwn() throws {
        // A secret that isn't valid percent-encoding is left out, and the label is still read.
        let badSecret = try #require(confirmTotpEntry(forUri: "otpauth://totp/Auth0:alice?secret=%FF&issuer=Auth0"))
        #expect(badSecret.secret == nil)
        #expect(badSecret.issuer == "Auth0")
        #expect(badSecret.accountName == "alice")
        // A label that isn't valid percent-encoding leaves out the issuer and the account name, and the secret is still read.
        let badLabel = try #require(confirmTotpEntry(forUri: "otpauth://totp/%zz:%zz?secret=JBSWY3DPEHPK3PXP"))
        #expect(badLabel.secret == "JBSWY3DPEHPK3PXP")
        #expect(badLabel.issuer == nil)
        #expect(badLabel.accountName == nil)
    }

    @Test func confirmTotpHasNoSecretWhenTheUriHasNone() throws {
        let uri = "otpauth://totp/Auth0:alice@example.com?issuer=Auth0"
        let entry = try #require(confirmTotpEntry(forUri: uri))
        #expect(entry.uri == uri)
        #expect(entry.secret == nil)
    }

    @Test func confirmTotpHasNoSecretWhenTheUriHasNoQuery() throws {
        let uri = "otpauth://totp/Auth0:alice@example.com"
        let entry = try #require(confirmTotpEntry(forUri: uri))
        #expect(entry.secret == nil)
    }

    @Test(arguments: [
        "otpauth://totp/My Company:alice@example.com?secret=JBSWY3DPEHPK3PXP&issuer=My Company",
        "otpauth://totp/Café \"Ünï\":alice?secret=JBSWY3DPEHPK3PXP&issuer=Café",
        "otpauth://totp/a<b>{c}|d:alice?secret=JBSWY3DPEHPK3PXP",
        "otpauth://totp/Auth0:alice?issuer=Auth0&algorithm=SHA1&secret=JBSWY3DPEHPK3PXP&digits=6&period=30",
        "otpauth://totp/Auth0:alice?secret=JBSWY3DPEHPK3PXP#section",
        "otpauth://totp/Auth0:alice?%73ecret=JBSWY3DPEHPK3PXP",
        // An item whose name isn't valid percent-encoding is not the `secret` item, so the next one is.
        "otpauth://totp/Auth0:alice?se%zzcret=WRONGSECRET&secret=JBSWY3DPEHPK3PXP"
    ])
    func confirmTotpReadsTheSecretWhateverElseTheUriHolds(uri: String) throws {
        let entry = try #require(confirmTotpEntry(forUri: uri))
        #expect(entry.secret == "JBSWY3DPEHPK3PXP")
    }

    @Test func confirmTotpDecodesAPercentEncodedSecret() throws {
        let entry = try #require(confirmTotpEntry(forUri: "otpauth://totp/Auth0:alice?secret=JBSWY%33DPEHPK3PXP"))
        #expect(entry.secret == "JBSWY3DPEHPK3PXP")
    }

    @Test func confirmTotpTakesTheFirstSecretItem() throws {
        let entry = try #require(confirmTotpEntry(forUri: "otpauth://totp/Auth0:alice?secret=FIRSTSECRET&secret=SECONDSECRET"))
        #expect(entry.secret == "FIRSTSECRET")
    }

    @Test(arguments: [
        "otpauth://totp/Auth0:alice?secret=",
        "otpauth://totp/Auth0:alice?secret",
        "otpauth://totp/Auth0:alice?secret=&secret=JBSWY3DPEHPK3PXP",
        "otpauth://totp/Auth0:alice?secret&secret=JBSWY3DPEHPK3PXP",
        "otpauth://totp/Auth0:alice?mysecret=JBSWY3DPEHPK3PXP&Secret=JBSWY3DPEHPK3PXP",
        "otpauth://totp/Auth0:alice#secret=JBSWY3DPEHPK3PXP",
        "otpauth://totp/A:b#frag?secret=JBSWY3DPEHPK3PXP",
        "otpauth://totp/A#1:b?secret=JBSWY3DPEHPK3PXP",
        "otpauth://totp/Auth0:alice?secret=%FF"
    ])
    func confirmTotpHasNoSecretWhenTheUriHasNoUsableSecretItem(uri: String) throws {
        let entry = try #require(confirmTotpEntry(forUri: uri))
        #expect(entry.secret == nil)
    }

    @Test func dropsConfirmTotpWithoutAUri() {
        #expect(parsedActions([["action": "action:confirm:totp:v1"]]).isEmpty)
    }

    @Test func parsesEnrollPhoneDeliveryMethods() {
        let actions = parsedActions([["action": "action:enroll:phone:v1", "delivery_methods": ["text", "voice"]]])
        #expect(actions == [.enrollPhone(deliveryMethods: [.text, .voice])])
    }

    @Test func enrollPhoneLeavesOutDeliveryMethodsItDoesNotKnow() {
        let actions = parsedActions([["action": "action:enroll:phone:v1", "delivery_methods": ["text", "carrier_pigeon"]]])
        #expect(actions == [.enrollPhone(deliveryMethods: [.text])])
    }

    @Test func enrollPhoneKeepsAnEmptyListOfDeliveryMethods() {
        let actions = parsedActions([["action": "action:enroll:phone:v1", "delivery_methods": [String]()]])
        #expect(actions == [.enrollPhone(deliveryMethods: [])])
    }

    @Test func enrollPhoneKeepsTheActionWhenItKnowsNoneOfTheDeliveryMethods() {
        let actions = parsedActions([["action": "action:enroll:phone:v1", "delivery_methods": ["carrier_pigeon", "fax"]]])
        #expect(actions == [.enrollPhone(deliveryMethods: [])])
    }

    @Test func dropsEnrollPhoneWithoutDeliveryMethods() {
        #expect(parsedActions([["action": "action:enroll:phone:v1"]]).isEmpty)
    }

    @Test func dropsEnrollPhoneWhenDeliveryMethodsIsNotAList() {
        #expect(parsedActions([["action": "action:enroll:phone:v1", "delivery_methods": "text"]]).isEmpty)
    }

    @Test func dropsEnrollPhoneWhenADeliveryMethodIsNotAString() {
        // The API sends a list of strings. A list with anything else in it is not what the spec describes, so the offer is
        // dropped like any other entry the SDK can't read, as `challengePhone` is.
        let actions = parsedActions([["action": "action:enroll:phone:v1", "delivery_methods": ["text", 1]]])
        #expect(actions.isEmpty)
    }

    @Test func parsesEnrollPushStoreLinksAndAppName() {
        let actions = parsedActions([[
            "action": "action:enroll:push:v1",
            "apple_app_link": "https://apps.apple.com/app/guardian",
            "google_app_link": "https://play.google.com/store/apps/details?id=guardian",
            "app_name": "Auth0 Guardian"
        ]])
        #expect(actions == [.enrollPush(appleAppLink: "https://apps.apple.com/app/guardian",
                                        googleAppLink: "https://play.google.com/store/apps/details?id=guardian",
                                        appName: "Auth0 Guardian")])
    }

    @Test func enrollPushValuesAreOptional() {
        let actions = parsedActions([["action": "action:enroll:push:v1"]])
        #expect(actions == [.enrollPush(appleAppLink: nil, googleAppLink: nil, appName: nil)])
    }

    @Test func enrollPushReadsEachValueOnItsOwn() {
        // A value that isn't a string is left out, and the others are still read.
        let actions = parsedActions([[
            "action": "action:enroll:push:v1",
            "apple_app_link": 1,
            "google_app_link": "https://play.google.com/store/apps/details?id=guardian",
            "app_name": ["Auth0 Guardian"]
        ]])
        #expect(actions == [.enrollPush(appleAppLink: nil,
                                        googleAppLink: "https://play.google.com/store/apps/details?id=guardian",
                                        appName: nil)])
    }

    @Test func parsesEnrollRecoveryCode() {
        #expect(parsedActions([["action": "action:enroll:recovery-code:v1"]]) == [.enrollRecoveryCode])
    }

    @Test func parsesVerifyOobWithTheEnrollmentUri() {
        let actions = parsedActions([["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian?enrollment_tx_id=abc"]])
        #expect(actions == [.verifyOob(pollInMs: 2000, uri: "otpauth://guardian?enrollment_tx_id=abc")])
    }

    @Test func verifyOobOfAPushChallengeHasNoUri() {
        #expect(parsedActions([["action": "action:verify:oob:v1", "poll_in_ms": 2000]]) == [.verifyOob(pollInMs: 2000, uri: nil)])
    }

    @Test func parsesAMenuOfEnrollableFactorsInServerOrder() {
        let actions = parsedActions([
            ["action": "action:enroll:push:v1"],
            ["action": "action:enroll:totp:v1"],
            ["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]
        ])
        #expect(actions == [.enrollPush(appleAppLink: nil, googleAppLink: nil, appName: nil),
                            .enrollTotp,
                            .enrollPhone(deliveryMethods: [.text])])
    }

    // MARK: Every step

    @Test(arguments: MFAEnrollmentStep.all)
    func aStepFailsLocallyWithNoSession(step: MFAEnrollmentStep) async {
        // No handler is set: a request would be recorded as an issue.
        let sut = makeEnrollClient()
        let error = await expectFailure { try await step.start(on: sut) }
        #expect(error?.code == "no_active_session")
        #expect(error?.statusCode == 0)
    }

    @Test(arguments: MFAEnrollmentStep.all)
    func aStepSendsTheCorrectBody(step: MFAEnrollmentStep) async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: []))
        }
        _ = try? await step.start(on: sut)

        var expected = step.expectedBody
        expected["auth_session"] = "sess_001"
        expected["client_id"] = "TEST_CLIENT_ID"
        #expect(body as? [String: String] == expected)
    }

    // MARK: enrollTotp

    @Test func enrollTotpDeliversTheConfirmationStepAndRotatesTheSession() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:confirm:totp:v1", "uri": totpUri]]))
        }
        let next = await expectContinuation(.none) { try await sut.enrollTotp().start() }
        #expect(next == [.confirmTotp(totp: expectedTotp)])

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_003", next: []))
        }
        _ = try? await sut.confirmTotp("123456").start()
        #expect(body?["auth_session"] as? String == "sess_002")
    }

    // MARK: confirmTotp

    @Test func confirmTotpExchangesTheAuthorizationCodeWithTheFlowVerifier() async throws {
        let sut = makeEnrollClient()
        var challenge: String?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            challenge = requestBody(req)?["code_challenge"] as? String
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_001", next: [["action": "action:confirm:totp:v1", "uri": totpUri]]))
        }
        _ = try? await sut.authorize(connection: "test-connection").start()

        var tokenBody: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            if req.url?.path.hasSuffix("/oauth/token") == true {
                tokenBody = requestBody(req)
                return (enrollResponse(status: 200), enrollCredentials())
            }
            return (enrollResponse(status: 200), enrollJSON(["authorization_code": "auth0_ac_test123"]))
        }
        let credentials = try await sut.confirmTotp("123456").start()

        #expect(credentials.accessToken == "test_access_token")
        #expect(tokenBody?["grant_type"] as? String == "authorization_code")
        #expect(tokenBody?["code"] as? String == "auth0_ac_test123")
        let verifier = try #require(tokenBody?["code_verifier"] as? String)
        #expect(ChallengeGenerator(verifier: verifier).challenge == challenge)
    }

    @Test func confirmTotpWithAWrongCodeLetsTheUserRetry() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403),
             enrollContinuation(session: "sess_002", description: "invalid_code", next: [["action": "action:confirm:totp:v1", "uri": totpUri]]))
        }
        let next = await expectContinuation(.invalidCode) { try await sut.confirmTotp("000000").start() }
        #expect(next == [.confirmTotp(totp: expectedTotp)])

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            if req.url?.path.hasSuffix("/oauth/token") == true { return (enrollResponse(status: 200), enrollCredentials()) }
            body = requestBody(req)
            return (enrollResponse(status: 200), enrollJSON(["authorization_code": "auth0_ac_test123"]))
        }
        _ = try? await sut.confirmTotp("123456").start()
        #expect(body?["auth_session"] as? String == "sess_002")
    }

    @Test func confirmTotpCanContinueWithTheRecoveryCodeStep() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        await expectRecoveryCodeStep(on: sut) { try await sut.confirmTotp("123456").start() }
    }

    @Test func confirmTotpKeepsTheSessionAfterANetworkFailure() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in throw URLError(.notConnectedToInternet) }
        let error = await expectFailure { try await sut.confirmTotp("123456").start() }
        guard case .network? = error?.reason else {
            Issue.record("Unexpected reason: \(String(describing: error?.reason))")
            return
        }

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            if req.url?.path.hasSuffix("/oauth/token") == true { return (enrollResponse(status: 200), enrollCredentials()) }
            body = requestBody(req)
            return (enrollResponse(status: 200), enrollJSON(["authorization_code": "auth0_ac_test123"]))
        }
        _ = try? await sut.confirmTotp("123456").start()
        #expect(body?["auth_session"] as? String == "sess_001")
    }

    // MARK: enrollPhone

    @Test func enrollPhoneIsConfirmedWithTheOobCode() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:verify:otp:v1", "channel": "sms", "identifier": "+1*****123"]]))
        }
        let next = await expectContinuation(.none) { try await sut.enrollPhone("+14155550123", deliveryMethod: .text).start() }
        #expect(next == [.verifyOTP(channel: .sms, identifier: "+1*****123")])

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            if req.url?.path.hasSuffix("/oauth/token") == true { return (enrollResponse(status: 200), enrollCredentials()) }
            body = requestBody(req)
            return (enrollResponse(status: 200), enrollJSON(["authorization_code": "auth0_ac_test123"]))
        }
        let credentials = try? await sut.verifyOtp("123456", type: .oob).start()

        #expect(credentials?.accessToken == "test_access_token")
        #expect(body?["auth_session"] as? String == "sess_002")
        #expect(body?["type"] as? String == "oob")
    }

    @Test func phoneEnrollmentCanContinueWithTheRecoveryCodeStep() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]])
        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:verify:otp:v1", "channel": "sms", "identifier": "+1*****123"]]))
        }
        _ = try? await sut.enrollPhone("+14155550123", deliveryMethod: .text).start()

        await expectRecoveryCodeStep(on: sut) { try await sut.verifyOtp("123456", type: .oob).start() }
    }

    @Test func enrollPhoneWithARejectedNumberLetsTheUserTryAnother() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403),
             enrollContinuation(session: "sess_002", description: "invalid_phone",
                                next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]]))
        }
        let next = await expectContinuation(.invalidPhone) { try await sut.enrollPhone("123", deliveryMethod: .text).start() }
        #expect(next == [.enrollPhone(deliveryMethods: [.text])])

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_003", next: [["action": "action:verify:otp:v1", "channel": "sms"]]))
        }
        _ = try? await sut.enrollPhone("+14155550123", deliveryMethod: .text).start()
        #expect(body?["auth_session"] as? String == "sess_002")
    }

    @Test func enrollPhoneAtTheMessageLimitReportsTooManyRequests() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403),
             enrollContinuation(session: "sess_002", description: "too_many_requests",
                                next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]]))
        }
        let next = await expectContinuation(.tooManyRequests) { try await sut.enrollPhone("+14155550123", deliveryMethod: .text).start() }
        #expect(next == [.enrollPhone(deliveryMethods: [.text])])
    }

    // MARK: enrollPush

    @Test func enrollPushIsConfirmedByPollingVerifyOob() async throws {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:push:v1"]])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian"]]))
        }
        let started = await expectContinuation(.none) { try await sut.enrollPush().start() }
        #expect(started == [.verifyOob(pollInMs: 2000, uri: "otpauth://guardian")])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403),
             enrollContinuation(session: "sess_003", description: "authorization_pending",
                                next: [["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian"]]))
        }
        let pending = await expectContinuation(.authorizationPending) { try await sut.verifyOob().start() }
        #expect(pending == [.verifyOob(pollInMs: 2000, uri: "otpauth://guardian")])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            if req.url?.path.hasSuffix("/oauth/token") == true { return (enrollResponse(status: 200), enrollCredentials()) }
            #expect(requestBody(req)?["auth_session"] as? String == "sess_003")
            return (enrollResponse(status: 200), enrollJSON(["authorization_code": "auth0_ac_test123"]))
        }
        let credentials = try await sut.verifyOob().start()
        #expect(credentials.accessToken == "test_access_token")
    }

    @Test func pushEnrollmentCanContinueWithTheRecoveryCodeStep() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:push:v1"]])
        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian"]]))
        }
        _ = try? await sut.enrollPush().start()

        await expectRecoveryCodeStep(on: sut) { try await sut.verifyOob().start() }
    }

    @Test func aPushEnrollmentThatExpiredCanStartOver() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:push:v1"], ["action": "action:enroll:totp:v1"]])
        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian?tx=1"]]))
        }
        _ = try? await sut.enrollPush().start()

        // The QR code expires: the server restarts the enrollment, with a new session and the enroll actions again.
        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403),
             enrollContinuation(session: "sess_003", description: "enrollment_expired",
                                next: [["action": "action:enroll:push:v1"], ["action": "action:enroll:totp:v1"]]))
        }
        let offered = await expectContinuation(.enrollmentExpired) { try await sut.verifyOob().start() }
        #expect(offered == [.enrollPush(appleAppLink: nil, googleAppLink: nil, appName: nil), .enrollTotp])

        // Starting over carries the new session and answers with a new QR code.
        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_004", next: [["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian?tx=2"]]))
        }
        let again = await expectContinuation(.none) { try await sut.enrollPush().start() }
        #expect(body?["action"] as? String == "action:enroll:push:v1")
        #expect(body?["auth_session"] as? String == "sess_003")
        #expect(again == [.verifyOob(pollInMs: 2000, uri: "otpauth://guardian?tx=2")])
    }

    // MARK: Whole flow

    @Test func totpEnrollmentThenRecoveryCodeSignsTheUserIn() async throws {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [
            ["action": "action:enroll:push:v1"],
            ["action": "action:enroll:totp:v1"],
            ["action": "action:enroll:phone:v1", "delivery_methods": ["text", "voice"]]
        ])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:confirm:totp:v1", "uri": totpUri]]))
        }
        _ = try? await sut.enrollTotp().start()

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_003", next: [["action": "action:enroll:recovery-code:v1"]]))
        }
        _ = try? await sut.confirmTotp("123456").start()

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_004", next: [["action": "action:confirm:recovery-code:v1", "new_code": "ABCD-1234"]]))
        }
        let next = await expectContinuation(.none) { try await sut.enrollRecoveryCode().start() }
        #expect(next == [.confirmRecoveryCode(newCode: "ABCD-1234")])

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            if req.url?.path.hasSuffix("/oauth/token") == true { return (enrollResponse(status: 200), enrollCredentials()) }
            body = requestBody(req)
            return (enrollResponse(status: 200), enrollJSON(["authorization_code": "auth0_ac_test123"]))
        }
        let credentials = try await sut.confirmRecoveryCode().start()

        #expect(credentials.accessToken == "test_access_token")
        #expect(body?["auth_session"] as? String == "sess_004")
    }

    // MARK: Terminal answers

    @Test func tooManyAuthenticatorsIsTerminalAndEndsTheFlow() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollJSON(["error": "access_denied", "error_description": "too_many_authenticators"]))
        }
        let denied = await expectFailure { try await sut.enrollTotp().start() }
        guard case .tooManyAuthenticators? = denied?.reason else {
            Issue.record("Unexpected reason: \(String(describing: denied?.reason))")
            return
        }

        // The flow has ended: the session is gone, and the same handler would answer a request that was sent anyway.
        let ended = await expectFailure { try await sut.enrollTotp().start() }
        #expect(ended?.code == "no_active_session")
    }

    @Test func noEligibleFactorsStillReportsNoEligibleFactors() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollJSON(["error": "access_denied", "error_description": "no_eligible_factors"]))
        }
        let denied = await expectFailure { try await sut.enrollTotp().start() }
        guard case .noEligibleFactors? = denied?.reason else {
            Issue.record("Unexpected reason: \(String(describing: denied?.reason))")
            return
        }
    }
}
