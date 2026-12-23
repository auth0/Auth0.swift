import SwiftUI
import Auth0

struct ContentView: View {
    @StateObject private var viewModel = ContentViewModel(authenticationClient: Auth0.authentication())
    #if WEB_AUTH_PLATFORM && !os(macOS)
    @Environment(\.window) private var window
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Embedded Auth")
                    .font(.title2.bold())
                    .padding(.bottom, 4)

                switch viewModel.embeddedAuthUIState {

                case .initial:
                    TextField("Connection", text: $viewModel.connection)
                        #if !os(macOS)
                        .autocapitalization(.none)
                        #endif
                        .disableAutocorrection(true)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    TextField("Email", text: $viewModel.email)
                        #if !os(macOS)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .autocapitalization(.none)
                        #endif
                        .disableAutocorrection(true)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    TextField("Phone number", text: $viewModel.phone)
                        #if !os(macOS)
                        .textContentType(.telephoneNumber)
                        .keyboardType(.phonePad)
                        #endif
                        .disableAutocorrection(true)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    Button {
                        Task { await viewModel.startEmbeddedFlow() }
                    } label: {
                        Text("Login")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading)
                    Button {
                        Task { await viewModel.startEmbeddedFlow(signingUp: true) }
                    } label: {
                        Text("Signup")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(viewModel.isLoading)
                    #if PASSKEYS_PLATFORM
                    if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *) {
                        Button {
                            Task { await viewModel.startEmbeddedFlow(usingPasskey: true) }
                        } label: {
                            Text("Login with Passkey")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(viewModel.isLoading)
                        Button {
                            Task { await viewModel.startEmbeddedFlow(signingUp: true, usingPasskey: true) }
                        } label: {
                            Text("Signup with Passkey")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(viewModel.isLoading)
                    }
                    #endif

                    #if WEB_AUTH_PLATFORM
                    Button {
                        Task {
                            #if os(macOS)
                            await viewModel.webLogin(presentationWindow: getCurrentWindow())
                            #else
                            await viewModel.webLogin(presentationWindow: window)
                            #endif
                        }
                    } label: {
                        Text("Login with Browser")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(viewModel.isLoading)
                    #endif

                    botDetectionSection

                case .identifyEmail:
                    TextField(viewModel.isOptional(.email) ? "Email (optional)" : "Email", text: $viewModel.email)
                        #if !os(macOS)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .autocapitalization(.none)
                        #endif
                        .disableAutocorrection(true)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    Button {
                        Task { await viewModel.submitEmail(viewModel.email) }
                    } label: {
                        Text("Submit Email")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading || viewModel.email.isEmpty)
                    skipButton
                    passkeyButton
                    if viewModel.canToggleIdentifier {
                        Button {
                            viewModel.toggleIdentifier()
                        } label: {
                            Text("Use phone instead")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(viewModel.isLoading)
                    }

                case .identifyPhone:
                    TextField(viewModel.isOptional(.phone) ? "Phone number (optional)" : "Phone number", text: $viewModel.phone)
                        #if !os(macOS)
                        .textContentType(.telephoneNumber)
                        .keyboardType(.phonePad)
                        #endif
                        .disableAutocorrection(true)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    Button {
                        Task { await viewModel.submitPhone(viewModel.phone) }
                    } label: {
                        Text("Submit Phone")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading || viewModel.phone.isEmpty)
                    skipButton
                    passkeyButton
                    if viewModel.canToggleIdentifier {
                        Button {
                            viewModel.toggleIdentifier()
                        } label: {
                            Text("Use email instead")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(viewModel.isLoading)
                    }

                case .identifyUsername:
                    TextField("Username", text: $viewModel.username)
                        #if !os(macOS)
                        .textContentType(.username)
                        .autocapitalization(.none)
                        #endif
                        .disableAutocorrection(true)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    Button {
                        Task { await viewModel.submitUsername(viewModel.username) }
                    } label: {
                        Text("Submit Username")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading || viewModel.username.isEmpty)

                case .challengeEmail(let index, let identifier):
                    Text(identifier.isEmpty ? "We'll send you a one-time code." : "We'll send a one-time code to \(identifier).")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Button {
                        Task { await viewModel.triggerChallenge(index: index) }
                    } label: {
                        Text("Send OTP")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading)
                    skipButton
                    alternativeActionButtons

                case .challengePhone(let index, let identifier, let deliveryMethods):
                    Text("We'll send a code to \(identifier).")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    // The server may omit the supported methods; fall back to SMS.
                    ForEach(deliveryMethods.isEmpty ? [.text] : deliveryMethods, id: \.self) { method in
                        Button {
                            Task { await viewModel.triggerPhoneChallenge(index: index, deliveryMethod: method) }
                        } label: {
                            Text(method == .voice ? "Voice" : "SMS")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(viewModel.isLoading)
                    }
                    skipButton
                    alternativeActionButtons

                case .challengePush(let index, let name):
                    Button {
                        Task { await viewModel.triggerPushChallenge(index: index) }
                    } label: {
                        Text("Send push to \(name)")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading)
                    alternativeActionButtons

                case .pollingPush:
                    ProgressView()
                        .frame(maxWidth: .infinity)
                    Text("Waiting for approval on your device…")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Button {
                        viewModel.reset()
                    } label: {
                        Text("Cancel")
                    }
                    .buttonStyle(SecondaryButtonStyle())

                case .verifyOTP(let channel, let identifier):
                    if let identifier {
                        Text("Enter the code sent to \(identifier)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    TextField("One-time code", text: $viewModel.otp)
                        #if !os(macOS)
                        .textContentType(.oneTimeCode)
                        .keyboardType(.numberPad)
                        #endif
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    if let attemptError = viewModel.attemptError {
                        Text(attemptError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    Button {
                        viewModel.attemptError = nil
                        Task { await viewModel.submitOtp(viewModel.otp, channel: channel) }
                    } label: {
                        Text("Verify")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading || viewModel.otp.isEmpty)
                    skipButton
                    alternativeActionButtons

                case .verifyPassword:
                    Text("Enter your password")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    SecureField("Password", text: $viewModel.password)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    if let attemptError = viewModel.attemptError {
                        Text(attemptError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    Button {
                        viewModel.attemptError = nil
                        Task { await viewModel.submitPassword(viewModel.password) }
                    } label: {
                        Text("Verify")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading || viewModel.password.isEmpty)
                    alternativeActionButtons

                case .verifyRecoveryCode:
                    Text("Enter your recovery code")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    TextField("Recovery code", text: $viewModel.recoveryCode)
                        #if !os(macOS)
                        .autocapitalization(.none)
                        #endif
                        .disableAutocorrection(true)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    if let attemptError = viewModel.attemptError {
                        Text(attemptError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    Button {
                        viewModel.attemptError = nil
                        Task { await viewModel.submitRecoveryCode(viewModel.recoveryCode) }
                    } label: {
                        Text("Verify")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading || viewModel.recoveryCode.isEmpty)
                    alternativeActionButtons

                case .enrollSecondFactor:
                    Text("Set up a second factor")
                        .font(.headline)
                    Text("This account needs a second factor to finish signing in. Choose one to set up.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    if let attemptError = viewModel.attemptError {
                        Text(attemptError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    ForEach(Array(viewModel.enrollmentChoices.enumerated()), id: \.offset) { _, action in
                        Button {
                            Task { await viewModel.startEnrollment(of: action) }
                        } label: {
                            Text(enrollmentTitle(for: action))
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(viewModel.isLoading)
                    }

                case .confirmTotp(let totp):
                    Text("Scan this QR code with your authenticator app, then enter the code it shows.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    // The SDK reads the issuer and the account name from the URI, so the screen can say what is set up.
                    if let label = totpLabel(for: totp) {
                        Text(verbatim: label)
                            .font(.headline)
                    }
                    QRCodeView(text: totp.uri)
                        .frame(maxWidth: .infinity)
                    if let secret = totp.secret {
                        Text("Can't scan it? Enter this key in the app instead:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(verbatim: secret)
                            .font(.body.monospaced())
                            #if !os(tvOS)
                            .textSelection(.enabled)
                            #endif
                    }
                    TextField("Code from the app", text: $viewModel.otp)
                        #if !os(macOS)
                        .textContentType(.oneTimeCode)
                        .keyboardType(.numberPad)
                        #endif
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    if let attemptError = viewModel.attemptError {
                        Text(attemptError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    Button {
                        Task { await viewModel.confirmTotp(viewModel.otp) }
                    } label: {
                        Text("Verify")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading || viewModel.otp.isEmpty)
                    chooseAnotherFactorButton

                case .enrollPhone(let deliveryMethods):
                    Text("Enter the phone number to set up, in international format. We'll send it a code.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    TextField("Phone number, for example +14155550123", text: $viewModel.enrollmentPhone)
                        #if !os(macOS)
                        .textContentType(.telephoneNumber)
                        .keyboardType(.phonePad)
                        #endif
                        .disableAutocorrection(true)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif
                    if let attemptError = viewModel.attemptError {
                        Text(attemptError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    // Only a delivery method the server offered is sent. A phone that offers none isn't shown at all.
                    ForEach(deliveryMethods, id: \.self) { method in
                        Button {
                            Task { await viewModel.enrollPhone(viewModel.enrollmentPhone, deliveryMethod: method) }
                        } label: {
                            Text(method == .voice ? "Send the code by voice call" : "Send the code by SMS")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(viewModel.isLoading || viewModel.enrollmentPhone.isEmpty)
                    }
                    chooseAnotherFactorButton

                case .enrollingPush(let uri, let appleAppLink, let googleAppLink, let appName):
                    // The server sends the name of the app, such as the tenant's own, so the screen can name the one to install.
                    Text(verbatim: "Install \(appName ?? "the push notification app") on your phone, then scan this QR code with it.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    QRCodeView(text: uri)
                        .frame(maxWidth: .infinity)
                    storeLink("App Store", appleAppLink)
                    storeLink("Google Play", googleAppLink)
                    ProgressView()
                        .frame(maxWidth: .infinity)
                    Text("Waiting for you to finish in the app…")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Button {
                        viewModel.reset()
                    } label: {
                        Text("Cancel")
                    }
                    .buttonStyle(SecondaryButtonStyle())

                case .enrollRecoveryCode:
                    Text("Get your recovery code")
                        .font(.headline)
                    Text("This account also needs a recovery code. It signs you in if you lose your other factors. This step can't be skipped.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    if let attemptError = viewModel.attemptError {
                        Text(attemptError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    Button {
                        Task { await viewModel.enrollRecoveryCode() }
                    } label: {
                        Text("Get my recovery code")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading)

                case .confirmRecoveryCode(let newCode):
                    Text("New recovery code")
                        .font(.headline)
                    Text("Save this code somewhere safe. It signs you in if you lose your other factors, and it replaces any previous recovery code.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text(verbatim: newCode)
                        .font(.body.monospaced())
                        #if !os(tvOS)
                        .textSelection(.enabled)
                        #endif
                    Button {
                        Task { await viewModel.confirmRecoveryCode() }
                    } label: {
                        Text("I've saved it")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading)

                case .confirmSignup(let signupPassword):
                    Text("Your details are verified. Complete the sign-up to finish creating your account.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    customFieldsSection
                    passkeySignupSection
                    if let signupPassword {
                        Text(passwordHint(for: signupPassword))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        SecureField(signupPassword.isRequired ? "Password" : "Password (optional)", text: $viewModel.password)
                            #if !os(tvOS)
                            .textFieldStyle(.roundedBorder)
                            #endif
                    }
                    if let attemptError = viewModel.attemptError {
                        Text(attemptError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    Button {
                        Task { await viewModel.confirmSignup(password: signupPassword == nil ? nil : viewModel.password) }
                    } label: {
                        Text(viewModel.offersPasskeySignup ? "Complete sign-up without a passkey" : "Complete sign-up")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(viewModel.isLoading || (signupPassword != nil && viewModel.password.isEmpty))
                    if let signupPassword, !signupPassword.isRequired {
                        Button {
                            Task { await viewModel.confirmSignup() }
                        } label: {
                            Text("Skip the password")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(viewModel.isLoading)
                    }

                #if PASSKEYS_PLATFORM
                case .verifyPasskey(let options):
                    Text("Sign in with a passkey saved for \(options.relyingPartyId).")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    if let attemptError = viewModel.attemptError {
                        Text(attemptError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *) {
                        Button {
                            Task { await viewModel.signInWithPasskey(options: options) }
                        } label: {
                            Text("Continue with passkey")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(viewModel.isLoading)
                    }
                    Button {
                        viewModel.skipPasskey()
                    } label: {
                        Text("Use email or phone instead")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(viewModel.isLoading)
                #endif

                case .success(let credentials):
                    Text("✓ Authenticated")
                        .font(.headline)
                        .foregroundColor(.green)
                    Group {
                        LabeledValue(label: "Token type", value: credentials.tokenType)
                        LabeledValue(label: "Scope", value: credentials.scope ?? "—")
                        LabeledValue(label: "Expires", value: credentials.expiresAt.formatted())
                    }
                    ProfileSectionView(viewModel: viewModel)
                    Button {
                        viewModel.reset()
                    } label: {
                        Text("Reset")
                    }
                    .buttonStyle(SecondaryButtonStyle())

                case .failed(let message):
                    Text("Error")
                        .font(.headline)
                        .foregroundColor(.red)
                    Text(message)
                        .font(.caption)
                        .foregroundColor(.red)
                        .multilineTextAlignment(.leading)
                    Button {
                        viewModel.reset()
                    } label: {
                        Text("Try Again")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }

                if viewModel.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
            .padding()
        }
        .task { await viewModel.runBotDetectionAutorunIfRequested() }
        .onDisappear { viewModel.cancelPolling() }
    }

    /// Bot detection proof of concept: runs the flow against the mock server of `poc/bot-detection`, which answers the
    /// password step with a CAPTCHA challenge. The SDK shows the challenge page in a browser from inside the app, and
    /// sends the step again once the page is solved.
    @ViewBuilder
    private var botDetectionSection: some View {
        Divider()
        Text("Bot detection (mock server)")
            .font(.headline)
        Text("Enter an email above, press the button, then enter any password. The mock server asks for a CAPTCHA before it accepts it.")
            .font(.caption)
            .foregroundColor(.secondary)
        TextField("Mock server URL", text: $viewModel.botDetectionServerURL)
            #if !os(macOS)
            .keyboardType(.URL)
            .autocapitalization(.none)
            #endif
            .disableAutocorrection(true)
            #if !os(tvOS)
            .textFieldStyle(.roundedBorder)
            #endif
        TextField("Callback URL (empty: <bundle id>://…)", text: $viewModel.captchaCallbackURL)
            #if !os(macOS)
            .keyboardType(.URL)
            .autocapitalization(.none)
            #endif
            .disableAutocorrection(true)
            #if !os(tvOS)
            .textFieldStyle(.roundedBorder)
            #endif
        #if os(iOS)
        Picker("Browser", selection: $viewModel.captchaBrowserChoice) {
            ForEach(ContentViewModel.CaptchaBrowserChoice.allCases) { choice in
                Text(choice.rawValue).tag(choice)
            }
        }
        .pickerStyle(.menu)
        #endif
        #if WEB_AUTH_PLATFORM
        Toggle("Advertise the CAPTCHA capability", isOn: $viewModel.advertiseCaptchaCapability)
            .font(.caption)
        #endif
        Button {
            Task { await viewModel.startEmbeddedFlow(botDetectionMock: true) }
        } label: {
            Text("Login with Bot Detection (mock)")
        }
        .buttonStyle(SecondaryButtonStyle())
        .disabled(viewModel.isLoading)
    }

    /// The password rules to show next to the field. They are advisory: the server decides whether a password is accepted.
    private func passwordHint(for signupPassword: SignupPassword) -> String {
        // The server counts UTF-16 code units, so the app does as well.
        let typed = viewModel.password.utf16.count
        var hint = "At least \(signupPassword.complexity.minLength) characters (\(typed) so far)"
        let types = signupPassword.complexity.characterTypes.map(\.rawValue)
        if !types.isEmpty {
            hint += ", containing \(types.joined(separator: ", "))"
        }
        return hint + "."
    }

    /// Lets the user skip an optional identifier: the server only offers sign-up confirmation once every
    /// required identifier is verified.
    @ViewBuilder
    private var skipButton: some View {
        if viewModel.canCompleteSignup {
            Button {
                viewModel.skipToConfirmation()
            } label: {
                Text("Skip and complete sign-up")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(viewModel.isLoading)
        }
    }

    /// Goes back to the list of second factors, when the server still offers more than the one being set up.
    @ViewBuilder
    private var chooseAnotherFactorButton: some View {
        if viewModel.canChooseAnotherFactor {
            Button {
                viewModel.chooseAnotherFactor()
            } label: {
                Text("Choose another factor")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(viewModel.isLoading)
        }
    }

    private func enrollmentTitle(for action: NextAction) -> String {
        switch action {
        case .enrollTotp:
            return "Authenticator app"
        case .enrollPhone:
            return "Phone (SMS or voice call)"
        case .enrollPush:
            return "Push notifications"
        default:
            return "Another factor"
        }
    }

    /// What the authenticator app is being set up for, for example "Auth0 · alice@example.com". `nil` when the URI has
    /// neither the issuer nor the account name.
    private func totpLabel(for totp: TotpUri) -> String? {
        let parts = [totp.issuer, totp.accountName].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A link to the push app in a store, when the server sent one. tvOS can't open links, so it shows the address.
    @ViewBuilder
    private func storeLink(_ store: String, _ address: String?) -> some View {
        if let address {
            #if os(tvOS)
            Text("\(store): \(address)")
                .font(.caption)
                .foregroundColor(.secondary)
            #else
            if let url = URL(string: address) {
                Link("Get the app from \(store)", destination: url)
                    .font(.subheadline)
            } else {
                Text("\(store): \(address)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            #endif
        }
    }

    /// Optional values the sign-up sends as `custom_fields`, for a tenant whose pre-user-registration Action reads them.
    /// A field left empty is not sent. Every way of completing the sign-up below sends them, so they come first.
    @ViewBuilder
    private var customFieldsSection: some View {
        Text("Optional details for the sign-up Action, sent as custom fields. For example company: Acme and plan: pro.")
            .font(.caption)
            .foregroundColor(.secondary)
        TextField("Company", text: $viewModel.signupCompany)
            #if !os(macOS)
            .autocapitalization(.none)
            #endif
            .disableAutocorrection(true)
            #if !os(tvOS)
            .textFieldStyle(.roundedBorder)
            #endif
        TextField("Plan", text: $viewModel.signupPlan)
            #if !os(macOS)
            .autocapitalization(.none)
            #endif
            .disableAutocorrection(true)
            #if !os(tvOS)
            .textFieldStyle(.roundedBorder)
            #endif
    }

    /// Offers to finish the sign-up with a passkey instead of a password, when the server made that offer. A sign-up
    /// started with "Signup with Passkey" says so when it didn't, to help check the setup.
    @ViewBuilder
    private var passkeySignupSection: some View {
        #if PASSKEYS_PLATFORM
        if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *) {
            if let passkey = viewModel.offeredPasskeyRegistration {
                Text("Create a passkey for \(passkey.userName) on \(passkey.relyingPartyId), instead of a password.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button {
                    Task { await viewModel.confirmSignup(creatingPasskeyFor: passkey) }
                } label: {
                    Text("Create a passkey")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(viewModel.isLoading)
            } else if viewModel.passkeySignupRequested {
                Text(viewModel.signupPasskeyRequirement == CredentialRequirement.none
                     ? "The server did not offer a passkey for this sign-up. It does so only on a custom domain, for a connection with passkeys enabled."
                     : "The server announced a passkey, but its offer couldn't be read. Check the SDK log for a warning.")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
        #endif
    }

    /// Offers the passkey the server made available next to the identify steps.
    @ViewBuilder
    private var passkeyButton: some View {
        #if PASSKEYS_PLATFORM
        if viewModel.canUsePasskey {
            Button {
                viewModel.usePasskey()
            } label: {
                Text("Use a passkey")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(viewModel.isLoading)
        }
        #endif
    }

    /// Buttons for switching to another method offered by the latest response.
    @ViewBuilder
    private var alternativeActionButtons: some View {
        ForEach(Array(viewModel.alternativeActions.enumerated()), id: \.offset) { _, action in
            Button {
                viewModel.selectAction(action)
            } label: {
                Text(title(for: action))
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(viewModel.isLoading)
        }
    }

    private func title(for action: NextAction) -> String {
        switch action {
        case .challengeEmail:
            return "Use email code"
        case .challengePhone(_, let identifier, _):
            return "Use phone \(identifier)"
        case .challengePush(_, let name):
            return "Use push notification on \(name)"
        case .verifyOTP(let channel, _):
            return channel == .totp ? "Use authenticator app code" : "Enter a code"
        case .verifyRecoveryCode:
            return "Use recovery code"
        #if PASSKEYS_PLATFORM
        case .verifyPasskey:
            return "Use a passkey"
        #endif
        default:
            return "Use another method"
        }
    }
}

// MARK: - Subviews

struct ProfileSectionView: View {
    @ObservedObject var viewModel: ContentViewModel

    var body: some View {
        VStack(spacing: 10) {
            Text("My Account Profile")
                .font(.headline)

            // MARK: Get

            profileField("fields (comma-separated, optional)", text: $viewModel.profileFieldsFilter)
            Toggle("include_fields (off = exclude the listed fields)", isOn: $viewModel.includeProfileFields)
                .font(.caption)

            Button {
                Task { await viewModel.getProfile() }
            } label: {
                Label("Get Profile", systemImage: "person.crop.circle")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(viewModel.isLoading)

            // MARK: Update

            profileField("given_name", text: $viewModel.profileGivenName)
            profileField("family_name", text: $viewModel.profileFamilyName)
            profileField("name", text: $viewModel.profileName)
            profileField("nickname", text: $viewModel.profileNickname)
            profileField("picture (https URL)", text: $viewModel.profilePicture)

            Button {
                Task { await viewModel.updateProfile() }
            } label: {
                Label("Update Profile", systemImage: "square.and.pencil")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(viewModel.isLoading)

            if let error = viewModel.profileError {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let output = viewModel.profileOutput {
                Text(output)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    #if !os(tvOS)
                    .textSelection(.enabled)
                    #endif
            }
        }
    }

    private func profileField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(text: text) {
            Text(placeholder)
        }
        #if !os(tvOS)
        .textFieldStyle(.roundedBorder)
        #endif
        #if os(iOS)
        .textInputAutocapitalization(.never)
        .disableAutocorrection(true)
        #endif
    }
}

private struct LabeledValue: View {
    let label: String
    let value: String
    var body: some View {
        HStack(alignment: .top) {
            Text(label + ":")
                .font(.caption)
                .foregroundColor(.secondary)
                .frame(width: 80, alignment: .leading)
            Text(value)
                .font(.caption.monospaced())
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity)
            .padding()
            .background(Color.blue)
            .foregroundColor(.white)
            .cornerRadius(10)
            .opacity(configuration.isPressed ? 0.7 : 1.0)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity)
            .padding()
            .background(Color.white)
            .foregroundColor(.blue)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.blue, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.7 : 1.0)
    }
}

#if os(macOS)
private func getCurrentWindow() -> NSWindow? {
    NSApplication.shared.keyWindow
        ?? NSApplication.shared.mainWindow
        ?? NSApplication.shared.windows.first
}
#else
private struct WindowKey: EnvironmentKey {
    static let defaultValue: UIWindow? = nil
}

extension EnvironmentValues {
    var window: UIWindow? {
        get { self[WindowKey.self] }
        set { self[WindowKey.self] = newValue }
    }
}

struct WindowReaderModifier: ViewModifier {
    @State private var window: UIWindow?
    func body(content: Content) -> some View {
        content
            .environment(\.window, window)
            .background(WindowAccessor(window: $window))
    }
}

struct WindowAccessor: UIViewRepresentable {
    @Binding var window: UIWindow?
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { self.window = uiView.window }
    }
}

extension View {
    func withWindowReader() -> some View {
        self.modifier(WindowReaderModifier())
    }
}
#endif
