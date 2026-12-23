import Foundation

/// Represents an error during a request to the Auth0 Embedded Authentication API.
public struct EmbeddedAuthError: Auth0APIError, @unchecked Sendable {

    /// Raw error values from the JSON response (or empty for bare HTTP errors).
    ///
    /// - Important: It can hold secrets: the `next` entries carry the `uri` of an authenticator app or a push enrollment
    ///   and the `new_code` of a recovery code, and the response has the `auth_session` of the flow. The SDK leaves them
    ///   out of its own logs, and ``reason`` and ``NextAction`` print without them, but this dictionary doesn't. Don't log
    ///   or print it.
    public let info: [String: Any]

    /// HTTP status code of the response.
    public let statusCode: Int

    /// The `next` actions to report instead of the ones parsed from ``info``, when the client that runs the flow
    /// corrected them.
    ///
    /// Set by the client, never by the server response. Like ``info``, it is ignored by `==`.
    var nextActionsOverride: [NextAction]?

    /// Creates an error from a JSON response.
    ///
    /// - Parameters:
    ///   - info:       JSON response from Auth0.
    ///   - statusCode: HTTP status code of the response.
    public init(info: [String: Any], statusCode: Int) {
        self.info = info
        self.statusCode = statusCode
    }

    /// OAuth 2.0 error code from the `"error"` field.
    public var code: String {
        info["error"] as? String ?? unknownError
    }

    /// The error code an Auth0 Action set, or `nil` when it set none.
    ///
    /// A post-login deny never carries one. A post-login validation error and a sign-up deny or validation error can.
    /// The server leaves out an empty code, and one that comes anyway counts as none.
    public var customErrorCode: String? {
        nonEmptyString(forKey: "custom_error_code")
    }

    /// The message an Auth0 Action set with `api.access.deny` or `api.validation.error`, or `nil` when it set none.
    ///
    /// It comes with ``EmbeddedAuthErrorReason/accessDenied`` (a deny, or a validation error after login) and, at
    /// sign-up, with ``EmbeddedAuthErrorReason/InsufficientAuthorization/validationError``. Show it to the user; don't
    /// log it. The server leaves out an empty message, and one that comes anyway counts as none, so the message is
    /// never blank.
    public var customErrorMessage: String? {
        nonEmptyString(forKey: "custom_error_message")
    }

    /// The value of `key` in ``info`` when it is a string that isn't empty.
    private func nonEmptyString(forKey key: String) -> String? {
        (info[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// A textual representation for debugging purposes.
    ///
    /// - Important: Do not show this to end users — it is for **debugging** only.
    public var debugDescription: String {
        appendCause(to: message)
    }

}

// MARK: - Error message

extension EmbeddedAuthError {

    var message: String {
        if let description = info["error_description"] as? String, !description.isEmpty {
            return appendPeriod(to: "\(code): \(description)")
        }
        if code == unknownError {
            // `info` is printed whole, so what is secret in it (the session, the custom error, a new recovery code) is hidden.
            return "Failed with unknown error: \(SensitiveDataRedactor.redacted(info))."
        }
        return appendPeriod(to: code)
    }

}

// MARK: - Next actions

extension EmbeddedAuthError {

    /// A copy of this error that reports `nextActions` instead of the ones parsed from ``info``.
    func withNextActions(_ nextActions: [NextAction]) -> EmbeddedAuthError {
        var copy = self
        copy.nextActionsOverride = nextActions
        return copy
    }

}

// MARK: - Equatable

extension EmbeddedAuthError: Equatable {

    /// Conformance to `Equatable`.
    public static func == (lhs: EmbeddedAuthError, rhs: EmbeddedAuthError) -> Bool {
        lhs.code == rhs.code && lhs.statusCode == rhs.statusCode
    }

}

// MARK: - Authorize loop classification

public extension EmbeddedAuthError {

    /// Strongly-typed classification of this error.
    ///
    /// Use an exhaustive `switch` to handle all cases:
    /// ```swift
    /// switch error.reason {
    /// case .insufficientAuthorization(_, let nextActions):
    ///     // Flow is live — present the first action's UI.
    /// case .network:
    ///     // Retry the same step.
    /// default:
    ///     // Terminal — start over with authorize().
    /// }
    /// ```
    var reason: EmbeddedAuthErrorReason {
        let desc = info["error_description"] as? String
        switch (statusCode, code, desc) {
        case (_, "insufficient_authorization", "invalid_code"):
            return .insufficientAuthorization(reason: .invalidCode, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "invalid_identifier_or_code"):
            return .insufficientAuthorization(reason: .invalidIdentifierOrCode, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "invalid_identifier_or_password"):
            return .insufficientAuthorization(reason: .invalidIdentifierOrPassword, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "authorization_pending"):
            return .insufficientAuthorization(reason: .authorizationPending, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "slow_down"):
            return .insufficientAuthorization(reason: .slowDown, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "password_required"):
            return .insufficientAuthorization(reason: .passwordRequired, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "password_not_accepted"):
            return .insufficientAuthorization(reason: .passwordNotAccepted, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "invalid_password"):
            return .insufficientAuthorization(reason: .invalidPassword, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "invalid_phone"):
            return .insufficientAuthorization(reason: .invalidPhone, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "too_many_requests"):
            return .insufficientAuthorization(reason: .tooManyRequests, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "enrollment_expired"):
            return .insufficientAuthorization(reason: .enrollmentExpired, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "validation_error"):
            return .insufficientAuthorization(reason: .validationError, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "custom_fields_max_size_exceeded"):
            return .insufficientAuthorization(reason: .customFieldsMaxSizeExceeded, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "password_leaked"):
            return .insufficientAuthorization(reason: .passwordLeaked, nextActions: parsedNextActions)
        #if PASSKEYS_PLATFORM
        case (_, "insufficient_authorization", "invalid_passkey"):
            return .insufficientAuthorization(reason: .invalidPasskey, nextActions: parsedNextActions)
        case (_, "insufficient_authorization", "passkey_registration_failed"):
            return .insufficientAuthorization(reason: .passkeyRegistrationFailed, nextActions: parsedNextActions)
        #endif
        case (_, "insufficient_authorization", _):
            return .insufficientAuthorization(reason: .none, nextActions: parsedNextActions)
        case (_, "access_denied", "too_many_wrong_otp_attempts"):
            return .tooManyWrongOtpAttempts
        case (_, "access_denied", "too_many_resend_attempts"):
            return .tooManyResendAttempts
        case (_, "access_denied", "challenge_expired"):
            return .challengeExpired
        case (_, "access_denied", "authorization_rejected"):
            return .authorizationRejected
        case (_, "access_denied", "no_eligible_factors"):
            return .noEligibleFactors
        case (_, "access_denied", "consent_required"):
            return .consentRequired
        case (_, "access_denied", "no_next_steps"):
            return .noNextSteps
        case (_, "access_denied", "too_many_authenticators"):
            return .tooManyAuthenticators
        case (_, "access_denied", "password_leaked"):
            return .passwordLeaked
        case (_, "access_denied", _):
            return .accessDenied
        case (429, "too_many_requests", "too_many_attempts"):
            return .tooManyAttempts
        case (429, "too_many_requests", "too_many_logins"):
            return .tooManyLogins
        case (_, "too_many_requests", "ip_blocked"):
            return .ipBlocked
        case (_, "invalid_grant", _):
            return .sessionExpired
        case (_, "no_active_session", _):
            return .noActiveSession
        case (0, "invalid_input", let message):
            return .invalidInput(message ?? "")
        case (0, "captcha_cancelled", _):
            return .captchaCancelled
        case (0, "captcha_failed", _):
            return .captchaFailed
        case (_, "invalid_request", _):
            return .invalidRequest
        default:
            return isNetworkError ? .network : .unknown
        }
    }

}

// MARK: - Unreadable offers

extension EmbeddedAuthError {

    /// Whether `next` has a confirm-sign-up entry with a passkey offer the SDK can't read, so that entry reaches the app
    /// without its passkey. Always `false` where `confirmSignup(passkey:)` isn't available, because no offer is read.
    var hasUnreadableSignupPasskeyOffer: Bool {
        #if PASSKEYS_PLATFORM
        guard #available(iOS 16.6, macOS 13.5, visionOS 1.0, *),
              let nextArray = info["next"] as? [[String: Any]] else { return false }
        return nextArray.contains { entry in
            entry["action"] as? String == EmbeddedAction.confirmSignup.rawValue
                && entry["authn_params_public_key"] != nil
                && Self.signupPasskeyOffer(in: entry) == nil
        }
        #else
        return false
        #endif
    }

}

// MARK: - Private helpers

private extension EmbeddedAuthError {

    var parsedNextActions: [NextAction] {
        if let nextActionsOverride { return nextActionsOverride }
        guard let nextArray = info["next"] as? [[String: Any]] else { return [] }
        return nextArray.compactMap { entry in
            guard let actionString = entry["action"] as? String else { return nil }
            switch EmbeddedAction(rawValue: actionString) {
            case .identifyEmail:
                return .identifyEmail
            case .identifyPhone:
                return .identifyPhone
            case .identifyUsername:
                return .identifyUsername
            case .challengeEmail:
                guard let index = entry["index"] as? Int,
                      let identifier = entry["identifier"] as? String else { return nil }
                return .challengeEmail(index: index, identifier: identifier)
            case .challengePhone:
                guard let index = entry["index"] as? Int,
                      let identifier = entry["identifier"] as? String,
                      let rawMethods = entry["delivery_methods"] as? [String] else { return nil }
                let methods = rawMethods.compactMap { PhoneDeliveryMethod(rawValue: $0) }
                return .challengePhone(index: index, identifier: identifier, deliveryMethods: methods)
            case .challengePush:
                guard let index = entry["index"] as? Int,
                      let name = entry["name"] as? String else { return nil }
                return .challengePush(index: index, name: name)
            case .verifyOTP:
                guard let channelString = entry["channel"] as? String,
                      let channel = OtpChannel(rawValue: channelString.lowercased()) else { return nil }
                return .verifyOTP(channel: channel, identifier: entry["identifier"] as? String)
            case .verifyOob:
                guard let pollInMs = entry["poll_in_ms"] as? Int else { return nil }
                return .verifyOob(pollInMs: pollInMs, uri: entry["uri"] as? String)
            case .verifyPassword:
                return .verifyPassword
            case .verifyRecoveryCode:
                return .verifyRecoveryCode
            case .confirmRecoveryCode:
                guard let newCode = entry["new_code"] as? String else { return nil }
                return .confirmRecoveryCode(newCode: newCode)
            case .signup:
                guard let identifiers = entry["identifiers"] as? [String: Any] else { return nil }
                return .signup(identifiers: Self.signupIdentifiers(from: identifiers),
                               passwordRequirement: Self.credentialRequirement(of: "password", in: entry),
                               passkeyRequirement: Self.credentialRequirement(of: "passkey", in: entry))
            case .confirmSignup:
                return confirmSignupAction(from: entry)
            case .enrollTotp:
                return .enrollTotp
            case .confirmTotp:
                guard let uri = entry["uri"] as? String else { return nil }
                return .confirmTotp(totp: TotpUri(parsing: uri))
            case .enrollPhone:
                guard let rawMethods = entry["delivery_methods"] as? [String] else { return nil }
                return .enrollPhone(deliveryMethods: rawMethods.compactMap { PhoneDeliveryMethod(rawValue: $0) })
            case .enrollPush:
                return .enrollPush(appleAppLink: entry["apple_app_link"] as? String,
                                   googleAppLink: entry["google_app_link"] as? String,
                                   appName: entry["app_name"] as? String)
            case .enrollRecoveryCode:
                return .enrollRecoveryCode
            case .verifyCaptcha:
                // The SDK shows this challenge itself. It only reaches the app when the SDK can't show it, so the app
                // sees an action it has no screen for.
                return .unknown(rawAction: actionString)
            #if PASSKEYS_PLATFORM
            case .verifyPasskey:
                guard let json = entry["authn_params_public_key"] as? [String: Any],
                      let options = PasskeyRequestOptions(json: json),
                      let requestJson = PasskeyRequestOptions.requestJson(from: json) else { return nil }
                return .verifyPasskey(options: options, requestJson: requestJson)
            #endif
            case .none:
                return .unknown(rawAction: actionString)
            }
        }
    }

    /// Reads `authentication_methods.<method>.required` of a sign-up entry, where `method` is `password` or `passkey`.
    ///
    /// Anything the SDK cannot read as a boolean flag on an object for `method` means the connection does not collect
    /// that credential.
    static func credentialRequirement(of method: String, in entry: [String: Any]) -> CredentialRequirement {
        guard let methods = entry["authentication_methods"] as? [String: Any],
              let details = methods[method] as? [String: Any],
              let isRequired = details["required"] as? Bool else { return .none }
        return isRequired ? .required : .optional
    }

    /// Maps a confirm-sign-up entry.
    ///
    /// The password and the passkey are read independently. Without `password_complexity_options` the connection does
    /// not collect a password; options that cannot be read (not an object, or no integer `min_length`) give no password
    /// either. The passkey offer is read from `authn_params_public_key`, see ``signupPasskeyOffer(in:)``. The entry is
    /// dropped, like any other entry the SDK cannot parse, only when the password options can't be read and there is no
    /// usable passkey offer, so the app never shows a confirm step without the password field the connection needs.
    func confirmSignupAction(from entry: [String: Any]) -> NextAction? {
        let passkey = Self.signupPasskeyOffer(in: entry)
        guard let rawOptions = entry["password_complexity_options"] else {
            return .confirmSignup(password: nil, passkey: passkey)
        }
        guard let options = rawOptions as? [String: Any],
              let minLength = options["min_length"] as? Int else {
            return passkey.map { .confirmSignup(password: nil, passkey: $0) }
        }
        let complexity = SignupPasswordComplexity(minLength: minLength,
                                                  characterTypes: Self.characterTypes(from: options))
        // The server does not repeat whether the password is required at the confirm step. The client that runs the flow
        // knows it from the sign-up offer, and corrects the flag in `updateSessionFromFailure(_:verifier:)`.
        return .confirmSignup(password: SignupPassword(isRequired: false, complexity: complexity), passkey: passkey)
    }

    /// The passkey offer of a confirm-sign-up entry, or `nil` when there is none, when it is malformed, or where
    /// `confirmSignup(passkey:)` isn't available.
    static func signupPasskeyOffer(in entry: [String: Any]) -> SignupPasskeyOffer? {
        #if PASSKEYS_PLATFORM
        guard #available(iOS 16.6, macOS 13.5, visionOS 1.0, *),
              let json = entry["authn_params_public_key"] as? [String: Any] else { return nil }
        return SignupPasskeyOffer(json: json)
        #else
        return nil
        #endif
    }

    /// Reads `character_types`, leaving out unknown values and duplicates and keeping the server's order.
    static func characterTypes(from options: [String: Any]) -> [SignupPasswordComplexity.CharacterType] {
        guard let raw = options["character_types"] as? [Any] else { return [] }
        var types: [SignupPasswordComplexity.CharacterType] = []
        for case let value as String in raw {
            if let type = SignupPasswordComplexity.CharacterType(rawValue: value), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }

    /// Maps the `identifiers` object of a sign-up entry, in a fixed order (email, then phone).
    ///
    /// Keys the SDK does not recognise, and keys whose `required` flag cannot be read as a boolean, are left out.
    /// Numbers follow Swift's bridging rules, so `0` and `1` are read as `false` and `true`.
    static func signupIdentifiers(from identifiers: [String: Any]) -> [SignupIdentifier] {
        [("email", IdentifierType.email), ("phone_number", IdentifierType.phone)].compactMap { key, type in
            guard let details = identifiers[key] as? [String: Any],
                  let isRequired = details["required"] as? Bool else { return nil }
            return SignupIdentifier(type: type, isRequired: isRequired)
        }
    }

}
