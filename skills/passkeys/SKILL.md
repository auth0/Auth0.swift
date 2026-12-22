---
name: passkeys
description: Use when adding passkey sign-up/sign-in or passkey enrollment to an iOS or macOS app built with Auth0.swift — signup, login, and adding a passkey to a signed-in account.
metadata:
  library_version: 3.3.1
---

# Auth0.swift — Passkeys

**Minimum version:** 2.13.0 (signup/login since 2.12.0; enrollment and `Auth0.myAccount(token:)` since 2.13.0). Passkey methods require iOS 16.6 / macOS 13.5 / visionOS 1.0 and exist only on iOS/macOS/visionOS (not tvOS/watchOS): guard app code with `#if os(iOS) || os(macOS) || os(visionOS)` and `if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *)` when the deployment target is lower.

Native apps use the SDK's passkey API: Auth0 challenge, then Apple's `AuthenticationServices` ceremony, then Auth0 `login(passkey:challenge:)` with the credential. Every call returns a request; finish it with `.start()`.

## Flows

```swift
import Auth0
import AuthenticationServices

// Signup (login: passkeyLoginChallenge(connection:) + createCredentialAssertionRequest(challenge:))
let challenge = try await Auth0.authentication()
    .passkeySignupChallenge(email: email, connection: "Username-Password-Authentication")
    .start()
let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: challenge.relyingPartyId)
    .createCredentialRegistrationRequest(challenge: challenge.challengeData,
                                         name: challenge.userName,
                                         userID: challenge.userId)
// Run `request` with an ASAuthorizationController. Its delegate receives an
// ASAuthorizationPlatformPublicKeyCredentialRegistration (login: ...Assertion), here `registration`.
let credentials = try await Auth0.authentication()
    .login(passkey: registration, challenge: challenge, connection: "Username-Password-Authentication",
           scope: "openid profile email offline_access")
    .start()

// Enrollment (signed-in user)
let apiCredentials = try await credentialsManager.apiCredentials(
    forAudience: "https://YOUR_CUSTOM_DOMAIN/me/", scope: "create:me:authentication_methods")
let methods = Auth0.myAccount(token: apiCredentials.accessToken).authenticationMethods
let enrollment = try await methods.passkeyEnrollmentChallenge().start()
// Same registration request as above, built from enrollment.relyingPartyId / challengeData / userName / userId
let method = try await methods.enroll(passkey: registration, challenge: enrollment).start()
```

## Gotchas

- There is no `signup(passkey:)`. Finish signup with `login(passkey:challenge:)` using the signup challenge.
- Add the Associated Domains entitlement `webcredentials:<custom domain>` to the app; without it the OS refuses the ceremony. If the repo has no Xcode project or entitlements file to add it to, say so in the README or a code comment.
- Enrollment needs a stored refresh token: store the login credentials with `credentialsManager.store(credentials:)` (it `throws` in 3.x). Keep `offline_access` in the passkey login scope: the 3.x default includes it, but 2.x defaults to `openid profile email` (no refresh token), which is why the example passes `scope` explicitly.
- `Auth0.myAccount(token:)` calls the `Domain` from `Auth0.plist`. Use the same domain as the `https://<domain>/me/` audience: the custom domain (native passkeys need it), or pass `domain:`.
- In 3.x `login(passkey:…)` doesn't validate the ID token; chain `.validateClaims()` before `.start()` (Web Auth always validates).
- With identifier verification on the connection (3.2.0+), a signup challenge has `verificationRequired`. Pass the codes as `verification: [.email: code]` to `login(passkey:challenge:…)`.

Tenant passkey setup (custom domain, passkey grant, connection settings, device settings), the shared protocol and the My Account enrollment prerequisites are SDK-independent and not covered here.
