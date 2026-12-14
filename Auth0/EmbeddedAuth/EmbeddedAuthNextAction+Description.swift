/// A next action prints without the secrets it carries, so a stray `print` or log line doesn't leak them: the values
/// of an authenticator app enrollment (see ``TotpUri``), the `uri` of a push enrollment, a new recovery code, the
/// passkey offer of a sign-up and the `requestJson` of a passkey sign-in. Reading the values from the cases is not
/// affected. `dump(_:)` and the debugger's variable view still show the stored values.
extension NextAction: CustomStringConvertible, CustomDebugStringConvertible {

    /// A description of this next action that leaves out the secrets it carries.
    public var description: String {
        switch self {
        case .identifyEmail:
            return "identifyEmail"
        case .identifyPhone:
            return "identifyPhone"
        case .identifyUsername:
            return "identifyUsername"
        case .challengeEmail(let index, let identifier):
            return "challengeEmail(index: \(shown(index)), identifier: \(shown(identifier)))"
        case .challengePhone(let index, let identifier, let deliveryMethods):
            return "challengePhone(index: \(shown(index)), identifier: \(shown(identifier)), deliveryMethods: \(shown(deliveryMethods)))"
        case .challengePush(let index, let name):
            return "challengePush(index: \(shown(index)), name: \(shown(name)))"
        case .verifyOTP(let channel, let identifier):
            return "verifyOTP(channel: \(shown(channel)), identifier: \(shown(identifier)))"
        case .verifyOob(let pollInMs, let uri):
            return "verifyOob(pollInMs: \(shown(pollInMs)), uri: \(hidden(uri)))"
        case .verifyPassword:
            return "verifyPassword"
        case .verifyRecoveryCode:
            return "verifyRecoveryCode"
        case .confirmRecoveryCode(let newCode):
            return "confirmRecoveryCode(newCode: \(hidden(newCode)))"
        case .signup(let identifiers, let passwordRequirement, let passkeyRequirement):
            return "signup(identifiers: \(shown(identifiers)), passwordRequirement: \(shown(passwordRequirement)), "
                + "passkeyRequirement: \(shown(passkeyRequirement)))"
        case .confirmSignup(let password, let passkey):
            return "confirmSignup(password: \(shown(password)), passkey: \(hidden(passkey)))"
        case .enrollTotp:
            return "enrollTotp"
        case .confirmTotp(let totp):
            return "confirmTotp(totp: \(shown(totp)))"
        case .enrollPhone(let deliveryMethods):
            return "enrollPhone(deliveryMethods: \(shown(deliveryMethods)))"
        case .enrollPush(let appleAppLink, let googleAppLink, let appName):
            return "enrollPush(appleAppLink: \(shown(appleAppLink)), googleAppLink: \(shown(googleAppLink)), appName: \(shown(appName)))"
        case .enrollRecoveryCode:
            return "enrollRecoveryCode"
        #if PASSKEYS_PLATFORM
        case .verifyPasskey(let options, let requestJson):
            return "verifyPasskey(options: \(shown(options)), requestJson: \(hidden(requestJson)))"
        #endif
        case .unknown(let rawAction):
            return "unknown(rawAction: \(shown(rawAction)))"
        }
    }

    /// The ``description`` with the type name in front, as Swift prints an enum case for debugging. It leaves out the
    /// secrets this next action carries.
    public var debugDescription: String {
        "\(String(reflecting: NextAction.self)).\(description)"
    }

    /// A value as Swift's own description of a case would print it.
    private func shown<Value>(_ value: Value) -> String {
        String(reflecting: value)
    }

    /// A secret: `nil` when there is none, so the text still says whether the value is there.
    private func hidden(_ value: Any?) -> String {
        value == nil ? "nil" : "<REDACTED>"
    }

}
