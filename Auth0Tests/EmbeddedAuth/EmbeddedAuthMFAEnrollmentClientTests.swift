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

/// The actions the SDK reads from `next` of an `insufficient_authorization` answer.
private func parsedActions(_ next: [[String: Any]]) -> [NextAction] {
    let error = EmbeddedAuthError(info: ["error": "insufficient_authorization", "auth_session": "s", "next": next], statusCode: 403)
    guard case .insufficientAuthorization(_, let actions) = error.reason else { return [] }
    return actions
}

/// The `.confirmTotp` entry the SDK reads from a menu entry with this `uri`. Tests of the secret compare its parts and
/// not the whole action, because a next action prints without its secrets: two different ones would look the same in a
/// failure message.
private func confirmTotpEntry(forUri uri: String) -> (uri: String, secret: String?)? {
    for case .confirmTotp(let readUri, let secret) in parsedActions([["action": "action:confirm:totp:v1", "uri": uri]]) {
        return (readUri, secret)
    }
    return nil
}

private let totpUri = "otpauth://totp/Auth0:alice@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Auth0&algorithm=SHA1&digits=6&period=30"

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
        "otpauth://totp/Auth0:alice?%73ecret=JBSWY3DPEHPK3PXP"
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

    @Test func dropsEnrollPhoneWithoutDeliveryMethods() {
        #expect(parsedActions([["action": "action:enroll:phone:v1"]]).isEmpty)
    }

    @Test func parsesEnrollPushStoreLinks() {
        let actions = parsedActions([[
            "action": "action:enroll:push:v1",
            "apple_app_link": "https://apps.apple.com/app/guardian",
            "google_app_link": "https://play.google.com/store/apps/details?id=guardian"
        ]])
        #expect(actions == [.enrollPush(appleAppLink: "https://apps.apple.com/app/guardian",
                                        googleAppLink: "https://play.google.com/store/apps/details?id=guardian")])
    }

    @Test func enrollPushStoreLinksAreOptional() {
        #expect(parsedActions([["action": "action:enroll:push:v1"]]) == [.enrollPush(appleAppLink: nil, googleAppLink: nil)])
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
        #expect(actions == [.enrollPush(appleAppLink: nil, googleAppLink: nil),
                            .enrollTotp,
                            .enrollPhone(deliveryMethods: [.text])])
    }

    // MARK: enrollTotp

    @Test func enrollTotpFailsLocallyWithNoSession() async {
        let sut = makeEnrollClient()
        do {
            _ = try await sut.enrollTotp().start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            #expect(error.code == "no_active_session")
            #expect(error.statusCode == 0)
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test func enrollTotpSendsCorrectBody() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:confirm:totp:v1", "uri": totpUri]]))
        }
        _ = try? await sut.enrollTotp().start()

        #expect(body?["action"] as? String == "action:enroll:totp:v1")
        #expect(body?["auth_session"] as? String == "sess_001")
        #expect(body?["client_id"] as? String == "TEST_CLIENT_ID")
        #expect(body?.count == 3)
    }

    @Test func enrollTotpDeliversTheConfirmationStepAndRotatesTheSession() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:confirm:totp:v1", "uri": totpUri]]))
        }
        do {
            _ = try await sut.enrollTotp().start()
            Issue.record("Expected a continuation")
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(.none, let next) = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
            #expect(next == [.confirmTotp(uri: totpUri, secret: "JBSWY3DPEHPK3PXP")])
        } catch {
            Issue.record("Wrong error type: \(error)")
        }

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_003", next: []))
        }
        _ = try? await sut.confirmTotp("123456").start()
        #expect(body?["auth_session"] as? String == "sess_002")
    }

    // MARK: confirmTotp

    @Test func confirmTotpFailsLocallyWithNoSession() async {
        let sut = makeEnrollClient()
        do {
            _ = try await sut.confirmTotp("123456").start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            #expect(error.code == "no_active_session")
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test func confirmTotpSendsCorrectBody() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            if req.url?.path.hasSuffix("/oauth/token") == true { return (enrollResponse(status: 200), enrollCredentials()) }
            body = requestBody(req)
            return (enrollResponse(status: 200), enrollJSON(["authorization_code": "auth0_ac_test123"]))
        }
        _ = try? await sut.confirmTotp("123456").start()

        #expect(body?["action"] as? String == "action:confirm:totp:v1")
        #expect(body?["otp"] as? String == "123456")
        #expect(body?["auth_session"] as? String == "sess_001")
        #expect(body?["client_id"] as? String == "TEST_CLIENT_ID")
        #expect(body?.count == 4)
    }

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
        do {
            _ = try await sut.confirmTotp("000000").start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(.invalidCode, let next) = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
            #expect(next == [.confirmTotp(uri: totpUri, secret: "JBSWY3DPEHPK3PXP")])
        } catch {
            Issue.record("Wrong error type: \(error)")
        }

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

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:enroll:recovery-code:v1"]]))
        }
        do {
            _ = try await sut.confirmTotp("123456").start()
            Issue.record("Expected a continuation")
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(.none, let next) = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
            #expect(next == [.enrollRecoveryCode])
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test func confirmTotpKeepsTheSessionAfterANetworkFailure() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await sut.confirmTotp("123456").start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            guard case .network = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
        } catch {
            Issue.record("Wrong error type: \(error)")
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

    @Test func enrollPhoneFailsLocallyWithNoSession() async {
        let sut = makeEnrollClient()
        do {
            _ = try await sut.enrollPhone("+14155550123", deliveryMethod: .text).start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            #expect(error.code == "no_active_session")
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test(arguments: [(PhoneDeliveryMethod.text, "text"), (PhoneDeliveryMethod.voice, "voice")])
    func enrollPhoneSendsCorrectBody(method: PhoneDeliveryMethod, wire: String) async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text", "voice"]]])

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:verify:otp:v1", "channel": "sms"]]))
        }
        _ = try? await sut.enrollPhone("+14155550123", deliveryMethod: method).start()

        #expect(body?["action"] as? String == "action:enroll:phone:v1")
        #expect(body?["phone"] as? String == "+14155550123")
        #expect(body?["delivery_method"] as? String == wire)
        #expect(body?["auth_session"] as? String == "sess_001")
        #expect(body?["client_id"] as? String == "TEST_CLIENT_ID")
        #expect(body?.count == 5)
    }

    @Test func enrollPhoneIsConfirmedWithTheOobCode() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:verify:otp:v1", "channel": "sms", "identifier": "+1*****123"]]))
        }
        do {
            _ = try await sut.enrollPhone("+14155550123", deliveryMethod: .text).start()
            Issue.record("Expected a continuation")
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(.none, let next) = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
            #expect(next == [.verifyOTP(channel: .sms, identifier: "+1*****123")])
        } catch {
            Issue.record("Wrong error type: \(error)")
        }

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

    @Test func enrollPhoneWithARejectedNumberLetsTheUserTryAnother() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403),
             enrollContinuation(session: "sess_002", description: "invalid_phone",
                                next: [["action": "action:enroll:phone:v1", "delivery_methods": ["text"]]]))
        }
        do {
            _ = try await sut.enrollPhone("123", deliveryMethod: .text).start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(.invalidPhone, let next) = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
            #expect(next == [.enrollPhone(deliveryMethods: [.text])])
        } catch {
            Issue.record("Wrong error type: \(error)")
        }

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
        do {
            _ = try await sut.enrollPhone("+14155550123", deliveryMethod: .text).start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(.tooManyRequests, _) = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    // MARK: enrollPush

    @Test func enrollPushFailsLocallyWithNoSession() async {
        let sut = makeEnrollClient()
        do {
            _ = try await sut.enrollPush().start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            #expect(error.code == "no_active_session")
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test func enrollPushSendsCorrectBody() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:push:v1"]])

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian"]]))
        }
        _ = try? await sut.enrollPush().start()

        #expect(body?["action"] as? String == "action:enroll:push:v1")
        #expect(body?["auth_session"] as? String == "sess_001")
        #expect(body?["client_id"] as? String == "TEST_CLIENT_ID")
        #expect(body?.count == 3)
    }

    @Test func enrollPushIsConfirmedByPollingVerifyOob() async throws {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:push:v1"]])

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian"]]))
        }
        do {
            _ = try await sut.enrollPush().start()
            Issue.record("Expected a continuation")
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(.none, let next) = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
            #expect(next == [.verifyOob(pollInMs: 2000, uri: "otpauth://guardian")])
        }

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403),
             enrollContinuation(session: "sess_003", description: "authorization_pending",
                                next: [["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian"]]))
        }
        do {
            _ = try await sut.verifyOob().start()
            Issue.record("Expected the push to be pending")
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(.authorizationPending, let next) = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
            #expect(next == [.verifyOob(pollInMs: 2000, uri: "otpauth://guardian")])
        }

        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            if req.url?.path.hasSuffix("/oauth/token") == true { return (enrollResponse(status: 200), enrollCredentials()) }
            #expect(requestBody(req)?["auth_session"] as? String == "sess_003")
            return (enrollResponse(status: 200), enrollJSON(["authorization_code": "auth0_ac_test123"]))
        }
        let credentials = try await sut.verifyOob().start()
        #expect(credentials.accessToken == "test_access_token")
    }

    // MARK: enrollRecoveryCode

    @Test func enrollRecoveryCodeFailsLocallyWithNoSession() async {
        let sut = makeEnrollClient()
        do {
            _ = try await sut.enrollRecoveryCode().start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            #expect(error.code == "no_active_session")
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test func enrollRecoveryCodeSendsCorrectBody() async {
        let sut = makeEnrollClient()
        await startFlow(sut, next: [["action": "action:enroll:recovery-code:v1"]])

        var body: [String: Any]?
        EmbeddedAuthEnrollMockProtocol.requestHandler = { req in
            body = requestBody(req)
            return (enrollResponse(status: 403), enrollContinuation(session: "sess_002", next: [["action": "action:confirm:recovery-code:v1", "new_code": "ABCD-1234"]]))
        }
        _ = try? await sut.enrollRecoveryCode().start()

        #expect(body?["action"] as? String == "action:enroll:recovery-code:v1")
        #expect(body?["auth_session"] as? String == "sess_001")
        #expect(body?["client_id"] as? String == "TEST_CLIENT_ID")
        #expect(body?.count == 3)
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
        do {
            _ = try await sut.enrollRecoveryCode().start()
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(_, let next) = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
            #expect(next == [.confirmRecoveryCode(newCode: "ABCD-1234")])
        }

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
        do {
            _ = try await sut.enrollTotp().start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            guard case .tooManyAuthenticators = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
        } catch {
            Issue.record("Wrong error type: \(error)")
        }

        do {
            _ = try await sut.enrollTotp().start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            #expect(error.code == "no_active_session")
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }

    @Test func noEligibleFactorsStillReportsNoEligibleFactors() async {
        let sut = makeEnrollClient()
        await startFlow(sut)

        EmbeddedAuthEnrollMockProtocol.requestHandler = { _ in
            (enrollResponse(status: 403), enrollJSON(["error": "access_denied", "error_description": "no_eligible_factors"]))
        }
        do {
            _ = try await sut.enrollTotp().start()
            Issue.record("Expected failure")
        } catch let error as EmbeddedAuthError {
            guard case .noEligibleFactors = error.reason else {
                Issue.record("Unexpected reason: \(error.reason)")
                return
            }
        } catch {
            Issue.record("Wrong error type: \(error)")
        }
    }
}
