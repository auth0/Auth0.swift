#if WEB_AUTH_PLATFORM
import Testing
import Foundation
@testable import Auth0

private typealias Mock = ConsentsMockURLProtocol

private let BaseURL = URL(string: "https://\(TestDomain)/me/v1")! // swiftlint:disable:this force_unwrapping

private func consentJSON(id: String = "cns_1") -> String {
    return """
    {"id":"\(id)","requested_details":{"binding_message":"Pay","audience":"https://api.example.com"},\
    "created_at":"2026-04-14T12:00:00.000Z","expires_at":"2026-04-14T13:00:00.000Z"}
    """
}

private func errorJSON(status: Int, code: String, title: String) -> Data {
    return Data("{\"type\":\"\(code)\",\"status\":\(status),\"title\":\"\(title)\",\"detail\":\"Detail.\"}".utf8)
}

private func decisionJSON(_ status: String) -> Data {
    return Data("{\"consent_id\":\"cns_1\",\"status\":\"\(status)\"}".utf8)
}

@Suite(.serialized)
struct Auth0MyAccountConsentsTests {

    let env = TestEnvironment()
    let token = generateJWT(sub: TestSub).string

    init() {
        Mock.reset()
    }

    private func client(token: String? = nil, dpop: DPoP? = nil) -> Auth0MyAccountConsents {
        return Auth0MyAccountConsents(token: token ?? self.token,
                                      url: BaseURL,
                                      session: Mock.session(),
                                      dpop: dpop,
                                      environment: env.environment)
    }

    private func stub(status: Int, body: Data? = nil) {
        Mock.handler = { _ in (status, ["Content-Type": "application/json"], body) }
    }

    private func failure<T: Sendable>(of request: any Requestable<T, MyAccountError>) async -> MyAccountError? {
        do {
            _ = try await request.start()
            return nil
        } catch {
            return error as? MyAccountError
        }
    }

    private func consent(id: String = "cns_1") throws -> Consent {
        let object = try #require(JSONSerialization.jsonObject(with: Data(consentJSON(id: id).utf8)) as? [String: Any])
        return try #require(Consent(json: object))
    }

    private func body(of captured: Mock.Captured) throws -> [String: Any] {
        let data = try #require(captured.body)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - getConsents

    @Test func getConsentsDecodesTheWrapper() async throws {
        stub(status: 200, body: Data("{\"consents\":[\(consentJSON(id: "cns_1")),\(consentJSON(id: "cns_2"))]}".utf8))

        let consents = try await client().getConsents().start()

        let captured = try #require(Mock.captured.first)
        #expect(captured.request.httpMethod == "GET")
        #expect(captured.request.url?.path == "/me/v1/consents")
        #expect(captured.request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
        #expect(consents.map(\.id) == ["cns_1", "cns_2"])
    }

    @Test func getConsentsDecodesAnEmptyList() async throws {
        stub(status: 200, body: Data("{\"consents\":[]}".utf8))

        #expect(try await client().getConsents().start().isEmpty)
    }

    @Test func getConsentsFailsWithoutTheWrapper() async {
        stub(status: 200, body: Data("[\(consentJSON())]".utf8))

        let error = await failure(of: client().getConsents())

        guard case .dataCorrupted(let context) = error?.cause as? DecodingError else {
            Issue.record("Expected a DecodingError.dataCorrupted")
            return
        }
        #expect(context.codingPath.map(\.stringValue) == ["consents"])
        #expect(context.debugDescription == "Expected an object with a \"consents\" array.")
    }

    @Test func getConsentsFailsWhenAnItemIsInvalid() async {
        stub(status: 200, body: Data("{\"consents\":[\(consentJSON()),{\"id\":\"cns_2\"}]}".utf8))

        let error = await failure(of: client().getConsents())

        guard case .dataCorrupted(let context) = error?.cause as? DecodingError else {
            Issue.record("Expected a DecodingError.dataCorrupted")
            return
        }
        #expect(context.codingPath.map(\.stringValue) == ["consents", "Index 1"])
        #expect(context.codingPath.last?.intValue == 1)
        #expect(context.debugDescription == "Invalid consent at index 1 (id: cns_2).")
    }

    @Test(arguments: [401, 403, 500])
    func getConsentsMapsServerErrors(status: Int) async {
        stub(status: status, body: errorJSON(status: status, code: "error", title: "Error"))

        let error = await failure(of: client().getConsents())

        #expect(error?.statusCode == status)
    }

    // MARK: - getConsent

    @Test func getConsentDecodes() async throws {
        stub(status: 200, body: Data(consentJSON(id: "cns_abc").utf8))

        let consent = try await client().getConsent(by: "cns_abc").start()

        let captured = try #require(Mock.captured.first)
        #expect(captured.request.httpMethod == "GET")
        #expect(captured.request.url?.path == "/me/v1/consents/cns_abc")
        #expect(consent.id == "cns_abc")
    }

    @Test func getConsentPercentEncodesTheId() async throws {
        stub(status: 200, body: Data(consentJSON().utf8))

        _ = try await client().getConsent(by: "a/b c%d").start()

        let url = try #require(Mock.captured.first?.request.url)
        #expect(url.absoluteString == "https://\(TestDomain)/me/v1/consents/a%2Fb%20c%25d")
    }

    @Test func getConsentLeavesAPlainIdUnchanged() async throws {
        stub(status: 200, body: Data(consentJSON(id: "cns_123").utf8))

        _ = try await client().getConsent(by: "cns_123").start()

        let url = try #require(Mock.captured.first?.request.url)
        #expect(url.absoluteString == "https://\(TestDomain)/me/v1/consents/cns_123")
    }

    @Test func approveAndDenyPercentEncodeTheConsentIdInTheDecideURL() async throws {
        try registerKey()
        stub(status: 200, body: decisionJSON("approved"))
        let slashed = try consent(id: "a/b")

        _ = try await client().approve(slashed, signature: ConsentSignature(jws: "a.b.c", kid: TestKid)).start()
        _ = try await client().deny(slashed).start()

        #expect(Mock.captured.count == 2)
        for captured in Mock.captured {
            #expect(captured.request.url?.absoluteString == "https://\(TestDomain)/me/v1/consents/a%2Fb/decide")
        }
    }

    @Test func approveFailsForASignatureMadeForAnotherConsent() async throws {
        try registerKey()
        stub(status: 200, body: decisionJSON("approved"))

        let error = await failure(of: client().approve(try consent(id: "cns_1"),
                                                       signature: ConsentSignature(jws: "a.b.c",
                                                                                   kid: TestKid,
                                                                                   consentId: "cns_2")))

        #expect(error?.cause as? ConsentSigningError == .signatureForAnotherConsent)
        #expect(Mock.captured.isEmpty)
    }

    @Test func approveAllowsASignatureMadeForTheSameConsentOrWithoutOne() async throws {
        try registerKey()
        stub(status: 200, body: decisionJSON("approved"))

        _ = try await client().approve(try consent(id: "cns_1"),
                                       signature: ConsentSignature(jws: "a.b.c", kid: TestKid, consentId: "cns_1")).start()
        _ = try await client().approve(try consent(id: "cns_1"),
                                       signature: ConsentSignature(jws: "a.b.c", kid: TestKid)).start()

        #expect(Mock.captured.count == 2)
    }

    @Test func getConsentFailsWithAnInvalidBody() async {
        stub(status: 200, body: Data("{\"id\":\"cns_1\"}".utf8))

        let error = await failure(of: client().getConsent(by: "cns_1"))

        guard case .dataCorrupted(let context) = error?.cause as? DecodingError else {
            Issue.record("Expected a DecodingError.dataCorrupted")
            return
        }
        #expect(context.codingPath.isEmpty)
        #expect(context.debugDescription == "Invalid consent (id: cns_1).")
    }

    @Test func getConsentMapsNotFound() async {
        stub(status: 404, body: errorJSON(status: 404, code: "not_found", title: "Not Found"))

        let error = await failure(of: client().getConsent(by: "cns_missing"))

        #expect(error?.statusCode == 404)
    }

    // MARK: - approve

    private func registerKey(kid: String = TestKid,
                             domain: String = TestDomain,
                             sub: String = TestSub,
                             expiresAt: Date? = nil) throws {
        let key = try env.generateKey()
        try env.metadataStore.save(.init(kid: kid, domain: domain, sub: sub,
                                         thumbprint: ECPublicKey(from: key.publicKey).thumbprint(),
                                         expiresAt: expiresAt),
                                   forLabel: "key")
    }

    @Test func approvePostsTheDecisionAndSignature() async throws {
        try registerKey()
        stub(status: 200, body: decisionJSON("approved"))

        let decision = try await client().approve(try consent(), signature: ConsentSignature(jws: "a.b.c", kid: TestKid)).start()

        let captured = try #require(Mock.captured.first)
        #expect(Mock.captured.count == 1)
        #expect(captured.request.httpMethod == "POST")
        #expect(captured.request.url?.path == "/me/v1/consents/cns_1/decide")
        #expect(captured.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(captured.request.value(forHTTPHeaderField: "Auth0-Client") != nil)
        let expected: [String: Any] = ["decision": "approve", "signature": "a.b.c", "kid": TestKid]
        #expect(NSDictionary(dictionary: try body(of: captured)).isEqual(to: expected))
        #expect(decision.status == .approved)
        #expect(decision.consentId == "cns_1")
    }

    @Test func approveMapsConflict() async throws {
        try registerKey()
        stub(status: 409, body: errorJSON(status: 409, code: "conflict", title: "Conflict"))

        let error = await failure(of: client().approve(try consent(), signature: ConsentSignature(jws: "a.b.c", kid: TestKid)))

        #expect(error?.statusCode == 409)
    }

    @Test func approveOmitsAuth0ClientHeaderWhenTrackingIsDisabled() async throws {
        try registerKey()
        stub(status: 200, body: decisionJSON("approved"))
        var subClient = client()
        subClient.tracking(enabled: false)

        _ = try await subClient.approve(try consent(), signature: ConsentSignature(jws: "a.b.c", kid: TestKid)).start()

        #expect(try #require(Mock.captured.first).request.value(forHTTPHeaderField: "Auth0-Client") == nil)
    }

    // DPoP(keyStore:) reads the bundle identifier of the host, which `swift test` doesn't have.
    @Test(.enabled(if: Bundle.main.bundleIdentifier != nil))
    func approveSendsDPoPProofAndAuthorizationScheme() async throws {
        try registerKey()
        stub(status: 200, body: decisionJSON("approved"))

        _ = try await client(dpop: DPoP(keyStore: MockDPoPKeyStore()))
            .approve(try consent(), signature: ConsentSignature(jws: "a.b.c", kid: TestKid)).start()

        let request = try #require(Mock.captured.first).request
        #expect(request.value(forHTTPHeaderField: "Authorization") == "DPoP \(token)")
        #expect(request.value(forHTTPHeaderField: "DPoP")?.isEmpty == false)
    }

    @Test func approveFailsForAnUnknownKid() async throws {
        try registerKey()
        stub(status: 200, body: decisionJSON("approved"))

        let error = await failure(of: client().approve(try consent(), signature: ConsentSignature(jws: "j", kid: "csk_other")))

        #expect(error?.cause as? ConsentSigningError == .keyNotRegistered)
        #expect(Mock.captured.isEmpty)
    }

    @Test func approveFailsWhenTheStoredKidDiffers() async throws {
        try registerKey(kid: "csk_stored")
        // Index entry for another kid that points to a label whose metadata has a different kid.
        let metadata = try #require(try env.metadataStore.metadata(forLabel: "key"))
        try env.metadataStore.save(.init(kid: "csk_new", domain: metadata.domain, sub: metadata.sub,
                                         thumbprint: metadata.thumbprint, expiresAt: nil),
                                   forLabel: "key")
        // The index of the replaced kid was removed by `save`, add it back so the lookup finds the label.
        try env.storage.setValue("key", forKey: "kid:csk_stored")
        stub(status: 200, body: decisionJSON("approved"))

        let error = await failure(of: client().approve(try consent(), signature: ConsentSignature(jws: "j", kid: "csk_stored")))

        #expect(error?.cause as? ConsentSigningError == .keyNotRegistered)
        #expect(Mock.captured.isEmpty)
    }

    @Test func approveFailsForAnExpiredKey() async throws {
        try registerKey(expiresAt: TestNow.addingTimeInterval(-1))
        stub(status: 200, body: decisionJSON("approved"))

        let error = await failure(of: client().approve(try consent(), signature: ConsentSignature(jws: "j", kid: TestKid)))

        #expect(error?.cause as? ConsentSigningError == .keyNotRegistered)
        #expect(Mock.captured.isEmpty)
    }

    @Test(arguments: [("auth0|other", TestDomain), (TestSub, "other.auth0.com")])
    func approveFailsForAKeyOfAnotherUserOrDomain(sub: String, domain: String) async throws {
        try registerKey(domain: domain, sub: sub)
        stub(status: 200, body: decisionJSON("approved"))

        let error = await failure(of: client().approve(try consent(), signature: ConsentSignature(jws: "j", kid: TestKid)))

        #expect(error?.cause as? ConsentSigningError == .keyBelongsToAnotherUser)
        #expect(Mock.captured.isEmpty)
    }

    @Test(arguments: ["opaque-token", generateJWT(sub: nil).string])
    func approveFailsWithAnInvalidAccessToken(token: String) async throws {
        try registerKey()
        stub(status: 200, body: decisionJSON("approved"))

        let error = await failure(of: client(token: token).approve(try consent(), signature: ConsentSignature(jws: "j", kid: TestKid)))

        #expect(error?.cause as? ConsentSigningError == .invalidAccessToken)
        #expect(Mock.captured.isEmpty)
    }

    // MARK: - deny

    @Test func denyPostsTheDecision() async throws {
        stub(status: 200, body: decisionJSON("denied"))

        let decision = try await client().deny(try consent()).start()

        let captured = try #require(Mock.captured.first)
        #expect(captured.request.httpMethod == "POST")
        #expect(captured.request.url?.path == "/me/v1/consents/cns_1/decide")
        #expect(NSDictionary(dictionary: try body(of: captured)).isEqual(to: ["decision": "deny"]))
        #expect(decision.status == .denied)
    }

    @Test func denyHasNoOwnerCheck() async throws {
        stub(status: 200, body: decisionJSON("denied"))

        let decision = try await client(token: "opaque-token").deny(try consent()).start()

        #expect(decision.status == .denied)
        #expect(Mock.captured.count == 1)
    }

    @Test func denyMapsConflict() async throws {
        stub(status: 409, body: errorJSON(status: 409, code: "conflict", title: "Conflict"))

        let error = await failure(of: client().deny(try consent()))

        #expect(error?.statusCode == 409)
    }

}
#endif
