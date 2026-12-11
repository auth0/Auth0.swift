## Embedded Auth (iOS / macOS / tvOS / watchOS / visionOS) [Beta]

**See all the available features in the [API documentation ↗](https://auth0.github.io/Auth0.swift/documentation/auth0/embeddedauth)**

- [Obtain a client](#obtain-a-client)
- [Start the flow and step through next actions](#start-the-flow-and-step-through-next-actions)
- [Every step at a glance](#every-step-at-a-glance)
- [Username](#username)
- [Password](#password)
- [Email code](#email-code)
- [Phone code](#phone-code)
- [Authenticator app code](#authenticator-app-code)
- [Passkey](#passkey)
- [Sign up](#sign-up)
- [Sign up with a password](#sign-up-with-a-password)
- [Sign up with a passkey](#sign-up-with-a-passkey)
- [MFA flows](#mfa-flows)
- [MFA enrollment](#mfa-enrollment)
- [Error handling during the flow](#error-handling-during-the-flow)

### Embedded Authorization flow

> [!IMPORTANT]
> The embedded authorization flow is currently in [Beta](https://auth0.com/docs/troubleshoot/product-lifecycle/product-release-stages#beta). Please reach out to Auth0 support to get it enabled for your tenant and application.

#### Obtain a client

```swift
let client = Auth0.embeddedAuth()
```

> [!NOTE]
> `Auth0.embeddedAuth()` loads credentials from `Auth0.plist`. Supply them directly with `Auth0.embeddedAuth(clientId:domain:)`.

#### Start the flow and step through next actions

> [!NOTE]
> Sign-in with an email OTP (`.challengeEmail` / `.verifyOTP`) is for **existing users**. New users register through the [sign-up](#sign-up) steps (`.signup` / `.confirmSignup`), which reuse the same identify, challenge and verify steps and which the server offers only when the connection allows self-registration.

> [!NOTE]
> New next actions can be added in future releases, and `.signup` / `.confirmSignup`, `.verifyPasskey` and the [MFA enrollment](#mfa-enrollment) actions (`.enrollTotp`, `.confirmTotp`, `.enrollPhone`, `.enrollPush` and `.enrollRecoveryCode`) were added during the v4 beta, as were the `.invalidPasskey`, `.passkeyRegistrationFailed`, `.invalidPhone` and `.tooManyRequests` sub-reasons and the `.invalidInput` and `.tooManyAuthenticators` error reasons. If you switch over `NextAction`, `EmbeddedCapability` or `EmbeddedAuthErrorReason`, keep a `default:` branch (or handle `.unknown`) so new cases don't break your build. The passkey cases, `.verifyPasskey`, `.invalidPasskey` and `.passkeyRegistrationFailed`, exist only where passkeys are supported (iOS, macOS, Mac Catalyst and visionOS). If your app also targets tvOS or watchOS, wrap the code that names them in `#if !os(tvOS) && !os(watchOS)`.

> [!IMPORTANT]
> Choose the step to present by the **type** of the entry in `nextActions`, never by its **position**, and always handle the other entries too. The order is up to the server, and `authorize(connection:)` now advertises passkey sign-in where the platform supports it, so a passkey entry can appear next to the identify steps. See [Passkey](#passkey).

`authorize(connection:)` uses a default scope of `"openid profile email offline_access"`, which ensures `Credentials.idToken` is populated after a successful `verifyOtp` or `verifyPassword`. Pass a custom `scope:` to the full `authorize(connection:capabilities:scope:audience:)` overload if needed.

> [!NOTE]
> Every flow is protected with PKCE (S256). `authorize` generates the code challenge and the SDK sends the matching code verifier when it exchanges the authorization code, so there is nothing to configure.

```swift
func runEmbeddedAuth(connection: String) async throws -> Credentials {
    do {
        // This always throws — read reason to know what to present.
        try await client.authorize(connection: connection).start()
        fatalError("authorize always throws on the first call")
    } catch let error as EmbeddedAuthError {
        guard case .insufficientAuthorization(_, let nextActions) = error.reason else {
            throw error
        }
        return try await handleNextActions(nextActions)
    }
}

func handleNextActions(_ actions: [NextAction]) async throws -> Credentials {
    // Choose the step by its type, never by its position: the order of `actions` is up to the server.
    // Here the app prefers a passkey when it is offered, and otherwise takes the first entry it can present.
    #if os(tvOS) || os(watchOS)
    let preferred = actions.first // There are no passkeys on tvOS and watchOS.
    #else
    let preferred = actions.first { if case .verifyPasskey = $0 { return true } else { return false } } ?? actions.first
    #endif
    guard let action = preferred else {
        throw EmbeddedAuthError(info: ["error": "no_next_steps"], statusCode: 0)
    }
    // A step that continues the flow never returns: it always throws `.insufficientAuthorization` with the entries to
    // present next. `nextActions(after:)` reads them (see "Every step at a glance"), and the app presents them in turn.
    switch action {
    case .identifyEmail:
        let email = // … collect email from your UI …
        return try await handleNextActions(nextActions { try await client.identify(email, type: .email).start() })
    case .identifyPhone:
        let phone = // … collect phone number from your UI …
        return try await handleNextActions(nextActions { try await client.identify(phone, type: .phone).start() })
    case .identifyUsername:
        let username = // … collect username from your UI …
        return try await handleNextActions(nextActions { try await client.identify(username, type: .username).start() })
    case .challengeEmail(let index, let identifier):
        // identifier is the masked destination, e.g. "al**@example.com".
        // index selects the user's authenticator — pass it back unchanged (it is not a position in `actions`).
        return try await handleNextActions(nextActions { try await client.challengeEmail(index: index).start() })
    case .challengePhone(let index, let identifier, let deliveryMethods):
        // Pick a delivery method from deliveryMethods and show identifier to the user. Only send a method the server
        // offered: when the list is empty, skip this entry only, so a later phone entry can still be used.
        guard let method = deliveryMethods.first else {
            return try await handleNextActions(actions.filter { $0 != action })
        }
        return try await handleNextActions(nextActions {
            try await client.challengePhone(index: index, deliveryMethod: method).start()
        })
    case .challengePush(let index, let name):
        // name is the display name of the push device, e.g. "Diego's iPhone"
        return try await handleNextActions(nextActions { try await client.challengePush(index: index).start() })
    case .verifyOTP(let channel, let identifier):
        let otp = // … collect OTP from your UI (shown at: identifier ?? "") …
        return try await client.verifyOtp(otp, type: channel == .totp ? .totp : .oob).start()
    case .verifyOob(let pollInMs, _):
        // The second value is the push enrollment URI: it is set only while a push is being enrolled,
        // see "MFA enrollment".
        return try await pollForPushApproval(pollInMs: pollInMs)
    case .verifyPassword:
        let password = // … collect password from your UI …
        return try await client.verifyPassword(password).start()
    case .verifyRecoveryCode:
        let code = // … collect recovery code from your UI …
        return try await handleNextActions(nextActions { try await client.verifyRecoveryCode(code).start() })
    case .confirmRecoveryCode(let newCode):
        // Display newCode to the user so they can record it before continuing.
        return try await client.confirmRecoveryCode().start()
    case .signup(let identifiers, let passwordRequirement, let passkeyRequirement):
        // The server offers to register a new user. identifiers lists the identifiers it accepts
        // and whether each is required. passwordRequirement says whether a password will be asked for
        // at the end: .none, .optional or .required. passkeyRequirement says whether a passkey will be
        // offered at the end. Call signup() only if the user chose to create an account.
        return try await handleNextActions(nextActions { try await client.signup().start() })
    case .confirmSignup(let password, _):
        // The registration steps are complete. This finishes the sign-up and signs the user in.
        // password is nil when the connection does not collect one. Otherwise ask the user for it,
        // see "Sign up with a password". The second value is set when the server offers to create a passkey
        // instead, see "Sign up with a passkey". This sample signs up without it.
        var entered: String?
        if let password {
            // Your own UI. Return nil to skip the password when !password.isRequired.
            entered = await askUserForPassword(rules: password.complexity, isRequired: password.isRequired)
        }
        return try await client.confirmSignup(password: entered).start()
    case .enrollTotp, .confirmTotp, .enrollPhone, .enrollPush, .enrollRecoveryCode:
        // The user has to set up a second factor before the sign-in can finish. See "MFA enrollment".
        return try await enrollSecondFactor(actions)
    #if !os(tvOS) && !os(watchOS)
    case .verifyPasskey(let options, _):
        // This case doesn't exist on tvOS and watchOS. Passkey sign-in needs iOS 16.6+, macOS 13.5+ or
        // visionOS 1.0+. See the "Passkey" section.
        if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *) {
            return try await signInWithPasskey(options: options, otherActions: actions)
        }
        // On an older OS passkeys aren't available: use another entry instead.
        return try await handleNextActions(actions.filter { if case .verifyPasskey = $0 { return false } else { return true } })
    #endif
    case .unknown:
        throw EmbeddedAuthError(info: ["error": "unsupported_action"], statusCode: 0)
    }
}
```

The steps that continue the flow, such as `identify(_:type:)` and `challengeEmail(index:)`, never return: they always fail with `.insufficientAuthorization` and the entries to present next. The sample reads them with `nextActions(after:)`, which is defined in [Every step at a glance](#every-step-at-a-glance), and presents them in turn. The steps that return `Credentials` can continue too, for example with a wrong code or a second factor: the sections below show how to handle them.

<details>
  <summary>Using callbacks</summary>

```swift
Auth0.embeddedAuth()
    .authorize(connection: "my-connection")
    .start { result in
        switch result {
        case .success:
            // authorize() always fails on the first call — unreachable in practice
            break
        case .failure(let error):
            if case .insufficientAuthorization(_, let nextActions) = error.reason,
               nextActions.contains(.identifyEmail) {
                // Show email input
            } else {
                print("Failed with: \(error)")
            }
        }
    }
```
</details>

#### Every step at a glance

Each `EmbeddedAuth` function is the answer to one entry of `nextActions`. Call it when that entry is on offer, never before. A step that continues the flow always fails with `.insufficientAuthorization` and the entries to act on next, so read `nextActions` from the error. A step that finishes the flow returns `Credentials`.

| Function | Call it when `nextActions` has | Outcome | Details |
|---|---|---|---|
| `authorize(connection:capabilities:scope:audience:)` | Nothing: it starts the flow | Always fails with the first `nextActions` | [Start the flow](#start-the-flow-and-step-through-next-actions) |
| `identify(_:type:)` | `.identifyEmail`, `.identifyPhone` or `.identifyUsername` | Continues: a code challenge or `.verifyPassword` | [Username](#username), [Email code](#email-code), [Phone code](#phone-code) |
| `challengeEmail(index:)` | `.challengeEmail` | Continues: `.verifyOTP` | [Email code](#email-code) |
| `challengePhone(index:deliveryMethod:)` | `.challengePhone` | Continues: `.verifyOTP` | [Phone code](#phone-code) |
| `challengePush(index:)` | `.challengePush` | Continues: `.verifyOob` | [Push notification](#mfa-flows) |
| `verifyOtp(_:type:)` | `.verifyOTP` | Returns `Credentials`, or continues with a second factor | [Email code](#email-code), [Phone code](#phone-code), [Authenticator app code](#authenticator-app-code) |
| `verifyOob()` | `.verifyOob` | Returns `Credentials` once approved, otherwise continues | [Push notification](#mfa-flows) |
| `verifyPassword(_:)` | `.verifyPassword` | Returns `Credentials`, or continues with a second factor | [Password](#password) |
| `verifyRecoveryCode(_:)` | `.verifyRecoveryCode` | Continues: `.confirmRecoveryCode(newCode:)` | [Recovery code](#mfa-flows) |
| `confirmRecoveryCode()` | `.confirmRecoveryCode` | Returns `Credentials` | [Recovery code](#mfa-flows) |
| `verifyPasskey(_:)` | `.verifyPasskey` | Returns `Credentials`, or continues with a second factor | [Passkey](#passkey) |
| `signup()` | `.signup` | Continues: the registration steps | [Sign up](#sign-up) |
| `confirmSignup(password:)` | `.confirmSignup` | Returns `Credentials`. `confirmSignup(password:customFields:)` also sends custom fields | [Sign up with a password](#sign-up-with-a-password), [Auth0 Actions](#auth0-actions-custom-errors-and-sign-up-custom-fields) |
| `confirmSignup(passkey:)` | `.confirmSignup` with a `passkey` offer | Returns `Credentials`. `confirmSignup(passkey:customFields:)` also sends custom fields | [Sign up with a passkey](#sign-up-with-a-passkey), [Auth0 Actions](#auth0-actions-custom-errors-and-sign-up-custom-fields) |
| `enrollTotp()` | `.enrollTotp` | Continues: `.confirmTotp(totp:)` | [MFA enrollment](#mfa-enrollment) |
| `confirmTotp(_:)` | `.confirmTotp` | Returns `Credentials`, or continues with `.enrollRecoveryCode` | [MFA enrollment](#mfa-enrollment) |
| `enrollPhone(_:deliveryMethod:)` | `.enrollPhone` | Continues: `.verifyOTP`, confirmed with `verifyOtp(_:type:)` | [MFA enrollment](#mfa-enrollment) |
| `enrollPush()` | `.enrollPush` | Continues: `.verifyOob(pollInMs:uri:)` with the enrollment `uri` | [MFA enrollment](#mfa-enrollment) |
| `enrollRecoveryCode()` | `.enrollRecoveryCode` | Continues: `.confirmRecoveryCode(newCode:)` | [MFA enrollment](#mfa-enrollment) |

The next sections follow one sign-in from the first screen to the credentials. They use this helper to read the entries a continuing step offers:

```swift
/// Runs a step that continues the flow and returns the `nextActions` it offers.
func nextActions(after step: () async throws -> Void) async throws -> [NextAction] {
    do {
        try await step()
    } catch let error as EmbeddedAuthError {
        guard case .insufficientAuthorization(_, let actions) = error.reason else { throw error }
        return actions
    }
    throw EmbeddedAuthError(info: ["error": "unexpected_success"], statusCode: 0)
}
```

#### Username

When `nextActions` contains `.identifyUsername`, submit the username with `identify(_:type:)` and `.username`. It continues like the email and phone steps. `.verifyPassword` is the next step for a username, because the server requires a password for username sign-in.

The connection's username rules apply. A malformed username comes back as `.invalidRequest`, which ends the flow.

```swift
try await client.identify("alice", type: .username).start()
```

#### Password

When `nextActions` contains `.verifyPassword`, submit the user's password with `verifyPassword(_:)`. Like `verifyOtp`, it returns `Credentials` on success. If the user has to complete a second factor, it instead fails with `.insufficientAuthorization` and the MFA actions in `nextActions` (see below).

A wrong password fails with `.insufficientAuthorization(.invalidIdentifierOrPassword, nextActions)`. The flow stays live on a rotated session, and `nextActions` is `[.verifyPassword]` again, so show the error and present the password step once more. The server deliberately does not say whether the password or the user was wrong.

If a second factor is required but the user has none, `verifyPassword` fails with `.insufficientAuthorization` and the enrollment steps in `nextActions` when the app advertises them, which the default capabilities do: see [MFA enrollment](#mfa-enrollment). When the server offers none to enroll, it fails with `.noEligibleFactors` after a correct password. The flow has ended: fall back to a redirect-based flow such as Universal Login.

An empty password is sent to the server like any other and comes back as `.invalidRequest`, which ends the flow. Disable the submit button while the field is empty.

After a wrong password the server offers only `.verifyPassword` again, never an identify step. To let the user correct the username or email, start a new flow with `authorize()`. Do not let the user retry endlessly: after several failures, offer a password reset or a different account.

```swift
func signIn(password: String) async throws -> Credentials {
    do {
        return try await client.verifyPassword(password).start()
    } catch let error as EmbeddedAuthError {
        switch error.reason {
        case .insufficientAuthorization(.invalidIdentifierOrPassword, let nextActions):
            // Show "incorrect username or password". nextActions is [.verifyPassword]: ask for the password again.
            return try await handleNextActions(nextActions)
        case .noEligibleFactors:
            // The password was right but a second factor is required, and the user has none and none can be enrolled.
            throw error
        case .insufficientAuthorization(_, let nextActions):
            // Any other continuation, for example a second factor after the password.
            return try await handleNextActions(nextActions)
        default:
            throw error
        }
    }
}
```

#### Email code

Sign-in with an email code is for existing users, and takes three steps.

1. **Identify.** When `nextActions` has `.identifyEmail`, call `identify(_:type:)` with `.email`. The request always continues. For a user with an email authenticator the next entry is `.challengeEmail(index:identifier:)`, where `identifier` is the masked address (`"al**@example.com"`) to show the user.
2. **Challenge.** Call `challengeEmail(index:)` with the `index` of that entry, unchanged: it picks one of the user's authenticators and isn't a position in `nextActions`. The server sends the code and the request continues with `.verifyOTP(channel: .email, identifier:)`.
3. **Verify.** Ask the user for the code and call `verifyOtp(_:type:)` with `.oob`. It returns `Credentials`, or continues if a second factor is required.

```swift
func signInWithEmailCode(email: String, askForCode: (_ sentTo: String?) async -> String) async throws -> Credentials {
    var actions = try await nextActions { try await client.identify(email, type: .email).start() }

    for case .challengeEmail(let index, _) in actions {
        actions = try await nextActions { try await client.challengeEmail(index: index).start() }
        break
    }

    for case .verifyOTP(_, let sentTo) in actions {
        do {
            return try await client.verifyOtp(await askForCode(sentTo), type: .oob).start()
        } catch let error as EmbeddedAuthError {
            // A wrong code, or a second factor the account requires: continue with the entries the server offers.
            guard case .insufficientAuthorization(_, let nextActions) = error.reason else { throw error }
            return try await handleNextActions(nextActions)
        }
    }
    throw EmbeddedAuthError(info: ["error": "no_next_steps"], statusCode: 0)
}
```

A wrong code fails with `.insufficientAuthorization(.invalidIdentifierOrCode, nextActions)` (or `.invalidCode` once the user is identified), and `nextActions` still has `.verifyOTP`: show the error and ask for another code. After too many wrong codes the flow ends with `.tooManyWrongOtpAttempts`: start over with `authorize()`. If `challengeEmail(index:)` or `verifyOtp(_:type:)` fails with `.network`, the session is kept and the same step can be called again.

#### Phone code

The phone flow is the email flow with a delivery method.

1. **Identify.** When `nextActions` has `.identifyPhone`, call `identify(_:type:)` with `.phone`. The next entry is `.challengePhone(index:identifier:deliveryMethods:)`. `identifier` is the masked number, and `deliveryMethods` lists `.text` and `.voice` as far as the authenticator supports them. It can be empty when the server offers only methods this SDK version doesn't know: use another entry then.
2. **Challenge.** Let the user pick a method, or take the first, and call `challengePhone(index:deliveryMethod:)` with the entry's `index` unchanged. The request continues with `.verifyOTP` for the channel you picked.
3. **Verify.** Call `verifyOtp(_:type:)` with `.oob`.

```swift
func signInWithPhoneCode(phone: String, askForCode: (_ sentTo: String?) async -> String) async throws -> Credentials {
    var actions = try await nextActions { try await client.identify(phone, type: .phone).start() }

    // Only send a delivery method the server offered. Without one, use another entry.
    for case .challengePhone(let index, _, let methods) in actions {
        guard let method = methods.first else { return try await handleNextActions(actions) }
        actions = try await nextActions {
            try await client.challengePhone(index: index, deliveryMethod: method).start()
        }
        break
    }

    for case .verifyOTP(_, let sentTo) in actions {
        do {
            return try await client.verifyOtp(await askForCode(sentTo), type: .oob).start()
        } catch let error as EmbeddedAuthError {
            // A wrong code, or a second factor the account requires: continue with the entries the server offers.
            guard case .insufficientAuthorization(_, let nextActions) = error.reason else { throw error }
            return try await handleNextActions(nextActions)
        }
    }
    throw EmbeddedAuthError(info: ["error": "no_next_steps"], statusCode: 0)
}
```

Wrong codes, too many attempts and network failures behave as in [Email code](#email-code).

#### Authenticator app code

A time-based code from an authenticator app has no challenge step: when `nextActions` has `.verifyOTP` with the `.totp` channel, ask the user for the code and call `verifyOtp(_:type:)` with `.totp`, not `.oob`.

```swift
for case .verifyOTP(let channel, _) in actions where channel == .totp {
    return try await client.verifyOtp(code, type: .totp).start()
}
```

A wrong code fails like an email code, and the same limits apply.

#### Passkey

When `nextActions` contains `.verifyPasskey(options:requestJson:)`, the server offers to sign the user in with a passkey. A passkey identifies and verifies the user in one step, so it is offered in the first `nextActions`, next to the identify steps, and the identify steps are always offered alongside it as a fallback. Show the system passkey UI, then pass the result to `verifyPasskey(_:)`. Like `verifyPassword`, it returns `Credentials` on success. The SDK doesn't show any UI: that is up to your app.

Passkey sign-in is available on iOS 16.6+, macOS 13.5+ (including Mac Catalyst) and visionOS 1.0+. On tvOS and watchOS the passkey API doesn't exist: `verifyPasskey(_:)`, `NextAction.verifyPasskey`, `EmbeddedCapability.verifyPasskey`, `PasskeyRequestOptions` and the `.invalidPasskey` sub-reason are all unavailable there, and the SDK doesn't advertise the capability. If your app also targets tvOS or watchOS, wrap the code that uses them in `#if !os(tvOS) && !os(watchOS)`. Only discoverable passkeys are supported.

**Prerequisites**

- A deployment target of iOS 16.6+, macOS 13.5+ or visionOS 1.0+ for the code that calls `verifyPasskey(_:)`.
- A [custom domain](https://auth0.com/docs/customize/custom-domains) configured for your Auth0 tenant. The server doesn't offer passkeys on the canonical `*.auth0.com` domain.
- Passkey login enabled on the connection.
- The iOS **Device Settings** configured for your Auth0 application, as for [passkey login](authentication-api/login-passkey.md#prerequisites).

> [!NOTE]
> The prerequisites of the standalone passkey login also include enabling the **Passkeys** grant for the application. Whether the embedded flow needs it too isn't confirmed yet: if the server doesn't offer the passkey with the prerequisites above, check that grant as well.

The SDK can't tell why a passkey wasn't offered: the capability wasn't declared, passkey login is off on the connection, or the domain isn't a custom domain.

**On by default**

`authorize(connection:)` advertises `EmbeddedCapability.verifyPasskey` as part of `EmbeddedCapability.all`, on the platforms that support it, so the server may offer `.verifyPasskey(options:requestJson:)`. Choose the step to present by the **type** of the entry in `nextActions`, never by its **position**: the order is up to the server. To turn passkey sign-in off, pass an explicit list of capabilities without it (tvOS and watchOS have no passkey capability, so there is nothing to turn off there):

```swift
let withoutPasskey = EmbeddedCapability.all.filter { $0 != .verifyPasskey }
try await client.authorize(connection: connection,
                           capabilities: withoutPasskey,
                           scope: "openid profile email offline_access",
                           audience: nil).start()
```

**Sign in with a passkey**

`PasskeyRequestOptions` carries the main options the server sent: `relyingPartyId`, `challengeData`, `timeout` (in milliseconds), `userVerification`, `allowedCredentialIds` and `hints`. The first four are always present, and an offer that lacks one of them, or has a `userVerification` value that your SDK version doesn't recognise, isn't passed to your app. `allowedCredentialIds` and `hints` can be empty. Use the options as sent, and don't reuse the options of an earlier offer. The SDK doesn't build or present any passkey UI: your app builds the platform request from these options, as the `assertionRequest()` helper in the sample below does, and shows it with `ASAuthorizationController`. The helper applies the relying party, the challenge, the user verification preference and the allowed credentials. `timeout` and `hints` have no platform equivalent, so they aren't applied, and the SDK doesn't impose a timeout of its own.

The next action also carries `requestJson`, the complete options object the server sent, as a JSON string. It includes members that `PasskeyRequestOptions` doesn't model. Use it if your app runs the passkey with its own WebAuthn code instead of the system request built from `options`. It holds the challenge, so don't log it, and use it for one attempt only.

```swift
// Compile this code only for iOS, macOS and visionOS: wrap it in `#if !os(tvOS) && !os(watchOS)`
// if your app also targets tvOS or watchOS.
import AuthenticationServices

@MainActor
@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
func signInWithPasskey(options: PasskeyRequestOptions, otherActions: [NextAction]) async throws -> Credentials {
    let sheet = PasskeySheet() // Your wrapper around ASAuthorizationController, see below.
    do {
        let assertion = try await sheet.assertion(for: options)
        return try await client.verifyPasskey(assertion).start()
    } catch let error as ASAuthorizationError where error.code == .canceled {
        // The user cancelled, or has no passkey. The session is still valid: offer another entry from `otherActions`,
        // for example `.identifyEmail`. Don't call verifyPasskey(_:) again with the same options.
        let others = otherActions.filter { if case .verifyPasskey = $0 { return false } else { return true } }
        return try await handleNextActions(others)
    } catch let error as EmbeddedAuthError {
        switch error.reason {
        case .insufficientAuthorization(.invalidPasskey, let nextActions):
            // The passkey couldn't be verified. The previous assertion can't be reused. If the server offers the
            // passkey again, nextActions holds NEW options: run the sheet again with those. Otherwise, or if the
            // user gives up, offer the other entries.
            return try await handleNextActions(nextActions)
        case .insufficientAuthorization(_, let nextActions):
            // For example a second factor after the passkey.
            return try await handleNextActions(nextActions)
        default:
            throw error
        }
    }
}

@MainActor
@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
final class PasskeySheet: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<ASAuthorizationPlatformPublicKeyCredentialAssertion, Error>?
    private var controller: ASAuthorizationController?

    func assertion(for options: PasskeyRequestOptions) async throws -> ASAuthorizationPlatformPublicKeyCredentialAssertion {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [options.assertionRequest()])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            controller.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController,
                                 didCompleteWithAuthorization authorization: ASAuthorization) {
        if let assertion = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion {
            continuation?.resume(returning: assertion)
        } else {
            continuation?.resume(throwing: ASAuthorizationError(.failed))
        }
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        // … return the window of your app …
    }
}

// Your helper, not part of the SDK: builds the platform request from the options the server sent.
@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
extension PasskeyRequestOptions {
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
```

<details>
  <summary>Using callbacks</summary>

```swift
if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *) {
    // `assertion` comes from the ASAuthorizationControllerDelegate.
    client.verifyPasskey(assertion).start { result in
        switch result {
        case .success(let credentials):
            // Use credentials
            break
        case .failure(let error):
            // Switch over error.reason as shown above.
            print("Failed with: \(error)")
        }
    }
}
```
</details>

**Autofill (iOS)**

For the best experience on iOS, offer the passkey in AutoFill on the first screen, with no typing: set `textContentType = .username` on the email field, start `ASAuthorizationController(authorizationRequests: [options.assertionRequest()]).performAutoFillAssistedRequests()` when the screen appears, using the `assertionRequest()` helper from the sample above, and also offer a "Sign in with passkey" button that calls `performRequests()`. Keep the email field and its `identify(_:type:)` flow as the fallback. `performAutoFillAssistedRequests()` is only available on iOS. The result of an AutoFill pick goes to `verifyPasskey(_:)` like any other passkey result.

**What to expect**

| Outcome | What happens |
|---|---|
| Success | `verifyPasskey(_:)` returns `Credentials`. The SDK clears the session after the token exchange succeeds. |
| The user cancels, or has no passkey | Nothing was sent to Auth0, and the session is still valid. Use another entry from the same `nextActions`, for example `identify(_:type:)`. |
| `.insufficientAuthorization(.invalidPasskey, nextActions)` | The passkey couldn't be verified, for any reason; the server doesn't say why. The SDK adopts the rotated session. Look for `.verifyPasskey` in the **new** `nextActions` and run the sheet again with those options, or offer another entry. The server may not offer the passkey again, so don't assume it will. |
| `.insufficientAuthorization(.none, nextActions)` | More steps are needed, for example a second factor. Handle `nextActions` like any other continuation. |
| `.invalidInput(message)` | A local check failed (for example the passkey has no user handle, because only discoverable passkeys are supported). Nothing was sent and the session is kept. The message never contains passkey data. |
| `.network` | The request failed before an answer arrived. The session is kept. The SDK doesn't keep the assertion, so retrying means calling `verifyPasskey(_:)` with the same assertion again. If the failure hit the final token exchange, the server may already have used the challenge and decides what a repeated assertion gets; be ready to start over. |
| `.accessDenied`, `.invalidRequest`, `.tooManyAttempts`, `.tooManyLogins`, `.ipBlocked`, `.unknown` | The flow has ended. Start over with `authorize()`. |

The passkey offer is only valid while it is in the latest `nextActions`. After you submit another step such as `identify(_:type:)`, the offer is gone, and only a new `authorize()` offers it again. Call `verifyPasskey(_:)` right after receiving a `nextActions` that contains `.verifyPasskey`, before submitting anything else. If you call it later, the server decides what happens; expect the request to be rejected and the flow to end.

**Two ways to sign in with a passkey**

Use `verifyPasskey(_:)` inside an embedded flow, where the server offers the passkey as one of the next actions. For a standalone passkey login without the embedded flow, keep using the [Authentication API passkey methods](authentication-api/login-passkey.md). They are unchanged.

#### Sign up

When `nextActions` contains `.signup(identifiers:passwordRequirement:passkeyRequirement:)`, the connection allows self-registration. `identifiers` lists what the server collects for the new account: `.email` and/or `.phone`, each with `isRequired`. Use it to decide which fields to show. Identifiers this SDK does not recognise are left out, so the list can be empty. A username is never offered. `passwordRequirement` says whether the connection also collects a password at the end, see [Sign up with a password](#sign-up-with-a-password). `passkeyRequirement` says whether the server will offer to create a passkey at the end, see [Sign up with a passkey](#sign-up-with-a-passkey).

**Choose the capabilities.** `authorize(connection:)` advertises every capability, including sign-up. To keep sign-up out of a login screen, pass the capabilities explicitly. Without `.signup` and `.confirmSignup` the server never offers it. For a sign-up screen, advertise what sign-up uses:

```swift
// Login: everything except sign-up.
let loginCapabilities = EmbeddedCapability.all.filter { $0 != .signup && $0 != .confirmSignup }

// Sign-up: the sign-up actions, email and phone identification, their challenges and the code check.
let signupCapabilities: [EmbeddedCapability] = [
    .signup, .identifyEmail, .identifyPhone,
    .challengeEmail, .challengePhone, .verifyOTP, .confirmSignup
]

// On the login screen:
try await client.authorize(connection: connection,
                           capabilities: loginCapabilities,
                           scope: "openid profile email offline_access",
                           audience: nil).start()
```

**Collect one or more identifiers.** `signup()` never returns credentials: it always fails with `.insufficientAuthorization` and the `nextActions` for the next step. When `identifiers` lists both `.email` and `.phone`, the registration collects both with the same steps used for login: identify an identifier, send and verify its code, then do the same for the other. The server offers the identify steps it still needs, and your app picks which one to do next, so follow `nextActions` after every step instead of assuming a fixed sequence. Once every required identifier is verified the server offers `.confirmSignup(password:passkey:)`. Call `confirmSignup(password: nil)` then, or `confirmSignup(password:)` when the connection collects a password. Like `verifyOtp`, it returns `Credentials` on success. An identifier that is not required can be left out: the server offers `.confirmSignup` without it.

This example signs a user up with an email and a phone number, and a password when the connection collects one. It does the email first, then the phone number. Pass `nil` for an identifier the user left empty. An empty value is never sent, because the server rejects it:

```swift
/// Runs a step that is expected to continue the flow. Returns whether the last code was wrong, and the
/// `nextActions` the server offers.
func continuation(after step: () async throws -> Void) async throws -> (wrongCode: Bool, nextActions: [NextAction]) {
    do {
        try await step()
    } catch let error as EmbeddedAuthError {
        guard case .insufficientAuthorization(let reason, let nextActions) = error.reason else { throw error }
        switch reason {
        case .invalidCode, .invalidIdentifierOrCode: return (true, nextActions)
        default: return (false, nextActions)
        }
    }
    // During sign-up only confirmSignup(password: nil) returns credentials, so a step that succeeds is unexpected.
    throw EmbeddedAuthError(info: ["error": "unexpected_success"], statusCode: 0)
}

extension NextAction {
    var isConfirmSignup: Bool {
        if case .confirmSignup = self { return true }
        return false
    }
}

func signUp(email: String?,
            phone: String?,
            password: String?,
            askForCode: (_ sentTo: String?, _ lastCodeWasWrong: Bool) async -> String,
            askForPassword: (_ lastPasswordWasRejected: Bool) async -> String?) async throws -> Credentials {
    var password = password
    var step = try await continuation {
        try await client.authorize(connection: connection,
                                   capabilities: signupCapabilities,
                                   scope: "openid profile email offline_access",
                                   audience: nil).start()
    }
    // Only start the registration if the connection allows it, and every required identifier was provided.
    guard let identifiers = step.nextActions.compactMap({ action -> [SignupIdentifier]? in
        if case .signup(let identifiers, _, _) = action { return identifiers }
        return nil
    }).first else {
        throw EmbeddedAuthError(info: ["error": "signup_not_offered"], statusCode: 0)
    }
    for identifier in identifiers where identifier.isRequired {
        let value = identifier.type == .email ? email : phone
        if value?.isEmpty != false {
            throw EmbeddedAuthError(info: ["error": "missing_required_identifier"], statusCode: 0)
        }
    }
    step = try await continuation { try await client.signup().start() }

    var identified = Set<IdentifierType>()
    var verified = Set<OtpChannel>()
    for _ in 0..<12 {
        let actions = step.nextActions
        // An identifier the user entered is still sent while the server asks for it, even if sign-up could
        // already be confirmed without it.
        let emailPending = actions.contains(.identifyEmail) && email?.isEmpty == false && !identified.contains(.email)
        let phonePending = actions.contains(.identifyPhone) && phone?.isEmpty == false && !identified.contains(.phone)

        if actions.contains(where: \.isConfirmSignup), !emailPending, !phonePending {
            // Every required identifier is verified: create the account and sign the user in.
            do {
                return try await client.confirmSignup(password: password).start()
            } catch let error as EmbeddedAuthError {
                guard case .insufficientAuthorization(let reason, let nextActions) = error.reason else { throw error }
                switch reason {
                case .passwordRequired:
                    password = await askForPassword(false)
                case .invalidPassword:
                    password = await askForPassword(true)
                case .passwordNotAccepted:
                    // The connection does not collect a password: confirm without one.
                    password = nil
                default:
                    throw error
                }
                // The flow is still live: nextActions offers .confirmSignup again.
                step = (false, nextActions)
                continue
            }
        }
        if let (channel, sentTo) = actions.compactMap({ action -> (OtpChannel, String?)? in
            if case .verifyOTP(let channel, let identifier) = action { return (channel, identifier) }
            return nil
        }).first {
            let code = await askForCode(sentTo, step.wrongCode)
            step = try await continuation {
                _ = try await client.verifyOtp(code, type: channel == .totp ? .totp : .oob).start()
            }
            if !step.wrongCode { verified.insert(channel) }
        } else if !verified.contains(.email), let index = actions.compactMap({ action -> Int? in
            if case .challengeEmail(let index, _) = action { return index }
            return nil
        }).first {
            step = try await continuation { try await client.challengeEmail(index: index).start() }
        } else if !verified.contains(.sms), !verified.contains(.voice),
                  let (index, methods) = actions.compactMap({ action -> (Int, [PhoneDeliveryMethod])? in
                      if case .challengePhone(let index, _, let methods) = action { return (index, methods) }
                      return nil
                  }).first {
            // Only send a delivery method the server offered.
            guard let method = methods.first else { throw EmbeddedAuthError(info: ["error": "unsupported_action"], statusCode: 0) }
            step = try await continuation { try await client.challengePhone(index: index, deliveryMethod: method).start() }
        } else if emailPending, let email {
            identified.insert(.email)
            step = try await continuation { try await client.identify(email, type: .email).start() }
        } else if phonePending, let phone {
            identified.insert(.phone)
            step = try await continuation { try await client.identify(phone, type: .phone).start() }
        } else {
            throw EmbeddedAuthError(info: ["error": "unsupported_action"], statusCode: 0)
        }
    }
    throw EmbeddedAuthError(info: ["error": "too_many_steps"], statusCode: 0)
}
```

<details>
  <summary>Using callbacks</summary>

```swift
// When nextActions contains .signup(identifiers:passwordRequirement:passkeyRequirement:) and the user chose to create an account.
// Use the same client instance for every step: it holds the session.
client.signup().start { result in
    switch result {
    case .success:
        // signup() always fails with the next step — unreachable in practice
        break
    case .failure(let error):
        if case .insufficientAuthorization(_, let nextActions) = error.reason {
            // Present nextActions, for example .identifyEmail, then its challenge and verifyOtp steps
            _ = nextActions
        } else {
            // For example .accessDenied: the server rejected the sign-up. Start over with authorize().
            print("Failed with: \(error)")
        }
    }
}

// When nextActions contains .confirmSignup(password:passkey:). Pass nil when the connection does not collect a password,
// or when the password is optional and the user skipped it.
client.confirmSignup(password: password).start { result in
    switch result {
    case .success(let credentials):
        // The account is created and the user is signed in
        _ = credentials
    case .failure(let error):
        switch error.reason {
        case .network:
            // The session is kept, but the SDK does not keep the password: call confirmSignup(password:) again with it
            break
        case .insufficientAuthorization(.passwordRequired, _), .insufficientAuthorization(.invalidPassword, _),
             .insufficientAuthorization(.passwordLeaked, _):
            // Ask the user for a (new) password, then call confirmSignup(password:) again
            break
        case .insufficientAuthorization(.passwordNotAccepted, _):
            // The connection does not collect a password: call confirmSignup(password: nil)
            break
        case .passwordLeaked:
            // The password appears in a data breach. The flow has ended: start over with authorize()
            break
        default:
            print("Failed with: \(error)")
        }
    }
}
```
</details>

**Handle rejections.** If the server rejects the new user before registration, for example because an Action denies the sign-up, the request fails with `.accessDenied` and the flow ends. Start a new flow with `authorize()` and show the user the Action's `customErrorMessage` when there is one, or a generic message. An Action that rejects the data with a validation error keeps the flow open instead, see [Auth0 Actions](#auth0-actions-custom-errors-and-sign-up-custom-fields). `signup()`, `confirmSignup(password: nil)` and `confirmSignup(password:)` need an active session and fail locally with `.noActiveSession` otherwise. If `confirmSignup(password:)` fails with `.network` while exchanging the code, the session is kept and a retry sends the confirmation again. The server decides whether it can still complete. The SDK never keeps the password or the custom fields, so pass them again when you retry.

**An identifier that already has an account.** Signing up with an email or phone number that already has an account does not return an error, so sign-up can't be used to find out which accounts exist. The server answers each step as it would for a new identifier but sends no code, so any code the user enters fails with `.insufficientAuthorization(.invalidIdentifierOrCode, nextActions)`, the same as a mistyped code, until the attempt limit ends the flow with `.tooManyWrongOtpAttempts`. Requesting codes again is limited too and ends the flow with `.accessDenied`. While that identifier is required, the server never offers `.confirmSignup`. If it is optional, the user can leave it out and the account is created without it. Your app can't tell this case apart from a mistyped code, so on the code screen offer a way out, such as "Already have an account? Sign in", which starts a new login flow with `authorize()`.

##### Sign up with a password

Some connections also collect a password, as the last step of the sign-up. The identifiers are collected and verified as above. The password is sent with `confirmSignup(password:)`, which creates the account.

| Connection | `.signup` `passwordRequirement` | `.confirmSignup` `password` | What the app does |
|---|---|---|---|
| No password | `.none` | `nil` | `confirmSignup(password: nil)` |
| Password required | `.required` | set, `isRequired` is `true` | `confirmSignup(password:)` |
| Password optional | `.optional` | set, `isRequired` is `false` | `confirmSignup(password:)`, with `nil` to skip |

`passwordRequirement` lets the first screen tell the user a password is coming. When the value is wrapped in an `Optional`, write `CredentialRequirement.none`: a bare `.none` is read as `Optional.none`.

`.confirmSignup(password:passkey:)` tells you what to render. `password` is `nil` when there is no password to collect. It is also `nil` when the connection's password hints can't be read, and a `nil` doesn't lift a requirement: `confirmSignup(password:)` with `nil` is answered with `.passwordRequired` if the connection needs a password. Otherwise show a password field, mandatory when `isRequired` is `true`, and use `complexity` for hints. The server does not repeat `isRequired` at the confirm step: the client remembers it from the sign-up offer at the start of the flow, so use the same client for the whole flow. `isRequired` is `true` only when that offer said the password is required, or after the server has answered with `.passwordRequired`. Otherwise it is `false`, and a skipped password that the connection needs comes back as `.passwordRequired`, which makes `isRequired` `true` from then on.

The hints are advisory. The server is authoritative, so a password that satisfies them can still be rejected:

- `complexity.minLength` counts UTF-16 code units. Count with `password.utf16.count`, not `password.count`.
- `complexity.characterTypes` lists the character types the password must contain; all of them are required. It is empty when the server lists none, and types this SDK does not recognise are left out.
- Rules such as "at least 3 of the 4 character types" are not included, but they are still enforced.

`nil` creates the account without a password, which only works when the password is optional. The password is sent as is and nothing is trimmed, and the server treats an empty string as no password. The SDK does not check the length or the complexity locally: the server and the connection's password policy enforce the limits.

```swift
func finishSignUp(password: SignupPassword?, askForPassword: (_ lastPasswordWasRejected: Bool) async -> String?) async throws -> Credentials {
    var entered: String?
    var networkRetries = 0
    if password != nil { entered = await askForPassword(false) }
    while true {
        do {
            return try await client.confirmSignup(password: entered).start()
        } catch let error as EmbeddedAuthError {
            switch error.reason {
            case .insufficientAuthorization(.passwordRequired, _):
                // The connection needs a password and none was sent: ask for one.
                entered = await askForPassword(false)
            case .insufficientAuthorization(.invalidPassword, _):
                // The connection's password policy rejected it: show the hints again and ask for another one.
                entered = await askForPassword(true)
            case .insufficientAuthorization(.passwordLeaked, _):
                // The password appears in a data breach, and the flow is still live: ask for another one.
                entered = await askForPassword(true)
            case .insufficientAuthorization(.passwordNotAccepted, _):
                // The connection does not collect a password: confirm without one.
                entered = nil
            case .network:
                // The session is kept, but the SDK does not keep the password: send it again, a few times at most.
                networkRetries += 1
                guard networkRetries <= 3 else { throw error }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            case .passwordLeaked:
                // The password appears in a data breach. The flow has ended: start over with authorize().
                throw error
            default:
                throw error
            }
        }
    }
}
```

<details>
  <summary>Using callbacks</summary>

```swift
// Pass nil to skip an optional password, or when the connection does not collect one.
client.confirmSignup(password: enteredPassword).start { result in
    switch result {
    case .success(let credentials):
        _ = credentials
    case .failure(let error):
        switch error.reason {
        case .insufficientAuthorization(.passwordRequired, _), .insufficientAuthorization(.invalidPassword, _),
             .insufficientAuthorization(.passwordLeaked, _):
            // The flow is still live. Ask for a (new) password and call confirmSignup(password:) again.
            break
        case .insufficientAuthorization(.passwordNotAccepted, _):
            // Call confirmSignup(password: nil) instead.
            break
        case .network:
            // The SDK does not keep the password: call confirmSignup(password:) again with it.
            break
        default:
            // For example .passwordLeaked: the flow has ended. Start over with authorize().
            print("Failed with: \(error)")
        }
    }
}
```
</details>

`.passwordRequired`, `.passwordNotAccepted`, `.invalidPassword` and the sub-reason `.passwordLeaked` keep the flow live on a rotated session, and `nextActions` offers `.confirmSignup` again. If the final token exchange fails with `.network`, the session is kept and the SDK does not keep the password, so call `confirmSignup(password:)` again with it. A password that appears in a data breach is reported in one of two ways, so handle both. The sub-reason `.insufficientAuthorization(.passwordLeaked, nextActions)` keeps the flow live: ask the user for another password and call `confirmSignup(password:)` again. The top-level `.passwordLeaked` ends the flow: start a new flow with `authorize()` and let the user choose a different password. Do not log or store the password.

##### Sign up with a passkey

Some connections let the new user create a passkey as the last step of the sign-up. The identifiers are collected and verified as above. `.signup`'s `passkeyRequirement` tells the first screen whether a passkey will be offered: `.none` when it won't, otherwise `.optional`, because the server never requires one. When the server offers a passkey, the `passkey` of `.confirmSignup(password:passkey:)` carries a `SignupPasskeyOffer`. The passkey replaces the password: the server creates the account with the passkey, and a connection that requires a password doesn't ask for one. `confirmSignup(password:)` creates the account without a passkey. To create the account with a passkey, show the system passkey UI, then pass the result to `confirmSignup(passkey:)`. Like `confirmSignup(password:)`, it returns `Credentials` on success. The SDK doesn't show any UI: that is up to your app.

| Connection | `.signup` `passkeyRequirement` | `.confirmSignup` `passkey` | What the app does |
|---|---|---|---|
| No passkey | `.none` | `nil` | As in [Sign up with a password](#sign-up-with-a-password) |
| Passkey offered, password optional or not collected | `.optional` | set | The `password` of the same `.confirmSignup` is `nil`, or set with `isRequired` `false`: `confirmSignup(passkey:)`, or `confirmSignup(password:)` with a password or `nil` |
| Passkey offered, password required | `.optional` | set | The `password` of the same `.confirmSignup` is set with `isRequired` `true`: `confirmSignup(passkey:)` or `confirmSignup(password:)` with a password, one of the two is needed |

Creating a passkey is available on iOS 16.6+, macOS 13.5+ (including Mac Catalyst) and visionOS 1.0+. On tvOS and watchOS the passkey API doesn't exist: `confirmSignup(passkey:)` and the `.passkeyRegistrationFailed` sub-reason are unavailable there, and `passkey` is always `nil`. It is `nil` on iOS before 16.6, macOS before 13.5 and visionOS before 1.0 too, while `passkeyRequirement` still reports what the server announced. If your app also targets tvOS or watchOS, wrap the code that calls `confirmSignup(passkey:)` in `#if !os(tvOS) && !os(watchOS)`. The server offers a passkey only on a [custom domain](https://auth0.com/docs/customize/custom-domains), for a connection with passkeys enabled. Your app needs the same setup as for [passkey sign-in](#passkey): the iOS **Device Settings** configured for your Auth0 application, and a deployment target of iOS 16.6+, macOS 13.5+ or visionOS 1.0+ for the code that calls `confirmSignup(passkey:)`.

`SignupPasskeyOffer.options` is a `PasskeyCreationOptions` with the options the server sent, named like the other passkey types: `relyingPartyId` and `relyingPartyName`, `userId` (the user handle), `userName` and `userDisplayName`, `challengeData`, `timeout` (in milliseconds), `publicKeyCredentialParameters` (the key types, each a `type` and a COSE `alg`), and `residentKey` and `userVerification`, each `nil` when the server sends none. Your app builds the platform request from them, as the `registrationRequest()` helper in the sample below does. The platform request has no input for `relyingPartyName`, `publicKeyCredentialParameters`, `residentKey` and `timeout`. System passkeys are always discoverable, and they always use ES256 (`alg` `-7`): offer the passkey only when `publicKeyCredentialParameters` lists it, because the server can't accept a passkey of another key type. The SDK doesn't impose a timeout of its own.

If the offer is malformed, because a required value is missing or has the wrong type, a value isn't one your SDK version recognises, or no key type is usable, `passkey` is `nil` and `.confirmSignup` is still offered, so the user can sign up without a passkey. The SDK logs a warning to the unified log (category `Configuration`) that never contains the challenge or the user. Key types other than `public-key` are skipped.

`SignupPasskeyOffer.requestJson` is the complete options object the server sent, as a JSON string. Use it if your app runs the passkey ceremony with its own WebAuthn code instead of the system request built from `options`. It holds the challenge and the user handle, so don't log it.

Create the passkey only when the user chose to. The system creates it on the device before the server sees it, so if the request then fails with any error, the passkey stays on the device. `confirmSignup(passkey:)` has no `password:`: the server ignores a password sent with a passkey, so a user who wants a password uses `confirmSignup(password:)` instead. Create the passkey from the latest `.confirmSignup` that carries a `passkey`: the server can ignore a passkey it didn't offer in this sign-up.

The SDK checks the registration before it sends it: it needs a credential ID, client data and an attestation object, and they must fit the server's limits once encoded (1364, 1000 and 2000 characters). Otherwise the request fails locally with `.invalidInput` and nothing is sent.

**Remove a leftover passkey.** After a rejected registration, or any other error after the passkey was created, remove that passkey from the device. Then create a new passkey to retry, or finish with a password or, when the connection doesn't require one, without a credential. To remove it, report it to the system as unknown with `ASCredentialDataManager().reportUnknownPublicKeyCredential(relyingPartyIdentifier:credentialID:)`, passing the offer's `relyingPartyId` and the registration's `credentialID`. It needs iOS 26.2, macOS 26.2 or visionOS 26.2. On 26.0 and 26.1 the same method is on `ASCredentialUpdater`, which 26.2 deprecated in favor of `ASCredentialDataManager`. The call is a report: the user's credential manager decides whether to hide or remove the passkey, and it does so in the background, without showing anything. Before 26.0 an app can't remove it, and the user can delete it in the system's Passwords settings.

The sample below leaves every decision to your UI. An offer without ES256 returns `.unsupportedKeyType` before the system UI opens. When the user cancels the system UI, it returns the confirm step to show again, and any other failure of the system UI is rethrown, for your UI to show. When the request fails, it removes the passkey it created first, then returns the confirm step, so the user can create a new passkey or enter a password when the connection requires one.

```swift
// Compile this code only for iOS, macOS and visionOS: wrap it in `#if !os(tvOS) && !os(watchOS)`
// if your app also targets tvOS or watchOS.
import AuthenticationServices

enum PasskeySignUpResult {
    /// The account is created and the user is signed in.
    case signedIn(Credentials)
    /// Show the confirm step from these `nextActions` again: the passkey, a password or, when the connection doesn't
    /// require one, no credential.
    case showConfirmStep([NextAction])
    /// The offer doesn't list ES256, the only key type system passkeys use. Nothing was created or sent: sign up with a
    /// password or, when the connection doesn't require one, without a credential.
    case unsupportedKeyType
}

@MainActor
@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
func signUp(creatingPasskeyFor offer: SignupPasskeyOffer,
            currentActions: [NextAction],
            sheet: PasskeyRegistrationSheet) async throws -> PasskeySignUpResult {
    // System passkeys always use ES256 (alg -7). Without it in the offer, the server can't accept the passkey.
    guard offer.options.publicKeyCredentialParameters.contains(where: { $0.alg == -7 }) else {
        return .unsupportedKeyType
    }
    let registration: ASAuthorizationPlatformPublicKeyCredentialRegistration
    do {
        registration = try await sheet.registration(for: offer.options)
    } catch let error as ASAuthorizationError where error.code == .canceled {
        // The user cancelled. Nothing was sent and the session is still valid: show the same confirm step again.
        return .showConfirmStep(currentActions)
    } catch {
        // The system UI failed for another reason. No passkey was created and nothing was sent, so the session is still
        // valid: rethrow, so your UI can show the error and the same confirm step.
        throw error
    }
    do {
        return .signedIn(try await client.confirmSignup(passkey: registration).start())
    } catch let error as EmbeddedAuthError {
        // The passkey is on the device whatever the error was: remove it before you retry.
        await removeLeftoverPasskey(registration, relyingPartyId: offer.options.relyingPartyId)
        guard case .insufficientAuthorization(.passkeyRegistrationFailed, let nextActions) = error.reason else { throw error }
        // The server rejected the registration. When nextActions has a .confirmSignup with a passkey offer, your UI can
        // create a new passkey from it. It can also sign up with a password or, when none is required, without one.
        return .showConfirmStep(nextActions)
    }
}

/// Asks the system to remove a passkey the server didn't accept.
@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
func removeLeftoverPasskey(_ registration: ASAuthorizationPlatformPublicKeyCredentialRegistration,
                           relyingPartyId: String) async {
    if #available(iOS 26.2, macOS 26.2, visionOS 26.2, *) {
        try? await ASCredentialDataManager().reportUnknownPublicKeyCredential(relyingPartyIdentifier: relyingPartyId,
                                                                              credentialID: registration.credentialID)
    } else if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
        // The same report on 26.0 and 26.1, where it is on ASCredentialUpdater. Version 26.2 deprecated that type.
        try? await ASCredentialUpdater().reportUnknownPublicKeyCredential(relyingPartyIdentifier: relyingPartyId,
                                                                          credentialID: registration.credentialID)
    }
    // Before 26.0 an app can't remove it: the user can delete it in the Passwords settings.
}

@MainActor
@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
final class PasskeyRegistrationSheet: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<ASAuthorizationPlatformPublicKeyCredentialRegistration, Error>?
    private var controller: ASAuthorizationController?

    func registration(for options: PasskeyCreationOptions) async throws -> ASAuthorizationPlatformPublicKeyCredentialRegistration {
        try await withCheckedThrowingContinuation { continuation in
            // Only one ceremony at a time: end a pending one first, so its caller never waits forever.
            if let pending = self.continuation {
                self.continuation = nil
                pending.resume(throwing: CancellationError())
            }
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [options.registrationRequest()])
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
        if let registration = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialRegistration {
            continuation?.resume(returning: registration)
        } else {
            continuation?.resume(throwing: ASAuthorizationError(.failed))
        }
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        guard controller === self.controller else { return }
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        // … return the window of your app …
    }
}

// Your helper, not part of the SDK: builds the platform request from the options the server sent.
@available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
extension PasskeyCreationOptions {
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
```

<details>
  <summary>Using callbacks</summary>

```swift
if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *) {
    // `registration` comes from the ASAuthorizationControllerDelegate.
    client.confirmSignup(passkey: registration).start { result in
        switch result {
        case .success(let credentials):
            // The account is created and the user is signed in
            _ = credentials
        case .failure(let error):
            switch error.reason {
            case .insufficientAuthorization(.passkeyRegistrationFailed, let nextActions):
                // Remove the rejected passkey (see removeLeftoverPasskey above), then show the confirm step from
                // nextActions: create a new passkey if it has a passkey offer, or call confirmSignup(password:) to
                // sign up with a password or, when none is required, without one.
                _ = nextActions
            case .network:
                // The session is kept, but the passkey is on the device and the SDK does not keep the registration:
                // remove the passkey, then create a new one to retry.
                break
            default:
                print("Failed with: \(error)")
            }
        }
    }
}
```
</details>

**What to expect**

| Outcome | What happens |
|---|---|
| Success | `confirmSignup(passkey:)` returns `Credentials`. The SDK clears the session after the token exchange succeeds. |
| The user cancels the system UI | Nothing was sent to Auth0 and the session is still valid. Show the UI again, or call `confirmSignup(password:)` to sign up without a passkey. |
| `.insufficientAuthorization(.passkeyRegistrationFailed, nextActions)` | The server rejected the registration. The SDK adopts the rotated session. Remove the rejected passkey from the device. Create a new passkey to retry only when `nextActions` has a `.confirmSignup` with a `passkey` offer, which carries the options to create it from. Otherwise, or to skip the passkey, call `confirmSignup(password:)` to sign up with a password or, when none is required, without one. |
| `.insufficientAuthorization(.validationError, nextActions)`, `.insufficientAuthorization(.customFieldsMaxSizeExceeded, nextActions)` | An Action rejected the data, or the custom fields are over a limit of the server. The flow stays open on the rotated session and `nextActions` offers `.confirmSignup` again. The passkey is on the device: remove it. Fix the input. Create a new passkey to retry only when `nextActions` has a `.confirmSignup` with a `passkey` offer, which carries the options to create it from, then call `confirmSignup(passkey:customFields:)` again. Otherwise, or to skip the passkey, call `confirmSignup(password:customFields:)`. See [Auth0 Actions](#auth0-actions-custom-errors-and-sign-up-custom-fields). |
| `.invalidInput(message)` | A local check failed, for example the registration has no attestation object or is over the server's limits. Nothing was sent and the session is kept. The message never contains passkey data. The passkey was already created: remove it before you create a new one. |
| `.network` | The request failed before an answer arrived. The session is kept. The passkey is on the device and the SDK doesn't keep the registration: remove the passkey, then create a new one to retry. If the failure hit the final token exchange, the server decides whether it can still complete, so be ready to start over. |
| `.accessDenied`, `.invalidRequest`, `.tooManyAttempts`, `.tooManyLogins`, `.ipBlocked`, `.unknown` | The flow has ended. Start over with `authorize()`. A passkey created before it ended stays on the device: remove it. |

`confirmSignup(passkey:)` needs an active session and fails locally with `.noActiveSession` otherwise, like the other steps. To send custom fields for the tenant's pre-user-registration Action with the passkey, call `confirmSignup(passkey:customFields:)`, see [Auth0 Actions](#auth0-actions-custom-errors-and-sign-up-custom-fields).

#### Auth0 Actions: custom errors and sign-up custom fields

An Auth0 Action can deny a login or a sign-up, or reject it with a message for the user. The SDK exposes what the Action set on `EmbeddedAuthError`:

- `customErrorMessage`: the message the Action set, or `nil`.
- `customErrorCode`: the error code the Action set, or `nil`.

Either can be absent. A post-login deny never sends a code, while a post-login validation error and a sign-up deny or validation error can. The server leaves out an empty value. The message holds at most 1000 characters and the code at most 100. Both are text written by the tenant: show the message to the user as plain text, and don't log the message, the code or the custom field values. The SDK redacts them in its own logs, and they are not part of `debugDescription`.

##### After login (post-login Action)

- `api.access.deny` ends the flow with `.accessDenied` and the `error_description` `denied`.
- `api.validation.error` ends the flow with `.accessDenied` and the `error_description` `validation_error`.

Both are terminal: start a new flow with `authorize()`. The Action's message is on the error of the step that finishes the flow, for example `verifyPassword(_:)` or `verifyOtp(_:type:)`.

```swift
do {
    let credentials = try await client.verifyPassword(password).start()
    _ = credentials
} catch let error as EmbeddedAuthError {
    switch error.reason {
    case .accessDenied:
        // The flow has ended: show the Action's message and start over with authorize().
        let message = error.customErrorMessage ?? "Access was denied."
        _ = message
    default:
        // The other cases, as in "Error handling during the flow".
        break
    }
}
```

<details>
  <summary>Using callbacks</summary>

```swift
client.verifyPassword(password).start { result in
    switch result {
    case .success(let credentials):
        _ = credentials
    case .failure(let error):
        if case .accessDenied = error.reason {
            // The flow has ended: show the Action's message and start over with authorize().
            let message = error.customErrorMessage ?? "Access was denied."
            _ = message
        }
    }
}
```
</details>

##### At sign-up (pre-user-registration Action)

- `api.validation.error` makes `confirmSignup` fail with `.insufficientAuthorization(.validationError, nextActions)`. The flow stays open and `nextActions` offers `.confirmSignup` again: show `customErrorMessage`, let the user fix the input and call `confirmSignup` again.
- `api.access.deny` ends the flow with `.accessDenied` and the `error_description` `denied`. Show `customErrorMessage` and start a new flow with `authorize()`.

The `error_description` `validation_error` comes with two different errors: it ends the flow after login (`.accessDenied`) and keeps it open at sign-up (`.insufficientAuthorization(.validationError, nextActions)`). Branch on `error.reason`, not on the description alone.

```swift
do {
    let credentials = try await client.confirmSignup(password: password, customFields: customFields).start()
    _ = credentials
} catch let error as EmbeddedAuthError {
    switch error.reason {
    case .insufficientAuthorization(.validationError, _):
        // The Action rejected the data and the flow is still live: show the message, let the user fix the input
        // and call confirmSignup again.
        let message = error.customErrorMessage ?? "The details weren't accepted."
        _ = message
    case .insufficientAuthorization(.customFieldsMaxSizeExceeded, _):
        // The custom fields are over a limit of the server and the flow is still live: call confirmSignup again with
        // fewer or shorter fields.
        break
    case .insufficientAuthorization(.passwordLeaked, _):
        // The password appears in a data breach and the flow is still live: ask for another one and call confirmSignup
        // again.
        break
    case .accessDenied:
        // The Action denied the sign-up and the flow has ended: show the message and start over with authorize().
        let message = error.customErrorMessage ?? "The sign-up was denied."
        _ = message
    default:
        // The other cases, as in "Sign up with a password".
        break
    }
}
```

<details>
  <summary>Using callbacks</summary>

```swift
client.confirmSignup(password: password, customFields: customFields).start { result in
    switch result {
    case .success(let credentials):
        // The account is created and the user is signed in
        _ = credentials
    case .failure(let error):
        switch error.reason {
        case .insufficientAuthorization(.validationError, _):
            // Show error.customErrorMessage, let the user fix the input and call confirmSignup again
            break
        case .insufficientAuthorization(.customFieldsMaxSizeExceeded, _):
            // The custom fields are over a limit of the server: call confirmSignup again with fewer or shorter fields
            break
        case .insufficientAuthorization(.passwordLeaked, _):
            // The password appears in a data breach: ask for another one and call confirmSignup again
            break
        case .accessDenied:
            // Show error.customErrorMessage. The flow has ended: start over with authorize()
            break
        default:
            print("Failed with: \(error)")
        }
    }
}
```
</details>

##### Custom fields

Both `confirmSignup` steps take `customFields`, a dictionary of strings that the tenant's pre-user-registration Action reads as `event.request.body`. The SDK sends it as `custom_fields` and leaves it out when it is empty. Only an empty dictionary sends nothing: a field with an empty value is sent as it is, and the Action reads an empty string. Drop the blank values first, as the demo app does. The SDK doesn't check the fields: the server does. `confirmSignup(password:)` and `confirmSignup(passkey:)` send none.

```swift
// What the user typed, without the blank values, so none is sent as an empty string:
let customFields = ["ulp_name": name, "ulp_plan": plan]
    .mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    .filter { !$0.value.isEmpty }

// With a password, or with nil when the connection doesn't collect one:
let credentials = try await client.confirmSignup(password: password, customFields: customFields).start()
_ = credentials
```

With a passkey instead, where passkeys are supported, send the same `customFields` with `confirmSignup(passkey:customFields:)`. The two are alternatives: once one of them returns `Credentials` the SDK clears the session, so calling the other one after that fails with `.noActiveSession`. Call only the one the user chose.

```swift
#if !os(tvOS) && !os(watchOS)
if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *) {
    let credentials = try await client.confirmSignup(passkey: registration, customFields: customFields).start()
    _ = credentials
}
#endif
```

<details>
  <summary>Using callbacks</summary>

```swift
client.confirmSignup(password: password, customFields: customFields).start { result in
    switch result {
    case .success(let credentials):
        // The account is created and the user is signed in
        _ = credentials
    case .failure(let error):
        // Branch on error.reason as above
        print("Failed with: \(error)")
    }
}
```
</details>

Limits the server enforces:

- At most 100 fields, and 1000 UTF-16 code units per value.
- A limit on the total size. Going over a size limit fails with `.insufficientAuthorization(.customFieldsMaxSizeExceeded, nextActions)`. The flow stays open, so call `confirmSignup` again with fewer or shorter fields.
- A key with control, line-separator or bidirectional characters, or a value with the null character, ends the flow with `.invalidRequest`. Start a new flow with `authorize()`.

A password that appears in a data breach also keeps the flow open at sign-up in some cases, see [Sign up with a password](#sign-up-with-a-password). The SDK keeps nothing between calls: like the password, pass the custom fields again with every retry, for example after `.network` or `.validationError`. Don't put credentials in custom fields.

#### MFA flows

After the primary factor succeeds the server may require a second factor. The `nextActions` in the continuation will include the user's eligible MFA factors. Handle them just like any other continuation step: an email or phone code as in [Email code](#email-code) and [Phone code](#phone-code), an authenticator app code as in [Authenticator app code](#authenticator-app-code).

**Push notification (polling)**

When `nextActions` has `.challengePush(index:name:)`, call `challengePush(index:)` with its `index` unchanged. The server sends the push to the device named `name` and the request continues with `.verifyOob(pollInMs:uri:)`, where `uri` is `nil`. Then poll `verifyOob()`: it returns `Credentials` once the user approves, continues with `.authorizationPending` while they haven't, and ends with `.authorizationRejected` if they deny it or `.challengeExpired` if it times out.

```swift
func pollForPushApproval(pollInMs: Int) async throws -> Credentials {
    var intervalMs = pollInMs
    while true {
        // Wait before every poll, including the first: polling sooner than poll_in_ms is answered with slow_down.
        try await Task.sleep(nanoseconds: UInt64(intervalMs) * 1_000_000)
        do {
            return try await client.verifyOob().start()
        } catch let error as EmbeddedAuthError {
            switch error.reason {
            case .insufficientAuthorization(.authorizationPending, let next),
                 .insufficientAuthorization(.slowDown, let next):
                // Not approved yet, or polled too early. Use the interval from the latest
                // response — after slow_down it is longer than before.
                intervalMs = next.compactMap {
                    if case .verifyOob(let ms, _) = $0 { return ms } else { return nil }
                }.first ?? intervalMs
            default:
                throw error
            }
        }
    }
}
```

**Recovery code (with rotation)**

When `nextActions` has `.verifyRecoveryCode`, call `verifyRecoveryCode(_:)`. The server accepts the code, rotates it, and the request continues with `.confirmRecoveryCode(newCode:)`. Show `newCode` to the user and call `confirmRecoveryCode()` after they have recorded it: it returns `Credentials`. The old code no longer works.

```swift
// Step 1: submit the current recovery code
do {
    try await client.verifyRecoveryCode(currentCode).start()
} catch let error as EmbeddedAuthError {
    if case .insufficientAuthorization(_, let next) = error.reason,
       case .confirmRecoveryCode(let newCode) = next.first {
        // Step 2: show newCode to the user so they record it
        showNewRecoveryCode(newCode)
        // Step 3: confirm and receive credentials
        let credentials = try await client.confirmRecoveryCode().start()
    }
}
```

#### MFA enrollment

Some tenants require every user to sign in with a second factor, such as an authenticator app or a text message code. A user who signs in without one, for example right after signing up, has to set one up before the sign-in can finish. The flow lets them do it inside the app:

1. **The user signs in as usual.** If they still need a second factor, the continuation doesn't finish the sign-in. Its `nextActions` list the factors the user can set up, for example `.enrollPush`, `.enrollTotp` and `.enrollPhone`. The server offers only the factors the tenant enables and `capabilities` advertises.
2. **Start the setup.** Call the function of the factor the user picked. The other entries stay in `nextActions`, so the user can change their mind.
3. **Prove the factor works.** If that is the last step, the confirming call returns `Credentials`.
4. **Recovery code.** If the tenant enforces recovery codes, the server asks for one before it finishes: `.enrollRecoveryCode` is offered after the first factor is confirmed. Call `enrollRecoveryCode()`, show the code so the user can record it, then call `confirmRecoveryCode()`. This step can't be skipped.

| Factor | Start | Show | Confirm |
|---|---|---|---|
| Authenticator app | `enrollTotp()` | `.confirmTotp(totp:)`: `totp.uri` as a QR code, or `totp.secret` for manual entry, and `totp.issuer` and `totp.accountName` to label the screen | `confirmTotp(_:)` |
| Phone | `enrollPhone(_:deliveryMethod:)`: the server sends a code | `.verifyOTP`, with the masked number | `verifyOtp(_:type:)` with `.oob` |
| Push | `enrollPush()` | `.verifyOob(pollInMs:uri:)`: `uri` as a QR code for the push app, and the name and the store links of the app from `.enrollPush(appleAppLink:googleAppLink:appName:)` | `verifyOob()`, polled every `pollInMs` |
| Recovery code | `enrollRecoveryCode()` | `.confirmRecoveryCode(newCode:)` | `confirmRecoveryCode()` |

```swift
/// Sets up the second factor the user picks from `actions`, and returns the credentials once the sign-in finishes.
func enrollSecondFactor(_ actions: [NextAction]) async throws -> Credentials {
    // Choose by type, as everywhere else. A step that finishes a setup the user already started comes first, so
    // the other factors the server still lists don't pull them away from it. Otherwise take the first factor.
    let inProgress = actions.first {
        switch $0 {
        case .confirmTotp, .verifyOTP, .verifyOob, .confirmRecoveryCode: return true
        default: return false
        }
    }
    guard let action = inProgress ?? actions.first else {
        throw EmbeddedAuthError(info: ["error": "no_next_steps"], statusCode: 0)
    }
    switch action {
    case .enrollTotp:
        let next = try await nextActions { try await client.enrollTotp().start() }
        return try await enrollSecondFactor(next)

    case .confirmTotp:
        // Show the uri of its TotpUri as a QR code, and its secret (when it isn't nil) for manual entry. Label the screen
        // with its issuer and accountName (when they aren't nil), so the user knows what they are setting up.
        let code = // … collect the code the authenticator app shows, with the digits 0 to 9 only …
        return try await confirmingEnrollment { try await client.confirmTotp(code).start() }

    case .enrollPhone(let deliveryMethods):
        // Only send a delivery method the server offered. Without one, use another entry.
        guard let method = deliveryMethods.first else {
            return try await enrollSecondFactor(actions.filter { if case .enrollPhone = $0 { return false } else { return true } })
        }
        let phone = // … collect the phone number, in international format …
        do {
            try await client.enrollPhone(phone, deliveryMethod: method).start()
        } catch let error as EmbeddedAuthError {
            guard case .insufficientAuthorization(let reason, let next) = error.reason else { throw error }
            switch reason {
            case .invalidPhone:
                // The server rejected the number: ask for another one, not for another factor.
                return try await enrollSecondFactor(next.filter { if case .enrollPhone = $0 { return true } else { return false } })
            case .tooManyRequests:
                // The limit of messages was reached: tell the user to wait, then call enrollPhone again.
                throw error
            default:
                // The code was sent: next has the code step.
                return try await enrollSecondFactor(next)
            }
        }
        throw EmbeddedAuthError(info: ["error": "unexpected_success"], statusCode: 0)

    case .verifyOTP(let channel, _):
        // The code the server sent to the phone. Show the masked number (the identifier of this entry) it went to.
        let code = // … collect the code, with the digits 0 to 9 only …
        return try await confirmingEnrollment {
            try await client.verifyOtp(code, type: channel == .totp ? .totp : .oob).start()
        }

    case .enrollPush:
        // The push app is usually on another device. Tell the user which app to install (its appName, when it isn't nil),
        // with the store link for that device, or both (its appleAppLink and googleAppLink, when they aren't nil).
        let next = try await nextActions { try await client.enrollPush().start() }
        return try await enrollSecondFactor(next)

    case .verifyOob(let pollInMs, _):
        // While a push is being enrolled, its uri is set: show it as a QR code for the push app to scan.
        return try await confirmingEnrollment { try await pollForPushApproval(pollInMs: pollInMs) }

    case .enrollRecoveryCode:
        let next = try await nextActions { try await client.enrollRecoveryCode().start() }
        return try await enrollSecondFactor(next)

    case .confirmRecoveryCode:
        // Show its newCode and wait until the user says they have recorded it.
        return try await client.confirmRecoveryCode().start()

    default:
        return try await handleNextActions(actions)
    }
}

/// Runs the step that confirms a factor. It returns `Credentials`, or the server answers with more to do: the
/// recovery code, or the same confirmation again after a wrong code.
func confirmingEnrollment(_ step: () async throws -> Credentials) async throws -> Credentials {
    do {
        return try await step()
    } catch let error as EmbeddedAuthError {
        guard case .insufficientAuthorization(_, let next) = error.reason else { throw error }
        // After a wrong code the reason is .invalidCode and the same confirmation is offered again: tell the user the
        // code was wrong here, for example "Wrong code, try again", before the step is shown once more. After an expired
        // push QR code it is .enrollmentExpired and the enroll actions are offered again: tell the user it expired.
        return try await enrollSecondFactor(next)
    }
}
```

> [!NOTE]
> - The `secret`, `issuer` and `accountName` of the `TotpUri` in `.confirmTotp(totp:)` are read from its `uri`, so each is `nil` when the `uri` doesn't carry it. The `issuer` is the `issuer` item of the `uri`, or else the part of its label before the first `:`. The `accountName` is the part of the label after the first `:`, or the whole label when it has no `:`. Both are decoded and trimmed, for display.
> - `.enrollPush(appleAppLink:googleAppLink:appName:)` has the store links and the name of the push app (Auth0 Guardian, or the custom app the tenant configured), so the screen can tell the user which app to install. Each can be `nil`, and the name is text the tenant sets: show it as plain text.
> - `.verifyOob(pollInMs:uri:)` has a `uri` only while a push is being enrolled, on every poll answer. A push challenge never has one. Polling works as for a challenge: wait `pollInMs` between calls, and stop on `Credentials`, a new `nextActions` or a terminal error.
> - The TOTP `uri` and `secret`, the push `uri` and the recovery `newCode` are secrets, and the TOTP `accountName` is usually the user's email address. The SDK redacts them from its request and response logs, and a `NextAction`, or an error reason that holds one, prints without them with `print`, string interpolation or `debugPrint`, as does a `TotpUri` on its own. `dump(_:)` and the debugger still show the stored values, and so does the error's `info`, which holds the raw response. Don't log those yourself, and don't keep the secrets longer than the screen that shows them.
> - A wrong code fails with `.insufficientAuthorization(.invalidCode, nextActions)` and the confirming step is offered again. A rejected phone number fails with `.invalidPhone`, and reaching the limit of messages with `.tooManyRequests`. The SDK checks nothing locally: the server decides whether a code, a number or a delivery method is valid.
> - Pass the digits 0 to 9 only. A code with a space, a letter or a digit of another script, an empty code or an empty phone number is a malformed request, which comes back as `.invalidRequest` and ends the flow. Strip the spaces some authenticator apps show in a code, and disable the submit button while a field is empty.
> - The five enrollment capabilities are in `EmbeddedCapability.all`. To offer only some factors, pass the capabilities without the others to `authorize(connection:capabilities:scope:audience:)`, for example `EmbeddedCapability.all.filter { $0 != .enrollPhone && $0 != .enrollPush }` to offer only the authenticator app. A user who has to enroll but has no factor on offer fails with `.noEligibleFactors`, and a user who has reached the limit of factors with `.tooManyAuthenticators`: start over with `authorize()`.
> - A push QR code that expired, or an enrollment that was replaced or no longer exists, fails the poll of `verifyOob()` with `.insufficientAuthorization(.enrollmentExpired, nextActions)`, and `nextActions` offers the enroll actions again. This is not `.challengeExpired`, which ends the flow for a push challenge. Tell the user the QR code expired, and call `enrollPush()` for a new one.
> - If a step fails with `.network`, the session is kept and the same step can be called again.

#### Error handling during the flow

```swift
do {
    let credentials = try await client.verifyOtp(otp, type: .oob).start()
    // Use credentials
} catch let error as EmbeddedAuthError {
    switch error.reason {
    case .insufficientAuthorization(_, let nextActions):
        // Flow is still live — present the next action's UI.
        _ = nextActions
    case .challengeExpired:
        // The push challenge expired or was not found — the flow has ended, start over with authorize().
        break
    case .tooManyWrongOtpAttempts:
        // Too many wrong attempts — start over with authorize().
        break
    case .tooManyResendAttempts:
        // Too many codes were sent to this identifier — the flow has ended. Ask the user to wait, then start over with
        // authorize().
        break
    case .authorizationRejected:
        // Push notification was denied — start over with authorize().
        break
    case .noEligibleFactors:
        // A second factor is required but the user has none the app can use, and none to enroll — fall back to a
        // redirect-based flow.
        break
    case .tooManyAuthenticators:
        // The user is at the limit of second factors, so a new one can't be enrolled — start over with authorize()
        // and have them sign in with a factor they already have.
        break
    case .consentRequired:
        // Consent can't be collected in the embedded flow — sign in with a redirect-based flow such as Universal Login.
        break
    case .noNextSteps:
        // No further action is available — check the capabilities passed to authorize(), then start over.
        break
    case .passwordLeaked:
        // The password appears in a data breach (at login or sign-up) — the flow has ended: start over with authorize()
        // and ask the user to choose a different password.
        break
    case .accessDenied:
        // Other terminal denial — start over with authorize(). When an Auth0 Action denied the request, its message
        // is in error.customErrorMessage.
        break
    case .invalidInput(let message):
        // A local check failed — nothing was sent and the session is kept. Fix the input and try the same step again.
        _ = message
        break
    case .tooManyAttempts, .tooManyLogins, .ipBlocked:
        // Rate-limited by attack protection — the flow has ended. Ask the user to try again later, then start over with authorize().
        break
    case .sessionExpired:
        // The grant expired — start over with authorize().
        break
    case .network:
        // Transient failure — retry the same step.
        break
    default:
        print("Failed with: \(error)")
    }
}
```

##### Retryable errors

`.insufficientAuthorization` carries a sub-reason that says why the server still needs input. All of them keep the flow live: the SDK switches to the rotated session, so the user can retry the step in `nextActions` without restarting.

| Server `error_description` | Sub-reason | When it is returned | What to do |
|---|---|---|---|
| `invalid_identifier_or_code` | `.invalidIdentifierOrCode` | The identifier or one-time code was rejected on the primary path. It is ambiguous on purpose, so a wrong code and an unknown user look the same. | Show a generic "incorrect code" message and let the user retry. |
| `invalid_code` | `.invalidCode` | A one-time code or recovery code was wrong for a user the server has already identified. | Let the user re-enter the code. |
| `authorization_pending` | `.authorizationPending` | The push notification has not been approved yet. | Wait for the `pollInMs` from `.verifyOob(pollInMs:uri:)`, then call `verifyOob()` again. |
| `invalid_identifier_or_password` | `.invalidIdentifierOrPassword` | The identifier (email, phone or username) or the password was rejected. It is ambiguous on purpose, so a wrong password and an unknown user look the same. | Show a generic "incorrect username or password" message and present `nextActions` again; it holds `.verifyPassword`. |
| `invalid_passkey` | `.invalidPasskey` | The passkey assertion could not be verified. The server doesn't say why. | Show the passkey UI again with the **new** options in `nextActions`, or offer another entry. The server may not offer the passkey again. |
| `passkey_registration_failed` | `.passkeyRegistrationFailed` | The passkey registration of a sign-up was rejected. | Remove the rejected passkey from the device. When `nextActions` has a `.confirmSignup` with a `passkey` offer, create a new passkey from its options and call `confirmSignup(passkey:)`. Otherwise, or to skip the passkey, call `confirmSignup(password:)` to sign up without one. See [Sign up with a passkey](#sign-up-with-a-passkey). |
| `slow_down` | `.slowDown` | `verifyOob()` was called before `pollInMs` elapsed. | Wait longer than before, then poll again. |
| `password_required` | `.passwordRequired` | `confirmSignup` was called without a password, but the connection requires one. | Ask for a password and call `confirmSignup(password:)` again. |
| `password_not_accepted` | `.passwordNotAccepted` | `confirmSignup(password:)` was called with a password, but the connection does not collect one. | Call `confirmSignup(password: nil)` without a password. |
| `invalid_password` | `.invalidPassword` | The password does not meet the connection's password policy. | Show the hints again, ask for another password and call `confirmSignup(password:)` again. |
| `invalid_phone` | `.invalidPhone` | The phone number passed to `enrollPhone(_:deliveryMethod:)` was rejected. | Ask for another number and call `enrollPhone(_:deliveryMethod:)` again. |
| `too_many_requests` | `.tooManyRequests` | The user or the tenant reached the limit of messages the server sends to enroll a phone. | Ask the user to wait before calling `enrollPhone(_:deliveryMethod:)` again. |
| `enrollment_expired` | `.enrollmentExpired` | While a push is being enrolled, the QR code expired, or the enrollment was replaced or no longer exists. | Tell the user, and call `enrollPush()` for a new QR code: `nextActions` offers the enroll actions again. |
| `validation_error` | `.validationError` | A pre-user-registration Action rejected the data sent with `confirmSignup`. | Show `error.customErrorMessage`, let the user fix the input and call `confirmSignup` again. See [Auth0 Actions](#auth0-actions-custom-errors-and-sign-up-custom-fields). |
| `custom_fields_max_size_exceeded` | `.customFieldsMaxSizeExceeded` | The custom fields sent with `confirmSignup` are over a limit of the server. | Call `confirmSignup` again with fewer or shorter fields. |
| `password_leaked` | `.passwordLeaked` | The password sent with `confirmSignup(password:)` appears in a data breach. | Ask for another password and call `confirmSignup(password:)` again. The server can also end the flow with the top-level `.passwordLeaked`, see [Sign up with a password](#sign-up-with-a-password). |

```swift
guard case .insufficientAuthorization(let subReason, let nextActions) = error.reason else {
    throw error
}
switch subReason {
case .invalidIdentifierOrCode, .invalidCode, .invalidIdentifierOrPassword:
    // The user entered something wrong — show an error and present nextActions again.
    break
#if !os(tvOS) && !os(watchOS)
case .invalidPasskey:
    // The passkey couldn't be verified — run the passkey UI again with the new options in nextActions, or offer
    // another entry. Never reuse the previous assertion or options.
    break
case .passkeyRegistrationFailed:
    // Only returned by confirmSignup(passkey:) — see "Sign up with a passkey".
    break
#endif
case .authorizationPending, .slowDown:
    // Only returned while polling verifyOob() — see "Push notification (polling)".
    break
case .passwordRequired, .passwordNotAccepted, .invalidPassword, .passwordLeaked:
    // Only returned by confirmSignup(password:) — see "Sign up with a password".
    break
case .invalidPhone, .tooManyRequests:
    // Only returned by enrollPhone(_:deliveryMethod:) — see "MFA enrollment".
    break
case .enrollmentExpired:
    // Only returned while polling verifyOob() for a push enrollment — see "MFA enrollment".
    break
case .validationError, .customFieldsMaxSizeExceeded:
    // Only returned by confirmSignup — see "Auth0 Actions".
    break
case .none:
    // A plain continuation — present nextActions.first.
    break
}
```

[Go up ⤴](../EXAMPLES.md#examples)
