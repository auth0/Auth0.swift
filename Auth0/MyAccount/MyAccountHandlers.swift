import Foundation

func myAcccountDecodable<T: Decodable>(result: Result<ResponseValue, MyAccountError>,
                                       callback: @Sendable (Result<T, MyAccountError>) -> Void) {
    do {
        let response = try result.get()
        if let data = response.data {
            let decoder = JSONDecoder()
            decoder.userInfo[.locationHeaderKey] = response.value.value(forHTTPHeaderField: "Location")
            let decodedObject = try decoder.decode(T.self, from: data)
            callback(.success(decodedObject))
        } else {
            callback(.failure(MyAccountError(from: response)))
        }
    } catch let error as MyAccountError {
        callback(.failure(error))
    } catch {
        callback(.failure(MyAccountError(cause: error)))
    }
}

// Requests that run a RequestValidator get the error it throws wrapped in an error of its own: deliver it as it is.
func myAccountValidatedDecodable<T: Decodable>(result: Result<ResponseValue, MyAccountError>,
                                               callback: @Sendable (Result<T, MyAccountError>) -> Void) {
    if case .failure(let error) = result, let validationError = error.cause as? MyAccountError {
        return callback(.failure(validationError))
    }

    myAcccountDecodable(result: result, callback: callback)
}

func myAccountDecodableNoBody(from result: Result<ResponseValue, MyAccountError>,
                              callback: @Sendable (Result<Void, MyAccountError>) -> Void) {
    do {
        _ = try result.get()
        callback(.success(()))
    } catch let error where error.code == emptyBodyError {
        callback(.success(()))
    } catch {
        callback(.failure(error))
    }
}

func getAuthMethodsDecodable(from result: Result<ResponseValue, MyAccountError>,
                             callback: @Sendable (Result<[AuthenticationMethod], MyAccountError>) -> Void) {
    do {
        let response = try result.get()
        if let data = response.data {
            let decoder = JSONDecoder()
            decoder.userInfo[.locationHeaderKey] = response.value.value(forHTTPHeaderField: "Location")
            let decodedObject = try decoder.decode(AuthenticationMethods.self, from: data)
            callback(.success(decodedObject.authenticationMethods))
        } else {
            callback(.failure(MyAccountError(from: response)))
        }
    } catch let error as MyAccountError {
        callback(.failure(error))
    } catch {
        callback(.failure(MyAccountError(cause: error)))
    }
}

func getFactorsDecodable(from result: Result<ResponseValue, MyAccountError>,
                         callback: @Sendable (Result<[Factor], MyAccountError>) -> Void) {
    do {
        let response = try result.get()
        if let data = response.data {
            let decoder = JSONDecoder()
            decoder.userInfo[.locationHeaderKey] = response.value.value(forHTTPHeaderField: "Location")
            let decodedObject = try decoder.decode(Factors.self, from: data)
            callback(.success(decodedObject.factors))
        } else {
            callback(.failure(MyAccountError(from: response)))
        }
    } catch let error as MyAccountError {
        callback(.failure(error))
    } catch {
        callback(.failure(MyAccountError(cause: error)))
    }
}

#if WEB_AUTH_PLATFORM
// The list comes wrapped in an object: `{"keys": [...]}`.
private struct ConsentSigningKeys: Decodable {
    let keys: [RegisteredConsentSigningKey]
}

func getConsentSigningKeysDecodable(from result: Result<ResponseValue, MyAccountError>,
                                    callback: @Sendable (Result<[RegisteredConsentSigningKey], MyAccountError>) -> Void) {
    do {
        let response = try result.get()
        if let data = response.data {
            callback(.success(try JSONDecoder().decode(ConsentSigningKeys.self, from: data).keys))
        } else {
            callback(.failure(MyAccountError(from: response)))
        }
    } catch let error as MyAccountError {
        callback(.failure(error))
    } catch {
        callback(.failure(MyAccountError(cause: error)))
    }
}

// The list comes wrapped in an object: `{"consents": [...]}`. A missing wrapper, or any invalid item, fails the call.
func getConsentsDecodable(from result: Result<ResponseValue, MyAccountError>,
                          callback: @Sendable (Result<[Consent], MyAccountError>) -> Void) {
    do {
        let response = try result.get()
        guard let data = response.data else { return callback(.failure(MyAccountError(from: response))) }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["consents"] as? [[String: Any]] else {
            return callback(.failure(MyAccountError(cause: ConsentDecodingError.invalidConsentList)))
        }
        let consents = items.compactMap { Consent(json: $0) }
        guard consents.count == items.count else {
            return callback(.failure(MyAccountError(cause: ConsentDecodingError.invalidConsent)))
        }
        callback(.success(consents))
    } catch let error as MyAccountError {
        callback(.failure(error))
    } catch {
        callback(.failure(MyAccountError(cause: error)))
    }
}

func getConsentDecodable(from result: Result<ResponseValue, MyAccountError>,
                         callback: @Sendable (Result<Consent, MyAccountError>) -> Void) {
    do {
        let response = try result.get()
        guard let data = response.data else { return callback(.failure(MyAccountError(from: response))) }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let consent = Consent(json: object) else {
            return callback(.failure(MyAccountError(cause: ConsentDecodingError.invalidConsent)))
        }
        callback(.success(consent))
    } catch let error as MyAccountError {
        callback(.failure(error))
    } catch {
        callback(.failure(MyAccountError(cause: error)))
    }
}

// The cause of a `MyAccountError` when the consent response can't be decoded.
enum ConsentDecodingError: Error, Equatable {
    case invalidConsentList
    case invalidConsent
}
#endif


extension CodingUserInfoKey {

    static var locationHeaderKey: CodingUserInfoKey {
        // Force-unrapping it because it's never nil. See https://github.com/swiftlang/swift/issues/49302
        return CodingUserInfoKey(rawValue: "locationHeader")!
    }

}
