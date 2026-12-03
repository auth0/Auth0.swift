import Foundation

// MARK: - PasskeyUserVerification

/// The WebAuthn user verification requirement sent by the server with a passkey offer.
///
/// See `PasskeyRequestOptions/userVerification` and ``PasskeyCreationOptions/userVerification``.
public enum PasskeyUserVerification: String, Sendable, Equatable, CaseIterable {

    /// The authenticator must verify the user, for example with biometrics or the device passcode.
    case required

    /// The authenticator should verify the user when it can.
    case preferred

    /// The authenticator should not verify the user.
    case discouraged

}

// MARK: - PasskeyResidentKey

/// The WebAuthn resident key (discoverable credential) requirement sent by the server with a sign-up passkey offer.
///
/// See ``PasskeyCreationOptions/residentKey``. Passkeys created with the system passkey API are
/// always discoverable, so it is informational on Apple platforms.
public enum PasskeyResidentKey: String, Sendable, Equatable, CaseIterable {

    /// The authenticator must create a discoverable credential.
    case required

    /// The authenticator should create a discoverable credential when it can.
    case preferred

    /// The authenticator should create a server-side credential.
    case discouraged

}

// MARK: - SignupPasskeyOffer

/// The passkey the connection offers to create at the last step of a sign-up, as offered by
/// ``NextAction/confirmSignup(password:passkey:)``.
///
/// Create the passkey in the system passkey UI from ``options``, or from ``requestJson`` with your own WebAuthn code,
/// then call `confirmSignup(passkey:)` with the result. A passkey replaces the password, so it also satisfies a
/// required one.
///
/// Only offered where passkeys are supported: iOS 16.6+, macOS 13.5+, Mac Catalyst and visionOS. Elsewhere, and on
/// older OS versions, ``NextAction/confirmSignup(password:passkey:)`` always carries `nil`.
public struct SignupPasskeyOffer: Sendable, Equatable {

    /// The main WebAuthn creation options sent by the server, as the values the system passkey API takes.
    public let options: PasskeyCreationOptions

    /// The complete options object the server sent, as a JSON string with sorted keys, for an app that runs the
    /// passkey ceremony with its own WebAuthn code. It holds the challenge and the user handle, so don't log it.
    public let requestJson: String

    /// Creates the offer of a sign-up passkey, for example to test an app's registration screen.
    ///
    /// - Parameters:
    ///   - options:     The main WebAuthn creation options.
    ///   - requestJson: The complete options object, as a JSON string.
    public init(options: PasskeyCreationOptions, requestJson: String) {
        self.options = options
        self.requestJson = requestJson
    }

}

// MARK: - PasskeyCreationOptions

/// The main WebAuthn creation options the server sends with a sign-up passkey offer, see ``SignupPasskeyOffer``.
///
/// The app builds the platform registration request from these options, for example with
/// `ASAuthorizationPlatformPublicKeyCredentialProvider`; the SDK doesn't build or present it. Every value is required
/// except ``residentKey`` and ``userVerification``: an offer that lacks one, has one with the wrong type, or has no usable
/// ``publicKeyCredentialParameters`` entry, isn't passed to your app. Keys this SDK version doesn't know are ignored.
/// Use the options exactly as received.
public struct PasskeyCreationOptions: Sendable, Equatable {

    /// The identifier of the relying party the passkey is created for. Use it as sent.
    public let relyingPartyId: String

    /// The display name of the relying party.
    public let relyingPartyName: String

    /// The user handle of the new passkey, decoded from base64url.
    public let userId: Data

    /// The name shown to the user for the passkey, for example the verified email.
    public let userName: String

    /// The display name shown to the user. Can be empty.
    public let userDisplayName: String

    /// The challenge, decoded from base64url. Create the passkey from the challenge of the latest offer.
    public let challengeData: Data

    /// The time in milliseconds the server allows for the ceremony.
    ///
    /// Informational only. The SDK doesn't impose a timeout, and the platform passkey request has no timeout setting.
    public let timeout: Int

    /// The key types the passkey may be created with, in the server's order of preference.
    ///
    /// Entries of a type other than `public-key` are left out, so it is never empty.
    public let publicKeyCredentialParameters: [PublicKeyCredentialParameter]

    /// The resident key (discoverable credential) requirement, or `nil` when the server sends none.
    public let residentKey: PasskeyResidentKey?

    /// The user verification requirement, or `nil` when the server sends none.
    public let userVerification: PasskeyUserVerification?

    /// Creates the creation options of a sign-up passkey offer, for example to test an app's registration screen.
    ///
    /// - Parameters:
    ///   - relyingPartyId:               The identifier of the relying party the passkey is created for.
    ///   - relyingPartyName:             The display name of the relying party.
    ///   - userId:                       The user handle of the new passkey.
    ///   - userName:                     The name shown to the user for the passkey.
    ///   - userDisplayName:              The display name shown to the user.
    ///   - challengeData:                The challenge.
    ///   - timeout:                      The time in milliseconds the server allows for the ceremony.
    ///   - publicKeyCredentialParameters: The key types the passkey may be created with.
    ///   - residentKey:                  The resident key requirement, if any.
    ///   - userVerification:             The user verification requirement, if any.
    public init(relyingPartyId: String,
                relyingPartyName: String,
                userId: Data,
                userName: String,
                userDisplayName: String,
                challengeData: Data,
                timeout: Int,
                publicKeyCredentialParameters: [PublicKeyCredentialParameter],
                residentKey: PasskeyResidentKey? = nil,
                userVerification: PasskeyUserVerification? = nil) {
        self.relyingPartyId = relyingPartyId
        self.relyingPartyName = relyingPartyName
        self.userId = userId
        self.userName = userName
        self.userDisplayName = userDisplayName
        self.challengeData = challengeData
        self.timeout = timeout
        self.publicKeyCredentialParameters = publicKeyCredentialParameters
        self.residentKey = residentKey
        self.userVerification = userVerification
    }

    /// A key type the passkey may be created with.
    public struct PublicKeyCredentialParameter: Sendable, Equatable {

        /// The credential type. Always `public-key`.
        public let type: String

        /// The COSE algorithm identifier, for example `-7` for ES256.
        public let alg: Int

        /// Creates a key type.
        public init(type: String, alg: Int) {
            self.type = type
            self.alg = alg
        }

    }

}

// MARK: - Parsing

extension SignupPasskeyOffer {

    /// Parses the `authn_params_public_key` object of a sign-up passkey offer. Returns `nil` when the offer is
    /// malformed, see ``PasskeyCreationOptions``.
    init?(json: [String: Any]) {
        guard let options = PasskeyCreationOptions(json: json),
              let requestJson = embeddedAuthJSONString(from: json) else { return nil }
        self.init(options: options, requestJson: requestJson)
    }

}

extension PasskeyCreationOptions {

    /// Parses the `authn_params_public_key` object of a sign-up passkey offer.
    ///
    /// Fails if `challenge`, `rp`, `user`, `pubKeyCredParams`, `authenticatorSelection` or `timeout` is missing, has
    /// the wrong type or is empty where a value is needed. `pubKeyCredParams` entries of a type other than `public-key`
    /// are skipped, and the offer fails when none is left. Inside `authenticatorSelection`, `residentKey` and
    /// `userVerification` are optional, but a value this SDK version doesn't know fails the offer. Unknown keys are
    /// ignored. The properties take the names of the other passkey types, for example `challengeData` for `challenge`.
    init?(json: [String: Any]) {
        guard let challengeString = json["challenge"] as? String,
              let challenge = challengeString.a0_decodeBase64URLSafe(), !challenge.isEmpty,
              let relyingParty = json["rp"] as? [String: Any],
              let relyingPartyId = relyingParty["id"] as? String, !relyingPartyId.isEmpty,
              let relyingPartyName = relyingParty["name"] as? String,
              let user = json["user"] as? [String: Any],
              let userIdString = user["id"] as? String,
              let userId = userIdString.a0_decodeBase64URLSafe(), !userId.isEmpty,
              let userName = user["name"] as? String, !userName.isEmpty,
              let userDisplayName = user["displayName"] as? String,
              let timeout = json["timeout"] as? Int, !isJSONBoolean(json["timeout"]),
              let parameters = Self.publicKeyCredentialParameters(from: json["pubKeyCredParams"]),
              let selection = json["authenticatorSelection"] as? [String: Any] else { return nil }

        var residentKey: PasskeyResidentKey?
        if let rawValue = selection["residentKey"] {
            guard let string = rawValue as? String, let value = PasskeyResidentKey(rawValue: string) else { return nil }
            residentKey = value
        }
        var userVerification: PasskeyUserVerification?
        if let rawValue = selection["userVerification"] {
            guard let string = rawValue as? String, let value = PasskeyUserVerification(rawValue: string) else { return nil }
            userVerification = value
        }

        self.init(relyingPartyId: relyingPartyId,
                  relyingPartyName: relyingPartyName,
                  userId: userId,
                  userName: userName,
                  userDisplayName: userDisplayName,
                  challengeData: challenge,
                  timeout: timeout,
                  publicKeyCredentialParameters: parameters,
                  residentKey: residentKey,
                  userVerification: userVerification)
    }

    /// The usable `pubKeyCredParams` entries, or `nil` when the value is not an array or no entry is usable.
    ///
    /// An entry is usable when its `type` is `public-key` and its `alg` is an integer. Other entries are skipped.
    private static func publicKeyCredentialParameters(from value: Any?) -> [PublicKeyCredentialParameter]? {
        guard let list = value as? [Any] else { return nil }
        let parameters = list.compactMap { item -> PublicKeyCredentialParameter? in
            guard let entry = item as? [String: Any],
                  let type = entry["type"] as? String, type == "public-key",
                  let alg = entry["alg"] as? Int, !isJSONBoolean(entry["alg"]) else { return nil }
            return PublicKeyCredentialParameter(type: type, alg: alg)
        }
        return parameters.isEmpty ? nil : parameters
    }

}

// MARK: - JSON helpers

/// `json` as a JSON string with sorted keys, so the same object always gives the same string, or `nil` if it can't be
/// written as JSON.
func embeddedAuthJSONString(from json: [String: Any]) -> String? {
    guard JSONSerialization.isValidJSONObject(json),
          let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
    else { return nil }
    return String(data: data, encoding: .utf8)
}

/// Whether `value` is a JSON boolean. `JSONSerialization` reads `true` as an `NSNumber` that converts to the integer
/// 1, so a plain `as? Int` can't tell it from a number.
func isJSONBoolean(_ value: Any?) -> Bool {
    guard let number = value as? NSNumber else { return false }
    return CFGetTypeID(number) == CFBooleanGetTypeID()
}

#if PASSKEYS_PLATFORM

// MARK: - PasskeyRequestOptions

/// The main WebAuthn request options the server sends with ``NextAction/verifyPasskey(options:requestJson:)``.
///
/// The app builds the platform request for the system passkey UI from these options, for example with
/// `ASAuthorizationPlatformPublicKeyCredentialProvider`; the SDK doesn't build or present it. The options are typed
/// because the system passkey API takes these values and not JSON. An app that runs the ceremony with its own WebAuthn
/// code can use `requestJson`, the complete options object, from the same next action. The relying party, the
/// challenge, the timeout and the user verification are always present: an offer that lacks one of them, or has a
/// user verification value this SDK version doesn't know, is dropped.
/// The allowed credentials and the hints can be empty, and keys this SDK version doesn't know are ignored.
/// Use the options exactly as received; never derive them from the SDK domain or reuse the options of an earlier offer.
public struct PasskeyRequestOptions: Sendable, Equatable {

    /// The relying party identifier. Use it as sent.
    public let relyingPartyId: String

    /// The single-use challenge, decoded from base64url.
    public let challengeData: Data

    /// The time in milliseconds the server allows for the ceremony.
    ///
    /// Informational only. The SDK doesn't impose a timeout, and the platform passkey request has no timeout setting.
    public let timeout: Int

    /// The user verification requirement.
    public let userVerification: PasskeyUserVerification

    /// The IDs of the credentials the server accepts, decoded from base64url.
    ///
    /// Empty means that any passkey for ``relyingPartyId`` is accepted.
    public let allowedCredentialIds: [Data]

    /// Hints about which kind of authenticator to prefer, as sent by the server.
    ///
    /// Informational only: the platform request the app builds from these options has no input for them.
    public let hints: [String]
}

// MARK: - Parsing

extension PasskeyRequestOptions {

    /// Parses the `authn_params_public_key` object of a passkey offer.
    ///
    /// `challenge`, `rpId`, `timeout` and `userVerification` are required, as in the server's API: an offer that lacks
    /// one of them, or sends it with the wrong type, is rejected. `timeout` must be a whole number, and a JSON boolean
    /// is not one. A `userVerification` value this SDK version doesn't know rejects the offer too. Unknown keys are
    /// ignored.
    /// Fails closed on `allowCredentials`: if it is present but is not an array, or any item has no decodable `id`,
    /// the whole offer is rejected, because dropping items could turn a restricted list into an empty one, which
    /// means "any credential".
    init?(json: [String: Any]) {
        guard let relyingPartyId = json["rpId"] as? String, !relyingPartyId.isEmpty,
              let challengeString = json["challenge"] as? String,
              let challenge = challengeString.a0_decodeBase64URLSafe(), !challenge.isEmpty,
              let timeout = json["timeout"] as? Int, !isJSONBoolean(json["timeout"]),
              let userVerificationString = json["userVerification"] as? String,
              let userVerification = PasskeyUserVerification(rawValue: userVerificationString) else { return nil }

        var credentialIds: [Data] = []
        if let rawList = json["allowCredentials"] {
            guard let list = rawList as? [Any] else { return nil }
            for item in list {
                guard let descriptor = item as? [String: Any],
                      let idString = descriptor["id"] as? String,
                      let credentialId = idString.a0_decodeBase64URLSafe(), !credentialId.isEmpty else { return nil }
                credentialIds.append(credentialId)
            }
        }

        self.init(relyingPartyId: relyingPartyId,
                  challengeData: challenge,
                  timeout: timeout,
                  userVerification: userVerification,
                  allowedCredentialIds: credentialIds,
                  hints: (json["hints"] as? [Any])?.compactMap { $0 as? String } ?? [])
    }

    /// The `authn_params_public_key` object of a passkey offer as a JSON string: the complete options object the
    /// server sent, including keys this SDK version doesn't know. The keys are sorted, so the same offer always gives
    /// the same string.
    ///
    /// It holds the challenge, so it must never be logged. Returns `nil` if the object can't be written as JSON, which
    /// drops the offer.
    static func requestJson(from json: [String: Any]) -> String? {
        embeddedAuthJSONString(from: json)
    }

}

// MARK: - Local errors

/// A local check on a passkey failed. The message never contains passkey data.
struct PasskeyInputError: Error {
    let message: String
}

#endif
