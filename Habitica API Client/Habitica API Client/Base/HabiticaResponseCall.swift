//
//  HabiticaResponseCall.swift
//  Habitica API Client
//
//  Created by Phillip Thelen on 07.03.18.
//  Copyright © 2018 HabitRPG Inc. All rights reserved.
//

import Foundation
import ReactiveSwift
import Habitica_Models

extension Notification.Name {
    public static let invalidCredentials = Notification.Name("InvalidCredentialsLogout")
}

public class HabiticaResponseCall<T: Any, C: Decodable>: AuthenticatedCall {
    
    public lazy var habiticaResponseSignal: Signal<HabiticaResponse<C>?, Never> = dataSignal.skipNil()
        .map({ [parse = type(of: self).parse, urlString = self.urlString] data in
            guard let response = parse(data) else {
                HabiticaServerConfig.setEtag(nil, for: urlString)
                UserDefaults.standard.removeObject(forKey: "etag\(urlString)")
                return nil
            }
            return response
        })
        .merge(with: errorDataSignal.map { _ -> HabiticaResponse<C>? in
            return nil
        })
        // Transport errors (offline, DNS) carry no data, so without this the signal would never emit
        .merge(with: errorSignal.map { _ -> HabiticaResponse<C>? in
            return nil
        })
        .take(first: 1)
        .on(value: {response in
            AuthenticatedCall.notificationListener?(response?.notifications)
        })
    
    static func parse(_ data: Data) -> HabiticaResponse<C>? {
        let decoder = JSONDecoder()
        decoder.setHabiticaDateDecodingStrategy()
        return try? decoder.decode(HabiticaResponse<C>.self, from: data)
    }
    
    override func setupErrorHandler() {
        let handler = customErrorHandler ?? AuthenticatedCall.errorHandler

        handler?.observe(
          signal: errorSignal.map { nsErr in
            ( NetworkError(
                message: nsErr.localizedDescription,
                url: "",
                code: nsErr.code
              ),
              []
            )
          }
        )
        
        handler?.observe(signal: serverErrorSignal.combineLatest(with: errorJsonSignal)
            .map({ [urlString = self.urlString] (error, json) -> (NetworkError, [String]) in
                var errors = [String]()
                if let jsonErrors = json["errors"] as? [[String: Any]] {
                    for jsonError in jsonErrors {
                        if let errorMessage = jsonError["message"] as? String {
                            errors.append(errorMessage)
                        }
                    }
                }
                if let message = json["message"] as? String {
                    errors.append(message)
                }

                if AuthenticatedCall.isLoggedOut(statusCode: error.code, json: json, messages: errors, urlString: urlString) {
                    // Add invalid_credentials to the errors array so NetworkErrorHandler can suppress it
                    errors.append("invalid_credentials")
                    NotificationCenter.default.post(name: .invalidCredentials, object: nil)
                }
                return (NetworkError(message: error.localizedDescription, url: (error.userInfo["url"] as? String) ?? "", code: error.code), errors)
            }))
    }
}

extension AuthenticatedCall {
    public static func isLoggedOut(statusCode: Int, json: [String: Any], messages: [String], urlString: String) -> Bool {
        // On these endpoints a 401 means a wrong password or no access, not a dead session
        let excludedPaths = ["/user/auth/update-password", "group-plans"]
        guard statusCode == 401, !excludedPaths.contains(where: { urlString.contains($0) }) else {
            return false
        }
        let text = ([json["error"] as? String ?? ""] + messages).joined(separator: "\n").lowercased()
        let reasons = ["invalid_credentials", "invalidcredentials", "missingauthheaders",
                       "missing authentication headers", "there is no account that uses those credentials"]
        return reasons.contains(where: { text.contains($0) })
    }
}
