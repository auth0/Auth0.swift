## My Account API (iOS / macOS / tvOS / watchOS / visionOS)

**See all the available features in the [API documentation ↗](https://auth0.github.io/Auth0.swift/documentation/auth0/myaccount)**

- [Enroll a new passkey](#enroll-a-new-passkey)
- [Enroll a new email](#enroll-a-new-email-authentication-method)
- [Enroll a new phone](#enroll-a-new-phone-authentication-method)
- [Enroll a new totp](#enroll-a-new-totp-authentication-method)
- [Enroll a new push notification](#enroll-a-new-push-notification-authentication-method)
- [Enroll a new recovery code](#enroll-a-new-recovery-code-authentication-method)
- [Enroll a new password](#enroll-a-new-password-authentication-method)
- [Get all factors](#get-all-factors)
- [Get all authentication methods](#get-all-authentication-methods)
- [Get an authentication method by id](#get-an-authentication-method-by-id)
- [Delete an authentication method](#delete-an-authentication-method)
- [Get the user profile \[Beta\]](#get-the-user-profile-beta)
- [Update the user profile \[Beta\]](#update-the-user-profile-beta)
- [Consent signing key on this device \[Limited Early Access\]](#consent-signing-key-on-this-device-limited-early-access)
- [Consent signing keys \[Limited Early Access\]](#consent-signing-keys-limited-early-access)
- [Consents \[Limited Early Access\]](#consents-limited-early-access)
- [My Account API client errors](#my-account-api-client-errors)

Use the Auth0 My Account API to manage the current user's account.

To call the My Account API, you need an access token issued specifically for this API, including any required scopes for the operations you want to perform. See [API credentials](credentials-manager.md#api-credentials) to learn how to obtain one.

### Enroll a new passkey

**Scopes required:** `create:me:authentication_methods`

Enrolling a new passkey is a three-step process. First, you request an enrollment challenge from Auth0. Then, you pass that challenge to Apple's [`AuthenticationServices`](https://developer.apple.com/documentation/authenticationservices) APIs to create a new passkey credential. Finally, you use the created passkey credential and the original challenge to enroll the passkey with Auth0.

#### Prerequisites

- A custom domain configured for your Auth0 tenant.
- The **Passkeys** grant to be enabled for your Auth0 application.
- The iOS **Device Settings** configured for your Auth0 application.

Check [our documentation](https://auth0.com/docs/native-passkeys-for-mobile-applications#before-you-begin) for more information.

#### 1. Request an enrollment challenge

You can specify an optional user identity identifier and/or a database connection name to help Auth0 find the user. The user identity identifier will be needed if the user logged in with a [linked account](https://auth0.com/docs/manage-users/user-accounts/user-account-linking).

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .passkeyEnrollmentChallenge()
    .start { result in
        switch result {
        case .success(let enrollmentChallenge):
            print("Obtained enrollment challenge: \(enrollmentChallenge)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let enrollmentChallenge = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .passkeyEnrollmentChallenge()
        .start()
    print("Obtained enrollment challenge: \(enrollmentChallenge)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .passkeyEnrollmentChallenge()
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { enrollmentChallenge in
        print("Obtained enrollment challenge: \(enrollmentChallenge)")
    })
    .store(in: &cancellables)
```
</details>

#### 2. Create a new passkey credential

Use the enrollment challenge with [`ASAuthorizationPlatformPublicKeyCredentialProvider`](https://developer.apple.com/documentation/authenticationservices/asauthorizationplatformpublickeycredentialprovider) from the `AuthenticationServices` framework to generate a new passkey credential. Check out [Supporting passkeys](https://developer.apple.com/documentation/authenticationservices/supporting-passkeys#Register-a-new-account-on-a-service) to learn more.

```swift
let credentialProvider = ASAuthorizationPlatformPublicKeyCredentialProvider(
    relyingPartyIdentifier: enrollmentChallenge.relyingPartyId
)

let request = credentialProvider.createCredentialRegistrationRequest(
    challenge: enrollmentChallenge.challengeData,
    name: enrollmentChallenge.userName,
    userID: enrollmentChallenge.userId
)

let authController = ASAuthorizationController(authorizationRequests: [request])
authController.delegate = self // ASAuthorizationControllerDelegate
authController.presentationContextProvider = self
authController.performRequests()
```

The created passkey credential will be delivered through the [`ASAuthorizationControllerDelegate`](https://developer.apple.com/documentation/authenticationservices/asauthorizationcontrollerdelegate) delegate.

```swift
func authorizationController(controller: ASAuthorizationController,
                             didCompleteWithAuthorization authorization: ASAuthorization) {
    switch authorization.credential {
    case let newPasskey as ASAuthorizationPlatformPublicKeyCredentialRegistration:
        // ...
    default:
        print("Unrecognized credential: \(authorization.credential)")
    }

    // ...
}
```

#### 3. Enroll the passkey

Use the created passkey credential and the enrollment challenge to enroll the passkey with Auth0.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enroll(passkey: newPasskey,
            challenge: enrollmentChallenge)
    .start { result in
        switch result {
        case .success(let authenticationMethod):
            print("Enrolled passkey: \(authenticationMethod)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let authenticationMethod = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .enroll(passkey: newPasskey,
                challenge: enrollmentChallenge)
        .start()
    print("Enrolled passkey: \(authenticationMethod)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enroll(passkey: newPasskey,
            challenge: enrollmentChallenge)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { authenticationMethod in
        print("Enrolled passkey: \(authenticationMethod)")
    })
    .store(in: &cancellables)
```
</details>

### Enroll a new email authentication method

**Scopes required:** `create:me:authentication_methods`

Enrolling a new email authentication method is a two-step process. First, you request an enrollment challenge from Auth0. Then, you use the original challenge to enroll the email authentication method with Auth0.

#### Prerequisites

- Enable the MFA grant type for your application. Go to Auth0 Dashboard > Applications > Advanced Settings > Grant Types and select MFA.
- Enable the Email factor. Go to Auth0 Dashboard > Security > Multi-factor Auth > Email.
- The iOS **Device Settings** configured for your Auth0 application.

#### 1. Request an enrollment challenge

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollEmail(emailAddress: emailAddress)
    .start { result in
        switch result {
        case .success(let enrollmentChallenge):
            print("Obtained enrollment challenge: \(enrollmentChallenge)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let enrollmentChallenge = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .enrollEmail(emailAddress: emailAddress)
        .start()
    print("Obtained enrollment challenge: \(enrollmentChallenge)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollEmail(emailAddress: emailAddress)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { enrollmentChallenge in
        print("Obtained enrollment challenge: \(enrollmentChallenge)")
    })
    .store(in: &cancellables)
```
</details>

#### 2. Enroll the email authentication method

Use the otpCode received in the email used for generating enrollment challenge, authSession and id from enrollment challenge to enroll the email with Auth0.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmEmailEnrollment(id: id,
                           authSession: authSession,
                           otpCode: otpCode)
    .start { result in
        switch result {
        case .success(let authenticationMethod):
            print("Enrolled email: \(authenticationMethod)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let authenticationMethod = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .confirmEmailEnrollment(id: id,
                                authSession: authSession,
                                otpCode: otpCode)
        .start()
    print("Enrolled email: \(authenticationMethod)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmEmailEnrollment(id: id,
                            authSession: authSession,
                            otpCode: otpCode)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { authenticationMethod in
        print("Enrolled email: \(authenticationMethod)")
    })
    .store(in: &cancellables)
```
</details>

### Enroll a new phone authentication method

**Scopes required:** `create:me:authentication_methods`

Enrolling a new phone authentication method is a two-step process. First, you request an enrollment challenge from Auth0. Then, you use the original challenge to enroll the phone authentication method with Auth0.

#### Prerequisites

- Enable the MFA grant type for your application. Go to Auth0 Dashboard > Applications > Advanced Settings > Grant Types and select MFA.
- Enable the Phone Message factor. Go to Auth0 Dashboard > Security > Multi-factor Auth > Phone Message.
- The iOS **Device Settings** configured for your Auth0 application.

#### 1. Request an enrollment challenge

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollPhone(phoneNumber: phoneNumber, 
                 preferredAuthenticationMethod: .sms)
    .start { result in
        switch result {
        case .success(let enrollmentChallenge):
            print("Obtained enrollment challenge: \(enrollmentChallenge)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let enrollmentChallenge = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .enrollPhone(phoneNumber: phoneNumber, 
                     preferredAuthenticationMethod: .sms)
        .start()
    print("Obtained enrollment challenge: \(enrollmentChallenge)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollPhone(phoneNumber: phoneNumber, 
                 preferredAuthenticationMethod: .sms)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { enrollmentChallenge in
        print("Obtained enrollment challenge: \(enrollmentChallenge)")
    })
    .store(in: &cancellables)
```
</details>

#### 2. Enroll the phone authentication method

Use the otpCode received in the phone number used for generating challenge, authSession and id from enrollment challenge to enroll the phone with Auth0.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmPhoneEnrollment(id: id,
                           authSession: authSession,
                           otpCode: otpCode)
    .start { result in
        switch result {
        case .success(let authenticationMethod):
            print("Enrolled phone: \(authenticationMethod)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let authenticationMethod = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .confirmPhoneEnrollment(id: id,
                               authSession: authSession,
                               otpCode: otpCode)
        .start()
    print("Enrolled phone: \(authenticationMethod)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmPhoneEnrollment(id: id,
                           authSession: authSession,
                           otpCode: otpCode)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { authenticationMethod in
        print("Enrolled phone: \(authenticationMethod)")
    })
    .store(in: &cancellables)
```
</details>

### Enroll a new TOTP authentication method

**Scopes required:** `create:me:authentication_methods`

Enrolling a new TOTP authentication method is a two-step process. First, you request an enrollment challenge from Auth0. Then, you use the original challenge to enroll the TOTP authentication method with Auth0.

#### Prerequisites

- Enable the MFA grant type for your application. Go to Auth0 Dashboard > Applications > Advanced Settings > Grant Types and select MFA.
- Enable the One-time Password factor. Go to Auth0 Dashboard > Security > Multi-factor Auth > One-time Password.
- The iOS **Device Settings** configured for your Auth0 application.

#### 1. Request an enrollment challenge

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollTOTP()
    .start { result in
        switch result {
        case .success(let enrollmentChallenge):
            print("Obtained enrollment challenge: \(enrollmentChallenge)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let enrollmentChallenge = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .enrollTOTP()
        .start()
    print("Obtained enrollment challenge: \(enrollmentChallenge)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollTOTP()
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { enrollmentChallenge in
        print("Obtained enrollment challenge: \(enrollmentChallenge)")
    })
    .store(in: &cancellables)
```
</details>

#### 2. Enroll the TOTP authentication method

Use the otpCode from the authenticator app, authSession and id from enrollment challenge to enroll the TOTP with Auth0.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmTOTPEnrollment(id: id, 
                           authSession: authSession, 
                           otpCode: otpCode)
    .start { result in
        switch result {
        case .success(let authenticationMethod):
            print("Enrolled TOTP: \(authenticationMethod)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let authenticationMethod = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .confirmTOTPEnrollment(id: id, 
                               authSession: authSession, 
                               otpCode: otpCode)
        .start()
    print("Enrolled TOTP: \(authenticationMethod)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
   .confirmTOTPEnrollment(id: id, 
                          authSession: authSession, 
                          otpCode: otpCode)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { authenticationMethod in
        print("Enrolled TOTP: \(authenticationMethod)")
    })
    .store(in: &cancellables)
```
</details>

### Enroll a new push notification authentication method

**Scopes required:** `create:me:authentication_methods`

Enrolling a new push notification authentication method is a two-step process. First, you request an enrollment challenge from Auth0. Then, you use the original challenge to enroll the push notification authentication method with Auth0.

#### Prerequisites

- Enable the MFA grant type for your application. Go to Auth0 Dashboard > Applications > Advanced Settings > Grant Types and select MFA.
- Enable the Push Notification factor. Go to Auth0 Dashboard > Security > Multi-factor Auth > Push Notification using Auth0 Guardian.
- The iOS **Device Settings** configured for your Auth0 application.

#### 1. Request an enrollment challenge

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollPushNotification()
    .start { result in
        switch result {
        case .success(let enrollmentChallenge):
            print("Obtained enrollment challenge: \(enrollmentChallenge)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let enrollmentChallenge = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .enrollPushNotification()
        .start()
    print("Obtained enrollment challenge: \(enrollmentChallenge)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollPushNotification()
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { enrollmentChallenge in
        print("Obtained enrollment challenge: \(enrollmentChallenge)")
    })
    .store(in: &cancellables)
```
</details>

#### 2. Enroll the push notification authentication method

To confirm the enrollment, the end user will need to scan a QR code with the barcode_uri from enrollment challenge in the Guardian application, within the next 5 minutes and invoke confirmPushNotificationEnrollment method.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmPushNotificationEnrollment(id: id, 
                                       authSession: authSession)
    .start { result in
        switch result {
        case .success(let authenticationMethod):
            print("Enrolled push notification: \(authenticationMethod)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let authenticationMethod = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .confirmPushNotificationEnrollment(id: id, 
                                           authSession: authSession)
        .start()
    print("Enrolled push notification: \(authenticationMethod)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
   .confirmPushNotificationEnrollment(id: id, 
                                      authSession: authSession)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { authenticationMethod in
        print("Enrolled push notification: \(authenticationMethod)")
    })
    .store(in: &cancellables)
```
</details>

### Enroll a new recovery code authentication method

**Scopes required:** `create:me:authentication_methods`

Enrolling a new recovery code authentication method is a two-step process. First, you request an enrollment challenge from Auth0. Then, you use the original challenge to enroll the recovery code authentication method with Auth0.

#### Prerequisites

- Enable the MFA grant type for your application. Go to Auth0 Dashboard > Applications > Advanced Settings > Grant Types and select MFA.
- Enable the Email factor. Go to Auth0 Dashboard > Security > Multi-factor Auth > Recovery Code.
- The iOS **Device Settings** configured for your Auth0 application.

#### 1. Request an enrollment challenge

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollRecoveryCode()
    .start { result in
        switch result {
        case .success(let enrollmentChallenge):
            print("Obtained enrollment challenge: \(enrollmentChallenge)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let enrollmentChallenge = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .enrollRecoveryCode()
        .start()
    print("Obtained enrollment challenge: \(enrollmentChallenge)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollRecoveryCode()
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { enrollmentChallenge in
        print("Obtained enrollment challenge: \(enrollmentChallenge)")
    })
    .store(in: &cancellables)
```
</details>

#### 2. Enroll the recovery code authentication method

Use the authSession and id from enrollment challenge to enroll the recovery code with Auth0.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmRecoveryCodeEnrollment(id: id,
                                   authSession: authSession)
    .start { result in
        switch result {
        case .success(let authenticationMethod):
            print("Enrolled recovery code: \(authenticationMethod)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let authenticationMethod = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .confirmRecoveryCodeEnrollment(id: id,
                                       authSession: authSession)
        .start()
    print("Enrolled Recovery code: \(authenticationMethod)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmRecoveryCodeEnrollment(id: id,
                                   authSession: authSession)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { authenticationMethod in
        print("Enrolled recovery code: \(authenticationMethod)")
    })
    .store(in: &cancellables)
```
</details>

### Enroll a new password authentication method

**Scopes required:** `create:me:authentication_methods`

Enrolling a new password authentication method is a two-step process. First, you request an enrollment challenge, which returns the connection's [password policy](https://auth0.com/docs/authenticate/database-connections/password-options) so you can guide the user to choose a compliant password. Then, you confirm the enrollment with the new password.

#### 1. Request an enrollment challenge

You can specify an optional user identity identifier and/or a database connection name to help Auth0 find the user. The user identity identifier will be needed if the user logged in with a [linked account](https://auth0.com/docs/manage-users/user-accounts/user-account-linking).

> [!NOTE]
> Pass `userIdentityId` **without** the identity provider prefix.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollPassword()
    .start { result in
        switch result {
        case .success(let enrollmentChallenge):
            print("Obtained enrollment challenge: \(enrollmentChallenge)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let enrollmentChallenge = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .enrollPassword()
        .start()
    print("Obtained enrollment challenge: \(enrollmentChallenge)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .enrollPassword()
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { enrollmentChallenge in
        print("Obtained enrollment challenge: \(enrollmentChallenge)")
    })
    .store(in: &cancellables)
```
</details>

#### 2. Confirm the enrollment

Use the `policy` from the enrollment challenge to guide the user toward a compliant password, then use the `authenticationId` and `authenticationSession` to confirm the enrollment with the new password.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmPasswordEnrollment(id: id,
                               authSession: authSession,
                               newPassword: newPassword)
    .start { result in
        switch result {
        case .success(let authenticationMethod):
            print("Enrolled password: \(authenticationMethod)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let authenticationMethod = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .confirmPasswordEnrollment(id: id,
                                   authSession: authSession,
                                   newPassword: newPassword)
        .start()
    print("Enrolled password: \(authenticationMethod)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .confirmPasswordEnrollment(id: id,
                               authSession: authSession,
                               newPassword: newPassword)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { authenticationMethod in
        print("Enrolled password: \(authenticationMethod)")
    })
    .store(in: &cancellables)
```
</details>

### Get all factors

**Scopes required:** `read:me:factors`

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .getFactors()
    .start { result in
        switch result {
        case .success(let factors):
            print("Obtained factors: \(factors)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let factors = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .getFactors()
        .start()
    print("Obtained factors: \(factors)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .getFactors()
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { factors in
        print("Obtained factors: \(factors)")
    })
    .store(in: &cancellables)
```
</details>

### Get all authentication methods

**Scopes required:** `read:me:authentication_methods`

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .getAuthenticationMethods()
    .start { result in
        switch result {
        case .success(let authenticationMethods):
            print("Obtained authentication methods: \(authenticationMethods)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let authenticationMethods = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .getAuthenticationMethods()
        .start()
    print("Obtained authentication methods: \(authenticationMethods)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .getAuthenticationMethods()
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { authenticationMethods in
        print("Obtained authentication methods: \(authenticationMethods)")
    })
    .store(in: &cancellables)
```
</details>

### Get an authentication method by id

**Scopes required:** `read:me:authentication_methods`

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .getAuthenticationMethod(by: id)
    .start { result in
        switch result {
        case .success(let authenticationMethod):
            print("Obtained authentication method: \(authenticationMethod)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let authenticationMethod = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .getAuthenticationMethod(by: id)
        .start()
    print("Obtained authentication method: \(authenticationMethod)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .getAuthenticationMethod(by: id)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { authenticationMethod in
        print("Obtained authentication method: \(authenticationMethod)")

    })
    .store(in: &cancellables)
```
</details>

### Delete an authentication method

**Scopes required:** `delete:me:authentication_methods`

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .deleteAuthenticationMethod(by: id)
    .start { result in
        switch result {
        case .success:
            print("Authentication method is successfully deleted")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let _ = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .deleteAuthenticationMethod(by: id)
        .start()
    print("Authentication method is successfully deleted")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .deleteAuthenticationMethod(by: id)
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { _ in
        print("Authentication method is successfully deleted")
    })
    .store(in: &cancellables)
```
</details>


<a id="get-the-user-profile"></a>

### Get the user profile [Beta]

> [!NOTE]
> The My Account Profile API is currently in [Beta](https://auth0.com/docs/troubleshoot/product-lifecycle/product-release-stages#beta). It might change before General Availability, and Auth0 does not support beta functionality for production use. The feature must be enabled for your tenant.

**Scopes required:** `read:me:profile`

Retrieve the authenticated user's profile attributes. The response includes a `profilePolicy` map that describes which fields are editable, so you can drive UI affordances without hard-coding connection-type logic.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .getUserProfile()
    .start { result in
        switch result {
        case .success(let profile):
            print("Got profile: \(profile)")
            // Check per-field editability
            if profile.profilePolicy?["/nickname"]?.access == .readWrite {
                print("Nickname is editable")
            }
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let profile = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .getUserProfile()
        .start()
    print("Got profile: \(profile)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .getUserProfile()
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { profile in
        print("Got profile: \(profile)")
    })
    .store(in: &cancellables)
```
</details>

Use `GetUserProfileOptions` to filter the returned fields:

```swift
let options = GetUserProfileOptions(
    fields: ["given_name", "family_name", "email", "profile_policy"],
    includeFields: true   // return only these fields
)

Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .getUserProfile(options: options)
    .start { result in ... }
```

> **Note:** A `MyAccountError` with `statusCode == 403` means the token lacks the required scope (`read:me:profile` / `update:me:profile`) or the My Account Profile feature is not enabled for this tenant. Check `error.code`: it ends with `A0E-403-0002` for insufficient scope and `A0E-403-0003` for not entitled. When the feature is off, tokens are not granted the profile scopes, so you will usually see insufficient scope. Make sure the scopes are granted to your application under **Application Access** for the My Account API.

---

<a id="update-the-user-profile"></a>

### Update the user profile [Beta]

> [!NOTE]
> The My Account Profile API is currently in [Beta](https://auth0.com/docs/troubleshoot/product-lifecycle/product-release-stages#beta). It might change before General Availability, and Auth0 does not support beta functionality for production use. The feature must be enabled for your tenant.

**Scopes required:** `update:me:profile`

Update the authenticated user's writable profile attributes. Only the fields you set are changed; omitted fields are left unchanged. The update is all-or-nothing — if any field is read-only or fails validation, the entire request is rejected.

```swift
let request = UpdateUserProfileRequest(
    nickname: "wonderland_alice",
    picture: "https://example.com/alice.jpg"
)

Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .updateUserProfile(request)
    .start { result in
        switch result {
        case .success(let profile):
            print("Updated profile: \(profile)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let profile = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .authenticationMethods
        .updateUserProfile(UpdateUserProfileRequest(nickname: "wonderland_alice"))
        .start()
    print("Updated profile: \(profile)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

<details>
  <summary>Using Combine</summary>

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .authenticationMethods
    .updateUserProfile(UpdateUserProfileRequest(nickname: "wonderland_alice"))
    .start()
    .sink(receiveCompletion: { completion in
        if case .failure(let error) = completion {
            print("Failed with: \(error)")
        }
    }, receiveValue: { profile in
        print("Updated profile: \(profile)")
    })
    .store(in: &cancellables)
```
</details>

> **Note:** The server validates field constraints (character limits, HTTPS-only picture URLs, read-only fields). A `MyAccountError` with `statusCode == 400` may contain a `validationErrors` array that lists the specific fields that failed.

---

### Consent signing key on this device [Limited Early Access]

> **Note:** This feature is in Limited Early Access and might change before General Availability.

A consent signing key is a P-256 key pair created in the device's Secure Enclave. The private key never leaves the Secure Enclave, and every signature requires the user to authenticate. The key is used to sign consent approvals. The `ConsentSigningKey` API only works on this device and doesn't make any network requests.

#### Requirements

- A device with a Secure Enclave. The iOS Simulator doesn't have one, so generating a key there fails with `ConsentSigningError.hardwareUnavailable`.
- A passcode set on the device. Biometric protection also requires enrolled biometrics.
- The `NSFaceIDUsageDescription` key in your app's `Info.plist`, otherwise the system can't prompt for Face ID.

All `ConsentSigningKey` methods that throw only throw `ConsentSigningError`.

#### Generate a key

Choose the protection when you generate the key: `.biometric` (Face ID or Touch ID, invalidated when the biometric enrollment changes) or `.deviceCredential` (device passcode). Generating a key doesn't prompt the user.

```swift
do {
    let key = try ConsentSigningKey.generate(label: "default", protection: .biometric)
    print("Generated key with label: \(key.label)")
} catch {
    print("Failed with: \(error)") // ConsentSigningError, for example .hardwareUnavailable
}
```

> **Important:** Don't call `generate(label:protection:)` or `delete(label:)` concurrently for the same label.

#### Choose a label

The label identifies the key on this device, and each label holds one key. If more than one user can log in on the same device, use a different label for each user, for example based on the user ID. Otherwise the users share one key, and signing fails for every user except the one who registered it.

Logging out doesn't delete the key, so the user can sign again after logging back in without registering it again, as long as the registration hasn't expired. If it has, `registeredKid` is `nil`: register the key again. To remove a user's key, for example when they stop using the device, delete it with [`deleteKey(by:)`](#delete-a-registered-key).

```swift
let credentialsManager = CredentialsManager(authentication: Auth0.authentication())

do {
    guard let userID = try credentialsManager.userProfile()?.sub else { return } // No user is logged in
    let key = try ConsentSigningKey.generate(label: "consent-\(userID)", protection: .biometric)
    print("Generated key with label: \(key.label)")
} catch {
    print("Failed with: \(error)")
}
```

#### Load a key

`load(label:)` returns `nil` if there is no key for the label. It reads the public key only and doesn't prompt the user.

```swift
do {
    if let key = try ConsentSigningKey.load(label: "default") {
        print("Protection: \(key.protection)")
        print("Registered key identifier: \(key.registeredKid ?? "none")")
    }
} catch {
    print("Failed with: \(error)")
}
```

#### Sign a consent

Signing prompts the user to authenticate, using `reason` as the prompt text. The consent must not be expired, it must have authorization details, and the key must be registered with Auth0 from this device (`registeredKid` is not `nil`). Register the key with [`registerKey(_:deviceIdentifier:)`](#consent-signing-keys-limited-early-access). These checks happen before the prompt. To send the signature to Auth0, see [Consents](#consents-limited-early-access).

```swift
do {
    let signature = try await key.sign(consent, reason: "Approve the payment")
    print("Signed with key: \(signature.kid)")
} catch ConsentSigningError.signingCancelled {
    print("The user cancelled the authentication")
} catch {
    print("Failed with: \(error)")
}
```

<details>
  <summary>Using completion closures</summary>

```swift
key.sign(consent, reason: "Approve the payment") { result in
    switch result {
    case .success(let signature):
        print("Signed with key: \(signature.kid)")
    case .failure(let error):
        print("Failed with: \(error)")
    }
}
```
</details>

> **Note:** Numbers in the authorization details are signed in their normalized JSON form, for example `123.50` is signed as `123.5`.

#### Delete a key

Deleting a key removes it and its stored registration data from this device. It doesn't delete a key registered with Auth0: use [`deleteKey(by:)`](#delete-a-registered-key) for that. Deleting a key that doesn't exist does nothing.

```swift
do {
    try ConsentSigningKey.delete(label: "default")
} catch {
    print("Failed with: \(error)")
}
```

---

### Consent signing keys [Limited Early Access]

> **Note:** This feature is in Limited Early Access and might change before General Availability.

Register the public key of a [consent signing key](#consent-signing-key-on-this-device-limited-early-access) with Auth0 so the key can sign consents, and list or delete the keys registered for the current user. These requests are available in the `consentSigningKeys` sub-client of the My Account API client.

#### Prerequisites

- Generate a key on the device first. See [Consent signing key on this device](#consent-signing-key-on-this-device-limited-early-access).
- The My Account API access token needs the following scopes, depending on the request: `create:me:consent_signing_keys` to register a key, `read:me:consent_signing_keys` to list or get keys, and `delete:me:consent_signing_keys` to delete a key.
- To register a key, the access token must be a JWT with a `sub` claim. Otherwise the request fails before it is sent, with a `MyAccountError` whose `cause` is `ConsentSigningError.invalidAccessToken`.

#### Enable consent signing on this device

Load the current user's key, or generate one if there is none, then register it with Auth0 if it isn't registered yet. Build the label from the user ID, as shown in [Choose a label](#choose-a-label).

```swift
do {
    let label = "consent-\(userID)"
    let key = try ConsentSigningKey.load(label: label)
        ?? ConsentSigningKey.generate(label: label, protection: .biometric)
    guard key.registeredKid == nil else { return } // Already registered from this device

    Auth0
        .myAccount(token: apiCredentials.accessToken)
        .consentSigningKeys
        .registerKey(key, deviceIdentifier: "my-iphone")
        .start { result in
            switch result {
            case .success(let registeredKey):
                print("Registered key: \(registeredKey.kid)")
                print("Key can sign consents: \(key.registeredKid != nil)")
            case .failure(let error):
                print("Failed with: \(error)")
            }
        }
} catch {
    print("Failed with: \(error)") // ConsentSigningError
}
```

<details>
  <summary>Using async/await</summary>

```swift
do {
    let label = "consent-\(userID)"
    let key = try ConsentSigningKey.load(label: label)
        ?? ConsentSigningKey.generate(label: label, protection: .biometric)
    guard key.registeredKid == nil else { return } // Already registered from this device

    let registeredKey = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .consentSigningKeys
        .registerKey(key, deviceIdentifier: "my-iphone")
        .start()
    print("Registered key: \(registeredKey.kid)")
} catch {
    print("Failed with: \(error)")
}
```
</details>

Registering a key stores its identifier on the device, together with the domain and the user it was registered for. The request fails before it is sent when:

- The key is no longer on this device: `ConsentSigningError.keyNotFound`.
- The key is already registered for this user: `ConsentSigningError.keyAlreadyRegistered`.
- The key is registered for a different user or domain: `ConsentSigningError.keyBelongsToAnotherUser`.
- A registration for the same key label is already in progress in the app: `ConsentSigningError.registrationInProgress`.

A registration that has expired counts as not registered: `registeredKid` is `nil` and the key can be registered again. Before sending the request, the SDK reads the key from the Keychain and the Secure Enclave on the thread that starts it, which is the main actor when you use the `async` `start()`.

In these cases the `MyAccountError` has the `ConsentSigningError` as its `cause`.

> **Important:** A second `registerKey(_:deviceIdentifier:)` call for the same key, while the first is still running, fails with `ConsentSigningError.registrationInProgress`. This covers separate calls only: don't start the same returned request more than once. Don't call `deleteKey(by:)` or `ConsentSigningKey.delete(label:)` concurrently with other calls for the same key. There is no locking for those.

> **Warning:** Don't override `jwk` or `device_identifier` with `parameters(_:)` on the registration request. Pass the device identifier as `deviceIdentifier`. Overriding `jwk` registers a different public key than the one this device stores, so every signature with this key fails.

> **Note:** If Auth0 registers the key but the device fails to store the registration, the request fails with a `MyAccountError` whose `cause` is a `ConsentSigningError.keychainOperationFailed` that includes the key identifier. The registration isn't stored on the device, so `registeredKid` is `nil` and the key can't sign yet. Delete that key from Auth0 with `deleteKey(by:)`, then call `registerKey` again. If you register again without deleting it first, the first key stays on Auth0 and counts toward the key limit. Registered keys also expire.

#### Get the registered keys

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .consentSigningKeys
    .getKeys()
    .start { result in
        switch result {
        case .success(let keys):
            print("Obtained keys: \(keys)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

#### Get a registered key

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .consentSigningKeys
    .getKey(by: "csk_72jbvv7LfRKYp59gtRLtkn")
    .start { result in
        switch result {
        case .success(let key):
            print("Obtained key: \(key)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

#### Delete a registered key

Auth0 deletes the key first. If that succeeds and the key is the one registered from this device for the same user, the key is also removed from the device. If the request fails, the key on the device is left untouched. Deleting a key that doesn't exist succeeds. The device is only cleaned up when the access token has a `sub` claim, which is needed to check that the key belongs to the same user. Without it, the request still succeeds and the key on the device is left untouched.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .consentSigningKeys
    .deleteKey(by: "csk_72jbvv7LfRKYp59gtRLtkn")
    .start { result in
        switch result {
        case .success:
            print("Deleted key")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

> **Note:** If Auth0 deletes the key but removing it from the device fails, the request fails with a `MyAccountError` whose `cause` is a `ConsentSigningError.keychainOperationFailed`. The key is already gone from Auth0: call `ConsentSigningKey.delete(label:)` to remove it from the device.

#### Errors

Requests fail with a `MyAccountError`. Server errors, for example `404` for an unknown key or `403` when the feature is not enabled for your tenant, arrive as returned by Auth0. Errors detected on the device arrive in the `cause` property as a `ConsentSigningError`.

> **Note:** When logging is enabled, the registration request body is logged as it is, including the public key and the device identifier.

---

### Consents [Limited Early Access]

> **Note:** This feature is in Limited Early Access and might change before General Availability.

Retrieve the current user's consents, and approve or deny them. These requests are available in the `consents` sub-client of the My Account API client.

#### Prerequisites

- The My Account API access token needs the following scopes, depending on the request: `read:me:consents` to list or get consents, and `create:me:consents` to approve or deny a consent.
- To approve a consent that requires signed consent, you need a [registered consent signing key](#consent-signing-keys-limited-early-access) on this device. A consent whose audience requires signed consent can only be approved with a signature. Denying a consent needs no signature.
- To approve a consent, the access token must be a JWT with a `sub` claim.

#### Get the pending consents

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .consents
    .getConsents()
    .start { result in
        switch result {
        case .success(let consents):
            print("Obtained \(consents.count) consents")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

> **Note:** If the response can't be decoded, or any of the consents in it is invalid, the request fails. No consent is dropped silently.

#### Get a consent

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .consents
    .getConsent(by: "cns_a39aZZt4Vh7KRMbxZt8wVE")
    .start { result in
        switch result {
        case .success(let consent):
            print("Obtained consent: \(consent.id)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

#### Approve a consent

Sign the consent with the [consent signing key](#sign-a-consent), then approve it with the signature.

```swift
do {
    let signature = try await key.sign(consent, reason: "Approve payment")
    let decision = try await Auth0
        .myAccount(token: apiCredentials.accessToken)
        .consents
        .approve(consent, signature: signature)
        .start()
    print("Decision: \(decision.status)")
} catch ConsentSigningError.signingCancelled {
    print("The user cancelled the authentication")
} catch {
    print("Failed with: \(error)")
}
```

<details>
  <summary>Using completion closures</summary>

```swift
key.sign(consent, reason: "Approve payment") { result in
    switch result {
    case .success(let signature):
        Auth0
            .myAccount(token: apiCredentials.accessToken)
            .consents
            .approve(consent, signature: signature)
            .start { result in
                switch result {
                case .success(let decision):
                    print("Decision: \(decision.status)")
                case .failure(let error):
                    print("Failed with: \(error)")
                }
            }
    case .failure(let error):
        print("Failed with: \(error)")
    }
}
```
</details>

> **Warning:** Don't override `decision`, `signature` or `kid` with `parameters(_:)` on the approval request.

> **Note:** When logging is enabled, the approval request body is logged as it is, including the signature.

#### Deny a consent

Denying needs no signature.

```swift
Auth0
    .myAccount(token: apiCredentials.accessToken)
    .consents
    .deny(consent)
    .start { result in
        switch result {
        case .success(let decision):
            print("Decision: \(decision.status)")
        case .failure(let error):
            print("Failed with: \(error)")
        }
    }
```

#### Errors

Requests fail with a `MyAccountError`. Server errors arrive as returned by Auth0:

- `404` for an unknown consent.
- `409` when approving or denying a consent that was already decided, or that has expired.

Before an approval is sent, the SDK checks that the signing key belongs to the current user. If a check fails, no request is sent and the `MyAccountError` has a `ConsentSigningError` as its `cause`:

- `ConsentSigningError.invalidAccessToken`: the access token is not a JWT, or has no `sub` claim.
- `ConsentSigningError.keyNotRegistered`: the key of the signature is not registered on this device, or its registration has expired.
- `ConsentSigningError.keyBelongsToAnotherUser`: the key was registered by another user, or for another domain.
- `ConsentSigningError.keychainOperationFailed`: the registration of the key could not be read.
- `ConsentSigningError.signatureForAnotherConsent`: the signature was made for a different consent than the one being approved.

---

### My Account API client errors

The My Account API client will only produce `MyAccountError` error values.

- The `info` property contains additional information about the error.
- The `cause` property contains the underlying error value, if any.
- Use the `isNetworkError` property to check if the request failed due to networking issues.
- Use the `isRetryable` property to check if the error represents a transient failure that can be retried (network errors, rate limiting, or server errors).

See the [API documentation](https://auth0.github.io/Auth0.swift/documentation/auth0/myaccounterror) to learn more about the available `MyAccountError` properties.

[Go up ⤴](../EXAMPLES.md#examples)
