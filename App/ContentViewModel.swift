import SwiftUI
import Auth0
#if PASSKEYS_PLATFORM
import AuthenticationServices
#endif

// MARK: - View Model

@MainActor
final class ContentViewModel: ObservableObject {
    @Published var email: String = ""
    @Published var phone: String = ""
    @Published var username: String = ""
    @Published var otp: String = ""
    @Published var recoveryCode: String = ""
    @Published var password: String = ""
    /// The phone number typed in the form that enrolls a phone as a second factor.
    @Published var enrollmentPhone: String = ""
    /// Optional values the sign-up confirmation sends as `custom_fields`, for a tenant whose pre-user-registration Action
    /// reads them as `event.request.body`. A value left empty is not sent. They are kept when the Action rejects the
    /// sign-up and the confirmation is offered again, so the user only fixes what was wrong.
    @Published var signupCompany: String = ""
    @Published var signupPlan: String = ""
    /// The connection the flow runs against. Change it to try connections that collect a password at sign-up
    /// (required or optional) and ones that do not.
    @Published var connection: String = "Username-Password-Authentication"
    /// Bot detection proof of concept: the address of the mock server of `poc/bot-detection`. On a physical device use
    /// the address of the Mac on the local network, for example `http://192.168.1.20:8787`.
    @Published var botDetectionServerURL: String = UserDefaults.standard.string(forKey: "botDetectionServerURL") ?? "http://localhost:8787" {
        didSet { UserDefaults.standard.set(botDetectionServerURL, forKey: "botDetectionServerURL") }
    }
    /// Bot detection proof of concept: the URL the CAPTCHA page redirects to. Empty uses the default of the SDK,
    /// `<bundle id>://<host>/ios/<bundle id>/callback`. Try another custom scheme, or on the web authentication session
    /// an `https` Universal Link on an associated domain. The mock server has to allow it (`--allowed-callback`).
    @Published var captchaCallbackURL: String = UserDefaults.standard.string(forKey: "captchaCallbackURL") ?? "" {
        didSet { UserDefaults.standard.set(captchaCallbackURL, forKey: "captchaCallbackURL") }
    }
    #if os(iOS)
    /// Bot detection proof of concept: the browser that shows the CAPTCHA page.
    enum CaptchaBrowserChoice: String, CaseIterable, Identifiable {
        case webAuthenticationSession = "ASWebAuthenticationSession"
        case safariViewController = "SFSafariViewController"

        var id: String { rawValue }
    }

    @Published var captchaBrowserChoice: CaptchaBrowserChoice =
        CaptchaBrowserChoice(rawValue: UserDefaults.standard.string(forKey: "captchaBrowserChoice") ?? "") ?? .webAuthenticationSession {
        didSet { UserDefaults.standard.set(captchaBrowserChoice.rawValue, forKey: "captchaBrowserChoice") }
    }
    #endif
    /// Bot detection proof of concept: whether the flow advertises that it can show the CAPTCHA. Turned off, the mock
    /// server refuses the flow like a tenant with Bot Detection turned on does.
    @Published var advertiseCaptchaCapability: Bool = true
    @Published var isLoading: Bool = false
    @Published var embeddedAuthUIState: EmbeddedAuthUIState = .initial
    @Published var attemptError: String?
    /// All actions offered by the latest continuation. Indices come from each entry's own `index` field.
    @Published var availableActions: [NextAction] = []
    /// The identifiers sign-up collects and whether each is required, from the `signup` action of the first response.
    @Published private(set) var signupIdentifiers: [SignupIdentifier] = []

    // My Account Profile
    @Published var profileFieldsFilter: String = ""
    @Published var includeProfileFields: Bool = true
    @Published var profileGivenName: String = ""
    @Published var profileFamilyName: String = ""
    @Published var profileName: String = ""
    @Published var profileNickname: String = ""
    @Published var profilePicture: String = ""
    @Published var profileOutput: String?
    @Published var profileError: String?

    /// The editable profile values as last returned by the API, to tell which fields were edited.
    private var loadedProfileValues = EditableProfileValues()
    /// The credentials of the latest successful login, used for the My Account profile requests.
    private var authenticatedCredentials: Credentials?

    private let authenticationClient: Authentication
    /// The client of the flow in progress: the default one, or the one for the bot detection mock server.
    private var embeddedAuthClient: EmbeddedAuth
    private let defaultEmbeddedAuthClient: EmbeddedAuth
    #if PASSKEYS_PLATFORM
    /// A `PasskeySheet`, created on first use because the type needs iOS 16.6+.
    private var passkeySheet: Any?
    #endif

    /// The action backing the screen currently shown, so it is not offered again as an alternative.
    private var currentAction: NextAction?
    private var usePhoneIdentifier = false
    /// Identifiers from the first screen that were already sent, so each is submitted automatically only once.
    private var submittedIdentifiers = Set<IdentifierType>()
    /// Whether the running flow is a sign-up, started with the Signup button.
    private var isSigningUp = false
    /// Whether the user started to set up a second factor, so the step that finishes it is shown before other choices.
    private var isEnrolling = false
    /// Counts the times the flow was cleared, so the answer to a request that was sent before can tell it is stale.
    private var flowGeneration = 0
    /// Whether the user started the flow with the passkey button, so a passkey offer is shown before the identify steps.
    private var prefersPasskey = false
    /// Whether the user started the sign-up with the passkey button, so the confirmation screen says when the server
    /// didn't offer a passkey.
    @Published private(set) var passkeySignupRequested = false
    /// Whether the sign-up offer announced a passkey, so a passkey sign-up can be planned before the confirmation step.
    @Published private(set) var signupPasskeyRequirement: CredentialRequirement = .none
    private var pollTask: Task<Void, Never>?

    private static let minPollIntervalMs = 1_000
    private static let maxPollIntervalMs = 60_000
    private static let maxConsecutiveNetworkFailures = 3

    init(email: String = "",
         authenticationClient: Authentication,
         embeddedAuthClient: EmbeddedAuth? = nil) {
        self.email = email
        self.authenticationClient = authenticationClient
        let defaultClient = embeddedAuthClient ?? Auth0.embeddedAuth().logging(enabled: true)
        self.defaultEmbeddedAuthClient = defaultClient
        self.embeddedAuthClient = defaultClient
    }

    // MARK: - Embedded auth

    /// Starts the flow with the email or phone number entered on the first screen.
    ///
    /// Login advertises every capability except sign-up, so the server never offers it. Sign-up advertises just the
    /// capabilities it uses, calls `signup()` as soon as the server offers it, and then submits the email and the
    /// phone number that were entered as the server asks for them.
    ///
    /// With `botDetectionMock` the flow runs against the mock server of `poc/bot-detection`, which answers the password
    /// step with a CAPTCHA challenge. The SDK shows the challenge page in a browser and sends the step again, so the
    /// app only sees the password step succeed, or fail with ``EmbeddedAuthErrorReason/captchaCancelled`` or
    /// ``EmbeddedAuthErrorReason/captchaFailed``.
    func startEmbeddedFlow(signingUp: Bool = false, usingPasskey: Bool = false, botDetectionMock: Bool = false) async {
        isLoading = true
        // A cancelled poll may still have a request in flight that mutates the SDK's session,
        // so wait for it to finish before starting a new flow.
        cancelPolling()
        await pollTask?.value
        pollTask = nil
        clearFlowState()
        isSigningUp = signingUp
        prefersPasskey = usingPasskey && !signingUp
        passkeySignupRequested = usingPasskey && signingUp
        embeddedAuthUIState = .initial
        embeddedAuthClient = botDetectionMock ? makeBotDetectionClient() : defaultEmbeddedAuthClient
        do {
            _ = try await embeddedAuthClient.authorize(connection: botDetectionMock ? "mock-connection" : connection,
                                                       capabilities: capabilities(signingUp: signingUp, botDetectionMock: botDetectionMock),
                                                       scope: "openid profile email offline_access",
                                                       audience: nil).start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
        if signingUp {
            if case .failed = embeddedAuthUIState { return }
            // Without the sign-up action this would only be a login with fewer capabilities, so stop instead.
            guard canSignUp else {
                clearFlowState()
                embeddedAuthUIState = .failed("Sign-up is not enabled for this connection.")
                return
            }
            await startSignup()
        }
        await submitEnteredIdentifier()
    }

    /// The capabilities to advertise. Login never advertises sign-up. Sign-up advertises only what it needs: the
    /// email and phone identify and challenge steps, the OTP verification, and the sign-up actions. That lets the
    /// server ask for each identifier it collects (an email, a phone number, or both) whatever was entered first.
    ///
    /// Both advertise MFA enrollment, so a tenant that requires a second factor can have the user set one up before the
    /// sign-in finishes, including right after signing up. Sign-up adds the push, recovery code and OTP steps that
    /// enrollment ends with.
    private func capabilities(signingUp: Bool, botDetectionMock: Bool = false) -> [EmbeddedCapability] {
        guard signingUp else {
            #if WEB_AUTH_PLATFORM
            let withoutCaptcha = botDetectionMock && !advertiseCaptchaCapability
            #else
            let withoutCaptcha = false
            #endif
            return EmbeddedCapability.all.filter { capability in
                #if WEB_AUTH_PLATFORM
                if withoutCaptcha, capability == .verifyCaptcha { return false }
                #endif
                return capability != .signup && capability != .confirmSignup
            }
        }
        return [.signup, .identifyEmail, .identifyPhone, .challengeEmail, .challengePhone, .verifyOTP, .confirmSignup,
                .enrollTotp, .confirmTotp, .enrollPhone, .enrollPush, .verifyOob, .enrollRecoveryCode, .confirmRecoveryCode]
    }

    /// The identifier from the first screen to send next: the email, then the phone number, each at most once.
    private var pendingIdentifier: IdentifierType? {
        if !email.isEmpty, !submittedIdentifiers.contains(.email) { return .email }
        if !phone.isEmpty, !submittedIdentifiers.contains(.phone) { return .phone }
        return nil
    }

    /// Submits the pending identifier when the flow asks for it. With both an email and a phone number entered,
    /// sign-up identifies and verifies one, then the server asks for the other.
    private func submitEnteredIdentifier() async {
        switch embeddedAuthUIState {
        case .identifyEmail where pendingIdentifier == .email:
            await submitEmail(email)
        case .identifyPhone where pendingIdentifier == .phone:
            await submitPhone(phone)
        default:
            break
        }
    }

    /// A client for the mock server of `poc/bot-detection`, which plays a tenant with Bot Detection turned on.
    private func makeBotDetectionClient() -> EmbeddedAuth {
        let server = botDetectionServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let callback = URL(string: captchaCallbackURL.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.scheme == nil ? nil : $0 }
        #if os(iOS)
        let browser: EmbeddedCaptchaBrowser = captchaBrowserChoice == .safariViewController ? .safariViewController : .webAuthenticationSession
        return Auth0.embeddedAuth(clientId: "bot-detection-mock-client", domain: server, captchaBrowser: browser,
                                  captchaCallbackURL: callback).logging(enabled: true)
        #else
        return Auth0.embeddedAuth(clientId: "bot-detection-mock-client", domain: server,
                                  captchaCallbackURL: callback).logging(enabled: true)
        #endif
    }

    private static var didRunBotDetectionAutorun = false

    /// Runs the bot detection flow without taps when the app was launched with `BOT_DETECTION_AUTORUN=1`, so a scripted
    /// run can drive it on a simulator. `BOT_DETECTION_URL`, `BOT_DETECTION_EMAIL` and `BOT_DETECTION_PASSWORD` override
    /// the defaults, `BOT_DETECTION_BROWSER=safari` picks the SFSafariViewController and `BOT_DETECTION_CALLBACK` sets the
    /// callback URL. Does nothing otherwise.
    func runBotDetectionAutorunIfRequested() async {
        let environment = ProcessInfo.processInfo.environment
        // Once per launch: a full-screen browser makes this screen disappear and appear again, which would start it again.
        guard environment["BOT_DETECTION_AUTORUN"] == "1", !Self.didRunBotDetectionAutorun else { return }
        Self.didRunBotDetectionAutorun = true
        if let server = environment["BOT_DETECTION_URL"] { botDetectionServerURL = server }
        if let callback = environment["BOT_DETECTION_CALLBACK"] { captchaCallbackURL = callback }
        #if os(iOS)
        if let browser = environment["BOT_DETECTION_BROWSER"] {
            captchaBrowserChoice = browser == "safari" ? .safariViewController : .webAuthenticationSession
        }
        #endif
        email = environment["BOT_DETECTION_EMAIL"] ?? "user@example.com"
        await startEmbeddedFlow(botDetectionMock: true)
        guard case .verifyPassword = embeddedAuthUIState else { return }
        await submitPassword(environment["BOT_DETECTION_PASSWORD"] ?? "hunter2")
    }

    #if WEB_AUTH_PLATFORM
    func webLogin(presentationWindow window: Auth0WindowRepresentable? = nil) async {
        isLoading = true
        // The access token is requested for the My Account API so it can be used for the profile requests.
        var webAuth: WebAuth = Auth0.webAuth().scope(Self.loginScope)
        if let audience = myAccountAudience {
            webAuth = webAuth.audience(audience)
        }
        if let window {
            webAuth = webAuth.presentationWindow(window)
        }
        do {
            let credentials = try await webAuth.start()
            finish(with: credentials)
        } catch let error as WebAuthError where error == .userCancelled {
            embeddedAuthUIState = .initial
        } catch {
            embeddedAuthUIState = .failed("Web login failed: \(error.localizedDescription)")
        }
        isLoading = false
    }
    #endif

    func submitEmail(_ email: String) async {
        isLoading = true
        submittedIdentifiers.insert(.email)
        do {
            _ = try await embeddedAuthClient.identify(email, type: .email).start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    func submitPhone(_ phone: String) async {
        isLoading = true
        submittedIdentifiers.insert(.phone)
        do {
            _ = try await embeddedAuthClient.identify(phone, type: .phone).start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    func submitUsername(_ username: String) async {
        isLoading = true
        do {
            _ = try await embeddedAuthClient.identify(username, type: .username).start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    func triggerChallenge(index: Int) async {
        isLoading = true
        do {
            _ = try await embeddedAuthClient.challengeEmail(index: index).start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    func triggerPhoneChallenge(index: Int, deliveryMethod: PhoneDeliveryMethod) async {
        isLoading = true
        do {
            _ = try await embeddedAuthClient.challengePhone(index: index, deliveryMethod: deliveryMethod).start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    func triggerPushChallenge(index: Int) async {
        isLoading = true
        do {
            _ = try await embeddedAuthClient.challengePush(index: index).start()
        } catch let error as EmbeddedAuthError {
            // The push is sent successfully when the server answers with a `verifyOob` continuation.
            if case .insufficientAuthorization(_, let nextActions) = error.reason,
               let pollInMs = pollInterval(in: nextActions) {
                availableActions = nextActions
                currentAction = nil
                attemptError = nil
                embeddedAuthUIState = .pollingPush(pollInMs: pollInMs)
                startPolling(initialIntervalMs: pollInMs)
            } else {
                handle(embeddedAuthError: error)
            }
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    func submitOtp(_ otp: String, channel: OtpChannel) async {
        isLoading = true
        let otpType: OtpType = channel == .totp ? .totp : .oob
        do {
            let credentials = try await embeddedAuthClient.verifyOtp(otp, type: otpType).start()
            finish(with: credentials)
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
        // A sign-up with several identifiers moves on to the next one entered once this one is verified.
        if isSigningUp {
            await submitEnteredIdentifier()
        }
    }

    func submitPassword(_ password: String) async {
        isLoading = true
        do {
            let credentials = try await embeddedAuthClient.verifyPassword(password).start()
            finish(with: credentials)
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    func submitRecoveryCode(_ code: String) async {
        isLoading = true
        do {
            _ = try await embeddedAuthClient.verifyRecoveryCode(code).start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    func confirmRecoveryCode() async {
        isLoading = true
        do {
            let credentials = try await embeddedAuthClient.confirmRecoveryCode().start()
            finish(with: credentials)
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    /// Asks the server to start registering a new user. It never returns credentials: the continuation
    /// carries the next registration step, which `handle(embeddedAuthError:)` presents.
    func startSignup() async {
        isLoading = true
        do {
            try await embeddedAuthClient.signup().start()
            fail(with: EmbeddedAuthError(info: ["error": "unexpected_success"], statusCode: 0))
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    /// The `custom_fields` the sign-up confirmation sends: `company` and `plan`, each only when the user filled it in, so
    /// a tenant without an Action that reads them gets none.
    private var signupCustomFields: [String: String] {
        ["company": signupCompany, "plan": signupPlan]
            .mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.value.isEmpty }
    }

    /// Finishes the sign-up. `password` is `nil` when the connection does not collect one, or when the user skips an
    /// optional one. A missing, refused or rejected password comes back as a continuation that offers the
    /// confirmation again, which `handle(embeddedAuthError:)` presents with a message. The custom fields the user
    /// entered go out with it.
    func confirmSignup(password: String? = nil) async {
        isLoading = true
        attemptError = nil
        do {
            let credentials = try await embeddedAuthClient.confirmSignup(password: password,
                                                                         customFields: signupCustomFields).start()
            finish(with: credentials)
        } catch let error as EmbeddedAuthError {
            if case .network = error.reason {
                // The session is kept and the SDK does not keep the password, so the user submits it again.
                attemptError = "A network error occurred. Check your connection and try again."
            } else {
                handle(embeddedAuthError: error)
            }
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    /// Whether the latest continuation offers to register a new user.
    private var canSignUp: Bool {
        availableActions.contains { action in
            if case .signup = action { return true }
            return false
        }
    }

    /// Whether sign-up collects `type` without requiring it, so it can be left empty.
    func isOptional(_ type: IdentifierType) -> Bool {
        signupIdentifiers.first { $0.type == type }.map { !$0.isRequired } ?? false
    }

    /// Whether the confirmation also offers a passkey this device can create, so the other path reads as the alternative.
    var offersPasskeySignup: Bool {
        #if PASSKEYS_PLATFORM
        if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *) { return offeredPasskeyRegistration != nil }
        #endif
        return false
    }

    /// Whether the server lets the user finish sign-up now. That is how an optional identifier is skipped:
    /// the server only offers `confirmSignup` once every required identifier is verified.
    var canCompleteSignup: Bool {
        availableActions.contains { $0.isConfirmSignup }
    }

    /// Skips the identifier on screen and goes to the sign-up confirmation.
    func skipToConfirmation() {
        guard let confirm = availableActions.first(where: { $0.isConfirmSignup }) else { return }
        _ = present(confirm, among: availableActions)
    }

    // MARK: - Passkey

    #if PASSKEYS_PLATFORM
    /// The passkey offer of the latest continuation, if the server made one.
    private var offeredPasskey: NextAction? {
        availableActions.first { $0.isVerifyPasskey }
    }

    /// Whether the identify screens can offer to sign in with a passkey instead.
    var canUsePasskey: Bool { offeredPasskey != nil }

    /// Shows the passkey screen for the latest offer.
    func usePasskey() {
        guard let offer = offeredPasskey else { return }
        attemptError = nil
        prefersPasskey = true
        _ = present(offer, among: availableActions)
    }

    /// Leaves the passkey screen for the first other entry of the latest continuation, such as the email identify step.
    func skipPasskey() {
        attemptError = nil
        prefersPasskey = false
        for action in availableActions.filter({ !$0.isVerifyPasskey }) where present(action, among: availableActions) {
            return
        }
        embeddedAuthUIState = .failed("The server offered no other way to sign in.")
    }

    /// Shows the system passkey sheet for `options`, then verifies the assertion with the server.
    ///
    /// Cancelling the sheet keeps the session, so the user can try again or pick another entry. A passkey the server
    /// rejects arrives as a continuation, and `handle(embeddedAuthError:)` shows the new offer or the other entries.
    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    func signInWithPasskey(options: PasskeyRequestOptions) async {
        isLoading = true
        attemptError = nil
        do {
            let sheet = passkeySheet as? PasskeySheet ?? PasskeySheet()
            passkeySheet = sheet
            let assertion = try await sheet.assertion(for: options)
            let credentials = try await embeddedAuthClient.verifyPasskey(assertion).start()
            finish(with: credentials)
        } catch let error as ASAuthorizationError where error.code == .canceled {
            attemptError = "Passkey sign-in was cancelled. Try again, or use another method."
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            attemptError = "Passkey sign-in failed: \(error.localizedDescription)"
        }
        isLoading = false
    }

    /// The passkey the latest continuation offers to create for the new account, if the server made one.
    var offeredPasskeyRegistration: PasskeyCreationOptions? {
        // The demo builds the system request from `options`. `requestJson` is for apps with their own WebAuthn code.
        for case .confirmSignup(_, let passkey?) in availableActions { return passkey.options }
        return nil
    }

    /// Shows the system sheet that creates a passkey for `options`, then finishes the sign-up with it. The passkey
    /// replaces the password: the server ignores a password sent along with it.
    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    func confirmSignup(creatingPasskeyFor options: PasskeyCreationOptions) async {
        isLoading = true
        attemptError = nil
        defer { isLoading = false }

        let registration: ASAuthorizationPlatformPublicKeyCredentialRegistration
        do {
            let sheet = passkeySheet as? PasskeySheet ?? PasskeySheet()
            passkeySheet = sheet
            registration = try await sheet.registration(for: options)
        } catch let error as ASAuthorizationError where error.code == .canceled {
            attemptError = "Creating the passkey was cancelled. Try again, or complete the sign-up without a passkey."
            return
        } catch {
            attemptError = "Creating the passkey failed: \(error.localizedDescription)"
            return
        }

        do {
            let credentials = try await embeddedAuthClient.confirmSignup(passkey: registration,
                                                                         customFields: signupCustomFields).start()
            finish(with: credentials)
        } catch let error as EmbeddedAuthError {
            // The passkey is on the device whatever the error was: remove it before the user tries again.
            await removeLeftoverPasskey(registration, relyingPartyId: options.relyingPartyId)
            if case .network = error.reason {
                attemptError = "A network error occurred. Check your connection and try again."
            } else {
                handle(embeddedAuthError: error)
            }
        } catch {
            await removeLeftoverPasskey(registration, relyingPartyId: options.relyingPartyId)
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
    }

    /// Asks the system to remove a passkey the server didn't accept. Before iOS 26.0, macOS 26.0 and visionOS 26.0 an app
    /// can't, so the passkey stays until the user deletes it in the Passwords settings.
    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    private func removeLeftoverPasskey(_ registration: ASAuthorizationPlatformPublicKeyCredentialRegistration,
                                       relyingPartyId: String) async {
        if #available(iOS 26.2, macOS 26.2, visionOS 26.2, *) {
            try? await ASCredentialDataManager().reportUnknownPublicKeyCredential(relyingPartyIdentifier: relyingPartyId,
                                                                                  credentialID: registration.credentialID)
        } else if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            // The same report on 26.0 and 26.1, where it is on `ASCredentialUpdater`. Version 26.2 deprecated that type.
            try? await ASCredentialUpdater().reportUnknownPublicKeyCredential(relyingPartyIdentifier: relyingPartyId,
                                                                              credentialID: registration.credentialID)
        }
    }
    #endif

    // MARK: - MFA enrollment

    /// The factors the user can set up, from the latest continuation.
    var enrollmentChoices: [NextAction] {
        availableActions.filter { action in
            switch action {
            case .enrollTotp, .enrollPush:
                return true
            case .enrollPhone(let deliveryMethods):
                // Only a delivery method the server offered can be sent, so a phone without one isn't offered.
                return !deliveryMethods.isEmpty
            default:
                return false
            }
        }
    }

    /// Whether the user can go back to the list of factors from a screen that sets one up.
    var canChooseAnotherFactor: Bool {
        !enrollmentChoices.isEmpty
    }

    /// Goes back to the list of factors.
    func chooseAnotherFactor() {
        attemptError = nil
        embeddedAuthUIState = .enrollSecondFactor
    }

    /// Starts setting up the factor the user chose from the list.
    func startEnrollment(of action: NextAction) async {
        switch action {
        case .enrollTotp:
            await startTotpEnrollment()
        case .enrollPhone:
            showPhoneEnrollment()
        case .enrollPush:
            await startPushEnrollment()
        default:
            break
        }
    }

    /// Asks the server to set up an authenticator app. The answer carries the `otpauth` URI to show as a QR code.
    func startTotpEnrollment() async {
        isEnrolling = true
        isLoading = true
        attemptError = nil
        do {
            _ = try await embeddedAuthClient.enrollTotp().start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    /// Finishes setting up the authenticator app with the code it shows. A second factor is enough to sign in, unless
    /// the tenant also asks for a recovery code, which the next screen then offers.
    func confirmTotp(_ code: String) async {
        isLoading = true
        attemptError = nil
        do {
            let credentials = try await embeddedAuthClient.confirmTotp(code).start()
            finish(with: credentials)
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    /// The delivery methods of the phone enrollment the latest continuation offers, if it offers one with a delivery
    /// method to send the code with.
    private var offeredPhoneEnrollment: [PhoneDeliveryMethod]? {
        for case .enrollPhone(let deliveryMethods) in availableActions where !deliveryMethods.isEmpty {
            return deliveryMethods
        }
        return nil
    }

    /// Shows the form that asks for the phone number to set up. Nothing is sent yet.
    func showPhoneEnrollment() {
        guard let deliveryMethods = offeredPhoneEnrollment else { return }
        attemptError = nil
        enrollmentPhone = ""
        embeddedAuthUIState = .enrollPhone(deliveryMethods: deliveryMethods)
    }

    /// Asks the server to send a code to `phone`. The answer asks for the code, which `submitOtp(_:channel:)` sends. A
    /// rejected number, or the limit of messages, brings the form back with a message.
    func enrollPhone(_ phone: String, deliveryMethod: PhoneDeliveryMethod) async {
        isEnrolling = true
        isLoading = true
        attemptError = nil
        do {
            _ = try await embeddedAuthClient.enrollPhone(phone, deliveryMethod: deliveryMethod).start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    /// Asks the server to set up push notifications. The answer carries the enrollment URI to show as a QR code for
    /// the push app. The app is approved when `verifyOob()` returns, so polling starts as for a push challenge.
    func startPushEnrollment() async {
        // The store links and the name of the push app are only in the list entry, not in the answer.
        var appleAppLink: String?
        var googleAppLink: String?
        var appName: String?
        for case .enrollPush(let apple, let google, let name) in availableActions {
            appleAppLink = apple
            googleAppLink = google
            appName = name
        }
        let generation = flowGeneration
        isEnrolling = true
        isLoading = true
        attemptError = nil
        defer { isLoading = false }
        do {
            _ = try await embeddedAuthClient.enrollPush().start()
        } catch let error as EmbeddedAuthError {
            // Cancelling doesn't cancel the request, so an answer to a flow that was cleared since is dropped here.
            guard generation == flowGeneration else { return }
            if case .insufficientAuthorization(_, let nextActions) = error.reason,
               let enrollment = pushEnrollment(in: nextActions) {
                availableActions = nextActions
                currentAction = nil
                embeddedAuthUIState = .enrollingPush(uri: enrollment.uri, appleAppLink: appleAppLink,
                                                     googleAppLink: googleAppLink, appName: appName)
                startPolling(initialIntervalMs: enrollment.pollInMs)
            } else {
                handle(embeddedAuthError: error)
            }
        } catch {
            guard generation == flowGeneration else { return }
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
    }

    /// The enrollment URI and the poll interval of the `verifyOob` entry that answers a push enrollment.
    private func pushEnrollment(in nextActions: [NextAction]) -> (uri: String, pollInMs: Int)? {
        for case .verifyOob(let pollInMs, let uri?) in nextActions {
            return (uri, pollInMs)
        }
        return nil
    }

    /// Asks the server for a recovery code. The answer carries the code, which the next screen shows.
    func enrollRecoveryCode() async {
        isLoading = true
        attemptError = nil
        do {
            _ = try await embeddedAuthClient.enrollRecoveryCode().start()
        } catch let error as EmbeddedAuthError {
            handle(embeddedAuthError: error)
        } catch {
            embeddedAuthUIState = .failed(error.localizedDescription)
        }
        isLoading = false
    }

    // MARK: - Navigation between offered methods

    /// Actions from the latest continuation that the user can switch to without a network call.
    var alternativeActions: [NextAction] {
        availableActions.filter { action in
            switch action {
            case .challengeEmail, .challengePhone, .challengePush, .verifyOTP, .verifyRecoveryCode:
                return action != currentAction
            #if PASSKEYS_PLATFORM
            case .verifyPasskey:
                return action != currentAction
            #endif
            default:
                return false
            }
        }
    }

    /// Whether the latest continuation offers both email and phone identification.
    var canToggleIdentifier: Bool {
        availableActions.contains(.identifyEmail) && availableActions.contains(.identifyPhone)
    }

    func selectAction(_ action: NextAction) {
        attemptError = nil
        _ = present(action, among: availableActions)
    }

    func toggleIdentifier() {
        usePhoneIdentifier.toggle()
        attemptError = nil
        let action: NextAction = usePhoneIdentifier ? .identifyPhone : .identifyEmail
        _ = present(action, among: availableActions)
    }

    // MARK: - Polling & reset

    /// Cancels any push polling. Does not wait for an in-flight request; `startEmbeddedFlow()` does.
    func cancelPolling() {
        pollTask?.cancel()
        switch embeddedAuthUIState {
        case .pollingPush, .enrollingPush:
            embeddedAuthUIState = .initial
            clearFlowState()
        default:
            break
        }
    }

    /// Cancels polling and clears all flow state and user input.
    func reset() {
        cancelPolling()
        embeddedAuthUIState = .initial
        email = ""
        phone = ""
        username = ""
        otp = ""
        recoveryCode = ""
        password = ""
        enrollmentPhone = ""
        signupCompany = ""
        signupPlan = ""
        clearFlowState()
        authenticatedCredentials = nil
        resetProfile()
    }

    // MARK: - My Account Profile

    private static let profileScope = "read:me:profile update:me:profile"

    /// Scope requested by web login, so that the access token can be used for the profile requests.
    private static let loginScope = "openid profile email offline_access \(profileScope)"

    /// The My Account API audience of the configured tenant, e.g. `https://example.auth0.com/me/`.
    private var myAccountAudience: String? {
        authenticationClient.url.host.map { "https://\($0)/me/" }
    }

    /// Fetches the authenticated user's profile, optionally filtered by `profileFieldsFilter` (comma-separated).
    func getProfile() async {
        await runProfileRequest { myAccount in
            let names = self.profileFieldsFilter
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let options = names.isEmpty ? nil : GetUserProfileOptions(fields: names,
                                                                      includeFields: self.includeProfileFields)
            return try await myAccount.getUserProfile(options: options).start()
        }
    }

    /// Updates the profile attributes that were edited in the text fields.
    ///
    /// Empty and unchanged values are not sent, so a field the user cannot write (for example `given_name` for a user
    /// managed by an identity provider) does not make the whole update fail unless it was edited.
    func updateProfile() async {
        await runProfileRequest { myAccount in
            func edited(_ text: String, from loaded: String?) -> String? {
                return text.isEmpty || text == loaded ? nil : text
            }
            let loaded = self.loadedProfileValues
            let request = UpdateUserProfileRequest(givenName: edited(self.profileGivenName, from: loaded.givenName),
                                                   familyName: edited(self.profileFamilyName, from: loaded.familyName),
                                                   name: edited(self.profileName, from: loaded.name),
                                                   nickname: edited(self.profileNickname, from: loaded.nickname),
                                                   picture: edited(self.profilePicture, from: loaded.picture))
            return try await myAccount.updateUserProfile(request).start()
        }
    }

    private func runProfileRequest(_ request: (MyAccountAuthenticationMethods) async throws -> MyAccountProfile) async {
        isLoading = true
        profileError = nil
        profileOutput = nil
        do {
            guard let host = authenticationClient.url.host else {
                profileError = "Could not determine the Auth0 domain"
                isLoading = false
                return
            }
            guard let credentials = authenticatedCredentials else {
                profileError = "Log in first to use the My Account API"
                isLoading = false
                return
            }
            // Web login requests the My Account audience, so its access token is the one to use.
            let myAccount = Auth0.myAccount(token: credentials.accessToken, domain: host).authenticationMethods
            let profile = try await request(myAccount)
            populateProfileInputs(from: profile)
            profileOutput = describe(profile)
        } catch let error as MyAccountError {
            profileError = describe(error)
        } catch {
            profileError = "Unexpected error: \(error.localizedDescription)"
        }
        isLoading = false
    }

    private func populateProfileInputs(from profile: MyAccountProfile) {
        // A profile requested with `fields` can omit some values: keep what was loaded before for those.
        loadedProfileValues.givenName = profile.givenName ?? loadedProfileValues.givenName
        loadedProfileValues.familyName = profile.familyName ?? loadedProfileValues.familyName
        loadedProfileValues.name = profile.name ?? loadedProfileValues.name
        loadedProfileValues.nickname = profile.nickname ?? loadedProfileValues.nickname
        loadedProfileValues.picture = profile.picture ?? loadedProfileValues.picture

        profileGivenName = profile.givenName ?? profileGivenName
        profileFamilyName = profile.familyName ?? profileFamilyName
        profileName = profile.name ?? profileName
        profileNickname = profile.nickname ?? profileNickname
        profilePicture = profile.picture ?? profilePicture
    }

    private func describe(_ profile: MyAccountProfile) -> String {
        var lines: [String] = []
        func add(_ key: String, _ value: Any?) {
            if let value { lines.append("\(key): \(value)") }
        }
        add("user_id", profile.userId)
        add("given_name", profile.givenName)
        add("family_name", profile.familyName)
        add("name", profile.name)
        add("nickname", profile.nickname)
        add("picture", profile.picture)
        add("email", profile.email)
        add("email_verified", profile.emailVerified)
        add("phone_number", profile.phoneNumber)
        add("phone_verified", profile.phoneVerified)
        add("username", profile.username)
        add("created_at", profile.createdAt)
        add("updated_at", profile.updatedAt)
        if let policy = profile.profilePolicy {
            lines.append("profile_policy:")
            for (pointer, entry) in policy.sorted(by: { $0.key < $1.key }) {
                let reason = entry.reason.map { " (\($0))" } ?? ""
                lines.append("  \(pointer): \(entry.access.rawValue), \(entry.source.rawValue)\(reason)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func describe(_ error: MyAccountError) -> String {
        var message = "My Account error (\(error.statusCode)) \(error.code): \(error.localizedDescription)"
        for validationError in error.validationErrors ?? [] {
            message += "\n• \(validationError.pointer ?? "?"): \(validationError.detail)"
        }
        return message
    }

    private func resetProfile() {
        profileFieldsFilter = ""
        includeProfileFields = true
        profileGivenName = ""
        profileFamilyName = ""
        profileName = ""
        profileNickname = ""
        profilePicture = ""
        profileOutput = nil
        profileError = nil
        loadedProfileValues = EditableProfileValues()
    }
}

private extension ContentViewModel {
    func clearFlowState() {
        flowGeneration += 1
        availableActions = []
        currentAction = nil
        attemptError = nil
        usePhoneIdentifier = false
        submittedIdentifiers = []
        signupIdentifiers = []
        isSigningUp = false
        isEnrolling = false
        prefersPasskey = false
        passkeySignupRequested = false
        signupPasskeyRequirement = .none
    }

    func startPolling(initialIntervalMs: Int) {
        pollTask = Task { [weak self] in
            await self?.pollForPushApproval(initialIntervalMs: initialIntervalMs)
        }
    }

    func pollForPushApproval(initialIntervalMs: Int) async {
        var intervalMs = clamped(initialIntervalMs)
        var networkFailures = 0
        while !Task.isCancelled {
            // Wait before every call, including the first.
            do {
                try await Task.sleep(nanoseconds: UInt64(intervalMs) * 1_000_000)
            } catch {
                return
            }
            guard await pollOnce(intervalMs: &intervalMs, networkFailures: &networkFailures) else { return }
        }
    }

    /// Calls `verifyOob()` once. Returns `false` when polling should stop.
    func pollOnce(intervalMs: inout Int, networkFailures: inout Int) async -> Bool {
        let result: Result<Credentials, Error>
        do {
            result = .success(try await embeddedAuthClient.verifyOob().start())
        } catch {
            result = .failure(error)
        }
        // Cancelling the task does not cancel the request, so a late response is dropped here.
        guard !Task.isCancelled else { return false }
        switch result {
        case .success(let credentials):
            finish(with: credentials)
            return false
        case .failure(let error as EmbeddedAuthError):
            switch error.reason {
            case .insufficientAuthorization(.authorizationPending, let nextActions):
                networkFailures = 0
                availableActions = nextActions
                intervalMs = pollInterval(in: nextActions).map(clamped) ?? intervalMs
                return true
            case .insufficientAuthorization(.slowDown, _):
                networkFailures = 0
                intervalMs = clamped(intervalMs * 2)
                return true
            case .network:
                // The session is preserved, so retry the same step a few times.
                networkFailures += 1
                if networkFailures <= Self.maxConsecutiveNetworkFailures { return true }
                fail(with: error)
                return false
            default:
                handle(embeddedAuthError: error)
                return false
            }
        case .failure(let error):
            embeddedAuthUIState = .failed(error.localizedDescription)
            return false
        }
    }

    func clamped(_ intervalMs: Int) -> Int {
        min(max(intervalMs, Self.minPollIntervalMs), Self.maxPollIntervalMs)
    }

    func pollInterval(in nextActions: [NextAction]) -> Int? {
        for case .verifyOob(let pollInMs, _) in nextActions {
            return pollInMs
        }
        return nil
    }

    // MARK: - Result handling

    func finish(with credentials: Credentials) {
        authenticatedCredentials = credentials
        phone = ""
        username = ""
        recoveryCode = ""
        password = ""
        signupCompany = ""
        signupPlan = ""
        clearFlowState()
        embeddedAuthUIState = .success(credentials)
    }

    func fail(with error: EmbeddedAuthError) {
        // Built from the error code, the description and an Action's message only; `info` may hold the session or a
        // recovery code.
        let description = error.info["error_description"] as? String
        let detail: String
        switch error.reason {
        case .challengeExpired:
            detail = "The challenge expired. Start again."
        case .tooManyResendAttempts:
            detail = "Too many codes were sent to this address or number. Wait a while, then start again."
        case .authorizationRejected:
            detail = "The request was rejected. Start again."
        case .noEligibleFactors:
            detail = "A second factor is required, but the user has none and the server offers none to set up. Sign in with a redirect-based flow."
        case .tooManyAuthenticators:
            detail = "The limit of second factors is reached, so a new one can't be set up. Sign in with one that is already set up, or remove one first."
        case .accessDenied:
            // An Auth0 Action can set the message that explains the denial.
            detail = error.customErrorMessage ?? "The request was denied, for example by an Auth0 Action. Start again."
        case .network:
            detail = "A network error occurred. Check your connection and try again."
        default:
            detail = description ?? ""
        }
        clearFlowState()
        recoveryCode = ""
        password = ""
        signupCompany = ""
        signupPlan = ""
        embeddedAuthUIState = .failed(detail.isEmpty ? "[\(error.code)]" : "[\(error.code)] \(detail)")
    }

    func handle(embeddedAuthError error: EmbeddedAuthError) {
        // A local check failed: nothing was sent and the SDK kept the session, so stay on the screen and say what to fix.
        if case .invalidInput(let message) = error.reason {
            attemptError = message
            return
        }
        // The challenge was not solved: the step was not sent and the SDK kept the session, so stay on the screen.
        switch error.reason {
        case .captchaCancelled:
            attemptError = "The CAPTCHA was cancelled. Submit again to get it again."
            return
        case .captchaFailed:
            attemptError = "The CAPTCHA was not solved. Submit again to get it again."
            return
        default:
            break
        }
        guard case .insufficientAuthorization(let reason, let nextActions) = error.reason else {
            fail(with: error)
            return
        }
        availableActions = nextActions
        // Open the identify screen for the identifier entered on the first screen. This only sets the starting
        // choice, so the user's "use phone / use email instead" toggle still works afterwards.
        if let pending = pendingIdentifier {
            usePhoneIdentifier = pending == .phone
        }
        // Only the first response lists the sign-up identifiers, so keep them for the rest of the flow.
        for case .signup(let identifiers, _, let passkeyRequirement) in nextActions {
            signupIdentifiers = identifiers
            signupPasskeyRequirement = passkeyRequirement
        }
        switch reason {
        case .invalidCode:
            attemptError = "That code is incorrect. Please try again."
        case .invalidIdentifierOrCode:
            attemptError = "That identifier or code is incorrect. Please try again."
        case .invalidIdentifierOrPassword:
            attemptError = "Incorrect username or password. Please try again."
        case .passwordRequired:
            attemptError = "A password is required to create the account."
        case .passwordNotAccepted:
            attemptError = "This connection does not use a password. Continue without one."
        case .invalidPassword:
            attemptError = "That password does not meet the requirements. Please try another one."
        case .invalidPhone:
            attemptError = "That phone number was rejected. Enter another one in international format, for example +14155550123."
        case .tooManyRequests:
            attemptError = "Too many messages were sent. Wait a while before trying again."
        case .enrollmentExpired:
            attemptError = "The QR code expired. Choose the push notifications again to get a new one."
        case .validationError:
            attemptError = error.customErrorMessage ?? "The details weren't accepted. Check them and try again."
        case .customFieldsMaxSizeExceeded:
            attemptError = "The extra details are too large. Shorten them and try again."
        case .passwordLeaked:
            attemptError = "That password appeared in a data breach. Please choose another one."
        #if PASSKEYS_PLATFORM
        case .invalidPasskey:
            attemptError = "That passkey couldn't be verified. Please try again."
        case .passkeyRegistrationFailed:
            attemptError = "The passkey couldn't be registered. Try again, or complete the sign-up without a passkey."
        #endif
        default:
            attemptError = nil
        }
        // A rejected phone number, or the limit of messages, brings the phone form back with the message, whatever
        // else the server lists.
        switch reason {
        case .invalidPhone, .tooManyRequests:
            if let deliveryMethods = offeredPhoneEnrollment {
                currentAction = nil
                embeddedAuthUIState = .enrollPhone(deliveryMethods: deliveryMethods)
                return
            }
        default:
            break
        }
        // The server offers `confirmSignup` only when every required identifier is verified. If it also still asks
        // for an identifier the user entered, send that first. Otherwise any identifier still offered is optional
        // and was left empty, so skip it. Whatever order the server lists the actions in, the result is the same.
        if let confirm = nextActions.first(where: { $0.isConfirmSignup }), attemptError == nil {
            if let pending = pendingIdentifier, offersEnteredIdentifier(in: nextActions) {
                _ = present(pending == .email ? .identifyEmail : .identifyPhone, among: nextActions)
            } else {
                _ = present(confirm, among: nextActions)
            }
            return
        }
        // A passkey is only shown first when the user asked for it. Otherwise it stays reachable through the
        // "Use a passkey" button of the identify screens.
        let passkeys = nextActions.filter(\.isVerifyPasskey)
        // The step that finishes a factor the user started comes first, so the other factors the server still lists
        // don't pull them away from it.
        let finishing = nextActions.filter { isFinishingEnrollment($0) }
        let others = nextActions.filter { !$0.isVerifyPasskey && !finishing.contains($0) }
        for action in finishing + (prefersPasskey ? passkeys : []) + others where present(action, among: nextActions) {
            return
        }
        fail(with: error)
    }

    /// Whether `action` finishes a second factor the user started to set up.
    func isFinishingEnrollment(_ action: NextAction) -> Bool {
        switch action {
        case .confirmTotp:
            return true
        case .verifyOTP, .verifyOob, .confirmRecoveryCode:
            return isEnrolling
        default:
            return false
        }
    }

    /// Whether `actions` asks for an identifier the user entered on the first screen and that is not sent yet.
    func offersEnteredIdentifier(in actions: [NextAction]) -> Bool {
        switch pendingIdentifier {
        case .email?: return actions.contains(.identifyEmail)
        case .phone?: return actions.contains(.identifyPhone)
        default: return false
        }
    }

    /// Shows the screen for `action`. Returns `false` if the action has no screen.
    func present(_ action: NextAction, among nextActions: [NextAction]) -> Bool {
        currentAction = action
        switch action {
        case .identifyEmail, .identifyPhone:
            // `identifyEmail` would otherwise shadow `identifyPhone`; honour the user's choice when both are offered.
            let offersBoth = nextActions.contains(.identifyEmail) && nextActions.contains(.identifyPhone)
            let showPhone = offersBoth ? usePhoneIdentifier : action == .identifyPhone
            currentAction = showPhone ? .identifyPhone : .identifyEmail
            embeddedAuthUIState = showPhone ? .identifyPhone : .identifyEmail
        case .identifyUsername:
            username = ""
            embeddedAuthUIState = .identifyUsername
        case .challengeEmail(let index, let identifier):
            embeddedAuthUIState = .challengeEmail(index: index, identifier: identifier)
        case .challengePhone(let index, let identifier, let deliveryMethods):
            embeddedAuthUIState = .challengePhone(index: index, identifier: identifier, deliveryMethods: deliveryMethods)
        case .challengePush(let index, let name):
            embeddedAuthUIState = .challengePush(index: index, name: name)
        case .verifyOTP(let channel, let identifier):
            otp = ""
            embeddedAuthUIState = .verifyOTP(channel: channel, identifier: identifier)
        case .verifyPassword:
            password = ""
            embeddedAuthUIState = .verifyPassword
        case .verifyOob(let pollInMs, _):
            // State only: the polling loop is started by `triggerPushChallenge(index:)`.
            embeddedAuthUIState = .pollingPush(pollInMs: pollInMs)
        case .verifyRecoveryCode:
            recoveryCode = ""
            embeddedAuthUIState = .verifyRecoveryCode
        case .confirmRecoveryCode(let newCode):
            embeddedAuthUIState = .confirmRecoveryCode(newCode: newCode)
        case .confirmSignup(let signupPassword, _):
            // The passkey offer is shown on the same screen, see `offeredPasskeyRegistration`.
            // The field is empty on every visit, so a rejected password is never shown again.
            password = ""
            embeddedAuthUIState = .confirmSignup(password: signupPassword)
        #if PASSKEYS_PLATFORM
        case .verifyPasskey(let options, _):
            // The demo builds the system request from `options`. `requestJson` is for apps with their own WebAuthn code.
            embeddedAuthUIState = .verifyPasskey(options)
        #endif
        case .enrollPhone(let deliveryMethods) where deliveryMethods.isEmpty:
            // Only a delivery method the server offered can be sent, so there is nothing to show for this phone.
            currentAction = nil
            return false
        case .enrollTotp, .enrollPhone, .enrollPush:
            // The list of factors to set up. Each button starts one, see `startEnrollment(of:)`.
            embeddedAuthUIState = .enrollSecondFactor
        case .confirmTotp(let totp):
            otp = ""
            embeddedAuthUIState = .confirmTotp(totp: totp)
        case .enrollRecoveryCode:
            embeddedAuthUIState = .enrollRecoveryCode
        case .signup, .unknown:
            // Sign-up has no screen of its own: `startEmbeddedFlow(signingUp:)` calls `signup()` when it is offered.
            currentAction = nil
            return false
        }
        return true
    }
}

private extension NextAction {
    /// Whether this is a passkey offer. Always `false` where passkeys aren't supported.
    var isVerifyPasskey: Bool {
        #if PASSKEYS_PLATFORM
        if case .verifyPasskey = self { return true }
        #endif
        return false
    }
}

// MARK: - Embedded Auth UI State

enum EmbeddedAuthUIState {
    case initial
    case identifyEmail
    case identifyPhone
    case identifyUsername
    case challengeEmail(index: Int, identifier: String)
    case challengePhone(index: Int, identifier: String, deliveryMethods: [PhoneDeliveryMethod])
    case challengePush(index: Int, name: String)
    case pollingPush(pollInMs: Int)
    case verifyOTP(channel: OtpChannel, identifier: String?)
    case verifyPassword
    case verifyRecoveryCode
    case confirmRecoveryCode(newCode: String)
    /// The list of second factors the user can set up.
    case enrollSecondFactor
    case enrollPhone(deliveryMethods: [PhoneDeliveryMethod])
    case confirmTotp(totp: TotpUri)
    case enrollingPush(uri: String, appleAppLink: String?, googleAppLink: String?, appName: String?)
    case enrollRecoveryCode
    case confirmSignup(password: SignupPassword?)
    #if PASSKEYS_PLATFORM
    case verifyPasskey(PasskeyRequestOptions)
    #endif
    case success(Credentials)
    case failed(String)
}

/// The profile attributes that can be edited in the demo app.
private struct EditableProfileValues {
    var givenName: String?
    var familyName: String?
    var name: String?
    var nickname: String?
    var picture: String?
}

private extension NextAction {
    var isConfirmSignup: Bool {
        if case .confirmSignup = self { return true }
        return false
    }
}

#if PASSKEYS_PLATFORM
// MARK: - Passkey sheet

/// Wraps `ASAuthorizationController` so the passkey assertion or registration can be awaited.
@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
@MainActor
final class PasskeySheet: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<any ASAuthorizationCredential, Error>?
    private var controller: ASAuthorizationController?

    func assertion(for options: PasskeyRequestOptions) async throws -> ASAuthorizationPlatformPublicKeyCredentialAssertion {
        guard let assertion = try await perform(options.assertionRequest()) as? ASAuthorizationPlatformPublicKeyCredentialAssertion else {
            throw ASAuthorizationError(.failed)
        }
        return assertion
    }

    func registration(for options: PasskeyCreationOptions) async throws -> ASAuthorizationPlatformPublicKeyCredentialRegistration {
        guard let registration = try await perform(options.registrationRequest()) as? ASAuthorizationPlatformPublicKeyCredentialRegistration else {
            throw ASAuthorizationError(.failed)
        }
        return registration
    }

    private func perform(_ request: ASAuthorizationRequest) async throws -> any ASAuthorizationCredential {
        try await withCheckedThrowingContinuation { continuation in
            // Only one ceremony at a time: end a pending one first, so its caller never waits forever.
            if let pending = self.continuation {
                self.continuation = nil
                pending.resume(throwing: CancellationError())
            }
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            controller.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController,
                                 didCompleteWithAuthorization authorization: ASAuthorization) {
        // A ceremony replaced by a newer one must not resume the newer one's continuation.
        guard controller === self.controller else { return }
        continuation?.resume(returning: authorization.credential)
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        guard controller === self.controller else { return }
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        #if os(macOS)
        return NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? ASPresentationAnchor()
        #else
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
        #endif
    }
}

@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
private extension PasskeyRequestOptions {
    /// Example helper: builds the platform passkey request from the options the server sent. The SDK doesn't build
    /// or present any passkey UI; the app does.
    func assertionRequest() -> ASAuthorizationPlatformPublicKeyCredentialAssertionRequest {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: relyingPartyId)
        let request = provider.createCredentialAssertionRequest(challenge: challengeData)
        switch userVerification {
        case .required:
            request.userVerificationPreference = .required
        case .preferred:
            request.userVerificationPreference = .preferred
        case .discouraged:
            request.userVerificationPreference = .discouraged
        }
        request.allowedCredentials = allowedCredentialIds.map {
            ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
        }
        return request
    }
}

@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
private extension PasskeyCreationOptions {
    /// Example helper: builds the platform passkey registration request from the options the server sent.
    func registrationRequest() -> ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: relyingPartyId)
        let request = provider.createCredentialRegistrationRequest(challenge: challengeData, name: userName, userID: userId)
        request.displayName = userDisplayName
        switch userVerification {
        case .required:
            request.userVerificationPreference = .required
        case .discouraged:
            request.userVerificationPreference = .discouraged
        case .preferred, nil:
            request.userVerificationPreference = .preferred
        }
        return request
    }
}
#endif
