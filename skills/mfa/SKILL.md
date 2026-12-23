---
name: mfa
description: Use when adding MFA to an iOS or macOS app built with Auth0.swift — detecting mfa_required, enrolling, challenging, and verifying factors through the MFA client.
metadata:
  library_version: 3.3.1
---

# Auth0.swift — MFA

**Minimum version:** 3.0.2. `MFAClient` landed in 2.17.0, but before 3.0.1 `getAuthenticators` fails if any authenticator lacks `type`, and before 3.0.2 `mfaRequiredErrorPayload` is `nil` when `mfa_requirements` is absent; no 2.x release has either fix. The legacy `AuthenticationClient` MFA methods were removed in 3.0.0, so on 3.x this is the only MFA API.

API-driven MFA. `Auth0`, `MFAClient`, and all MFA types ship in the single `Auth0` module (`import Auth0`).

## Flow

`login` fails with `AuthenticationError`; check `isMultifactorRequired` and read `mfaRequiredErrorPayload`:

```swift
Auth0.authentication()
    .login(usernameOrEmail: email, password: password,
           realmOrConnection: "Username-Password-Authentication",
           audience: "https://api.example.com", scope: "openid profile email")
    .start { result in
        guard case .failure(let error) = result, error.isMultifactorRequired,
              let payload = error.mfaRequiredErrorPayload else { return }
        let mfaToken = payload.mfaToken
        // payload.mfaRequirements.enroll / .challenge: [MFAFactor]? (optional), each with .type
    }
```

`Auth0.mfa()` (or `Auth0.mfa(session:)`) returns an `MFAClient`. Calls return a `Requestable`: finish with `.start { result in }`, `try await .start()`, or the Combine publisher from `.start()`.

```swift
.getAuthenticators(mfaToken: String, factorsAllowed: [String])  // [Authenticator]: .id, .type, .authenticatorType, .active, .oobChannel?, .name?
// factorsAllowed: payload.mfaRequirements.challenge?.map(\.type) ?? []. Matched exactly against Authenticator.type
// ("otp", "phone", "email", "push-notification", "recovery-code"), not authenticatorType; [] fails locally with invalid_request.
// Don't copy the DocC ["otp", "oob"]: no type is "oob", so it drops the OOB authenticators.
.enroll(mfaToken: String)                       // OTP -> .secret, .barcodeUri, .recoveryCodes?; push has the same signature (see Gotchas)
.enroll(mfaToken: String, phoneNumber: String)  // SMS only (sends oob_channels ["sms"]); the SDK can't enroll voice
.enroll(mfaToken: String, email: String)        // email
.challenge(with authenticatorId: String, mfaToken: String)  // MFAChallenge: .challengeType, .oobCode, .bindingMethod?
.verify(otp: String, mfaToken: String)                      // -> Credentials
.verify(oobCode: String, bindingCode: String?, mfaToken: String)  // oobCode: .oobCode from the challenge/enrollment; bindingCode: the code the user got by SMS/email, nil for push
.verify(recoveryCode: String, mfaToken: String)
```

## Gotchas

- `challenge(with:mfaToken:)` always requests an out-of-band challenge (it sends `challenge_type: oob`), so challenge only an enrolled SMS, voice, email or push factor before `verify`; the challenge delivers the code. Verify an enrolled `otp` factor directly with `verify(otp:mfaToken:)` (Auth0 lets OTP skip the challenge). A just-enrolled factor verifies with its enrollment response.
- `enroll(mfaToken:)` exists twice (OTP and push), differing only in return type, so an unannotated call fails with `ambiguous use of 'enroll(mfaToken:)'`. Annotate the result: `let request: any Requestable<OTPMFAEnrollmentChallenge, MfaEnrollmentError> = Auth0.mfa().enroll(mfaToken: token)` (push: `PushMFAEnrollmentChallenge`, error type unchanged). The unannotated samples in the README and `examples/mfa-api.md` hit this.
- Don't copy the SDK DocC `verify(oobCode: "123456", bindingCode: nil, …)`: the code the user types goes in `bindingCode`.
- In 3.x `verify(…)` doesn't validate the ID token; chain `.validateClaims()` before `.start()` (Web Auth always validates).
- Show recovery codes to the user: `.recoveryCodes` on the first enrollment response, and `Credentials.recoveryCode` (a new code) after `verify(recoveryCode:)`.
- Errors (`.code`, `.statusCode`, `.isNetworkError`, `.isRetryable`): `MfaListAuthenticatorsError`, `MfaEnrollmentError`, `MfaChallengeError`, `MFAVerifyError`; at login, `isMultifactorRequired`, `isMultifactorEnrollRequired`, `isMultifactorCodeInvalid`, `isMultifactorTokenInvalid`.

Tenant MFA setup, the step-up protocol values (`acr_values`, `max_age=0`), `amr` claim values, and MFA error codes are SDK-independent and not covered here.
