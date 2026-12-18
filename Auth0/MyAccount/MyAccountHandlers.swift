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
            let context = DecodingError.Context(codingPath: [ConsentCodingKey("consents")],
                                                debugDescription: "Expected an object with a \"consents\" array.")
            return callback(.failure(MyAccountError(cause: DecodingError.dataCorrupted(context))))
        }
        var consents: [Consent] = []
        for (index, item) in items.enumerated() {
            guard let consent = Consent(json: item) else {
                let context = DecodingError.Context(codingPath: [ConsentCodingKey("consents"), ConsentCodingKey(index)],
                                                    debugDescription: "Invalid consent at index \(index)\(describeId(of: item)).")
                return callback(.failure(MyAccountError(cause: DecodingError.dataCorrupted(context))))
            }
            consents.append(consent)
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
            let id = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]).flatMap { describeId(of: $0) } ?? ""
            let context = DecodingError.Context(codingPath: [], debugDescription: "Invalid consent\(id).")
            return callback(.failure(MyAccountError(cause: DecodingError.dataCorrupted(context))))
        }
        callback(.success(consent))
    } catch let error as MyAccountError {
        callback(.failure(error))
    } catch {
        callback(.failure(MyAccountError(cause: error)))
    }
}

private func describeId(of json: [String: Any]) -> String {
    guard let id = json["id"] as? String else { return "" }
    return " (id: \(id))"
}

private struct ConsentCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(_ string: String) {
        self.stringValue = string
        self.intValue = nil
    }

    init(_ int: Int) {
        self.stringValue = "Index \(int)"
        self.intValue = int
    }

    init?(stringValue: String) { self.init(stringValue) }

    init?(intValue: Int) { self.init(intValue) }
}
#endif


extension CodingUserInfoKey {

    static var locationHeaderKey: CodingUserInfoKey {
        // Force-unrapping it because it's never nil. See https://github.com/swiftlang/swift/issues/49302
        return CodingUserInfoKey(rawValue: "locationHeader")!
    }

}
