//
//  LoginViewModel.swift
//  Habitica
//
//  Created by Phillip Thelen on 25/12/2016.
//  Copyright © 2017 HabitRPG Inc. All rights reserved.
//

import ReactiveCocoa
import ReactiveSwift
import AppAuth
import AuthenticationServices
import Habitica_Models

func decode(jwtToken jwt: String) -> [String: Any] {
  let segments = jwt.components(separatedBy: ".")
  return decodeJWTPart(segments[1]) ?? [:]
}

func base64UrlDecode(_ value: String) -> Data? {
  var base64 = value
    .replacingOccurrences(of: "-", with: "+")
    .replacingOccurrences(of: "_", with: "/")

  let length = Double(base64.lengthOfBytes(using: String.Encoding.utf8))
  let requiredLength = 4 * ceil(length / 4.0)
  let paddingLength = requiredLength - length
  if paddingLength > 0 {
    let padding = "".padding(toLength: Int(paddingLength), withPad: "=", startingAt: 0)
    base64 += padding
  }
  return Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
}

func decodeJWTPart(_ value: String) -> [String: Any]? {
  guard let bodyData = base64UrlDecode(value),
    let json = try? JSONSerialization.jsonObject(with: bodyData, options: []), let payload = json as? [String: Any] else {
      return nil
  }

  return payload
}

class LoginViewModel: ObservableObject {
    weak var viewController: LoginTableViewController?
    private let userRepository = UserRepository()
    
    @Published var username: String = ""
    @Published var debouncedUsername: String = ""
    @Published var email: String = ""
    @Published var password: String = ""
    @Published var repeatPassword: String = ""
    @Published var showLoadingIndicator: Bool = false
    @Published var showUsernameView = false
    @Published var usernameValid: Bool?
    @Published var acceptedTerms: Bool = false
    @Published var usernameIssues: [String] = []
    
    private var socialLoginMethod: String?
    private var socialLoginAccessToken: String?
    
    var canSubmitUsername: Bool {
        return acceptedTerms && usernameValid == true && (
            socialLoginAccessToken == nil || !email.isEmpty
        )
    }
    @Published var needsEmailField: Bool = false
    
    init() {
        $username.debounce(for: 1, scheduler: DispatchQueue.main)
                    .assign(to: &$debouncedUsername)
    }

    private let googleLoginButtonPressedProperty = MutableProperty(())
    func googleLoginButtonPressed() {
        guard let authorizationEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth") else {
            return
        }
        guard let tokenEndpoint = URL(string: "https://www.googleapis.com/oauth2/v4/token") else {
            return
        }
        guard let redirectUrl = URL(string: Secrets.googleRedirectUrl) else {
            return
        }
        let configuration = OIDServiceConfiguration(authorizationEndpoint: authorizationEndpoint, tokenEndpoint: tokenEndpoint)

        let request = OIDAuthorizationRequest.init(configuration: configuration,
                                                   clientId: Secrets.googleClient,
                                                   scopes: [OIDScopeOpenID, OIDScopeProfile, OIDScopeEmail],
                                                   redirectURL: redirectUrl,
                                                   responseType: OIDResponseTypeCode,
                                                   additionalParameters: nil)

        // performs authentication request
        if let appDelegate = UIApplication.shared.delegate as? HabiticaAppDelegate {
            guard let viewController = self.viewController else {
                return
            }
            appDelegate.currentAuthorizationFlow = OIDAuthState.authState(byPresenting: request, presenting: viewController, callback: {[weak self] (authState, _) in
                if authState != nil {
                    self?.socialLoginMethod = "google"
                    self?.socialLoginAccessToken = authState?.lastTokenResponse?.accessToken
                    if let token = authState?.lastTokenResponse?.idToken {
                        let content = decode(jwtToken: token)
                        if let email = content["email"] as? String {
                            self?.email = email
                        } else {
                            self?.needsEmailField = true
                        }
                    }
                    self?.userRepository.login(userID: "", network: "google", accessToken: self?.socialLoginAccessToken ?? "", allowRegister: false)
                        .observeResult {[weak self] (result) in
                            switch result {
                            case .success(let response):
                                if response?.newUser == true {
                                    self?.prefillUsername()
                                    self?.showUsernameView = true
                                } else {
                                    self?.onSuccessfulLogin(false)
                                }
                            case .failure:
                                self?.viewController?.showError(L10n.Login.authenticationError)
                            }
                        }
                }
            })
        }
    }
    
    private let appleLoginButtonPressedProperty = MutableProperty(())
    func appleLoginButtonPressed() {
        guard let viewController = self.viewController else {
            return
        }
        let appleIDProvider = ASAuthorizationAppleIDProvider()
        let request = appleIDProvider.createRequest()
        request.requestedScopes = [.fullName, .email]
        
        let authorizationController = ASAuthorizationController(authorizationRequests: [request])
        authorizationController.delegate = viewController
        authorizationController.presentationContextProvider = viewController
        authorizationController.performRequests()
    }
    
    func performExistingAccountSetupFlows() {
        // Prepare requests for both Apple ID and password providers.
        guard let viewController = self.viewController else {
            return
        }
        let requests = [ASAuthorizationAppleIDProvider().createRequest(),
                        ASAuthorizationPasswordProvider().createRequest()]
        // Create an authorization controller with the given requests.
        let authorizationController = ASAuthorizationController(authorizationRequests: requests)
        authorizationController.delegate = viewController
        authorizationController.presentationContextProvider = viewController
        authorizationController.performRequests()
    }
    
    func performAppleLogin(identityToken: String, name: String) {
        let content = decode(jwtToken: identityToken)
        if let email = content["email"] as? String {
            self.email = email
        } else if email.isEmpty {
            needsEmailField = true
        }
        socialLoginMethod = "apple"
        socialLoginAccessToken = identityToken
        onNoValue(userRepository.loginApple(identityToken: identityToken, name: name, email: email, allowRegister: false)) {[weak self] in
            self?.viewController?.showError(L10n.Login.authenticationError)
        }.observeResult {[weak self] (result) in
            switch result {
            case .success(let response):
                if response == nil || response?.newUser == true {
                    self?.prefillUsername()
                    self?.showUsernameView = true
                } else {
                    self?.onSuccessfulLogin(false)
                }
            case .failure:
                self?.viewController?.showError(L10n.Login.authenticationError)
            }
        }
    }

    func onSuccessfulLogin(_ isNewUser: Bool) {
        userRepository.retrieveUser(forced: true)
            .on(value: { user in
                if let user = user {
                    UserManager.shared.syncTutorialSteps(from: user)
                }
            })
            .combineLatest(with: userRepository.retrieveGroupPlans())
            .observeCompleted {[weak self] in
                UserManager.shared.beginListening()
                self?.viewController?.showNextViewController(segueName: isNewUser ? "SetupSegue" : "MainSegue")
                self?.username = ""
                self?.email = ""
                self?.password = ""
                self?.showUsernameView = false
                self?.showLoadingIndicator = false
                self?.acceptedTerms = false
                self?.repeatPassword = ""
                
                let defaults = UserDefaults.standard
                if defaults.string(forKey: "chosenServer") == "production" {
                    defaults.removeObject(forKey: "customUrl")
                    defaults.set(false, forKey: "customUrlEnabled")
                }
        }
    }
    
    func verifyUsername(initial: Bool = false) {
        if username.count < 1 {
            self.usernameValid = nil
            usernameIssues = []
            return
        }
        userRepository.verifyUsername(username).observeResult { result in
            switch result {
            case .success(let response):
                if response?.isUsable == true {
                    self.usernameValid = true
                } else {
                    self.usernameValid = false
                    if initial {
                        self.username = ""
                    }
                }
                self.usernameIssues = response?.issues ?? []
            }
        }
    }
    
    func beginRegistration() {
        self.showLoadingIndicator = true
        onNoValue(userRepository.checkEmail(email)) {
            self.viewController?.showError(L10n.Login.authenticationError)
        }.on(completed: {
            self.showLoadingIndicator = false
        }).observeResult({ result in
            switch result {
            case .success(let response):
                if response?.valid == true {
                    self.prefillUsername()
                    self.showUsernameView = true
                } else {
                    self.viewController?.showError(response?.error ?? L10n.Login.emailInvalid)
                }
            case .failure:
                self.viewController?.showError(L10n.Login.authenticationError)
            }
        })
    }
    
    func completeRegistration() {
        self.showLoadingIndicator = true
        var responseSignal: Signal<LoginResponseProtocol?, Never>
        if socialLoginMethod == "apple" {
            responseSignal = userRepository.loginApple(identityToken: socialLoginAccessToken ?? "", name: "", email: email, allowRegister: true)
        } else if socialLoginMethod == "google" {
            responseSignal = userRepository.login(userID: "", network: "google", accessToken: socialLoginAccessToken ?? "", allowRegister: true)
        } else {
            responseSignal = userRepository.register(username: username, password: password, confirmPassword: repeatPassword, email: email)
        }
        if socialLoginMethod != nil {
            responseSignal = responseSignal.flatMap(.latest, { response in
                return self.userRepository.updateUsername(newUsername: self.username)
                    .flatMap(.latest, { _ in
                        self.userRepository.updateUser(key: "profile.name", value: self.username)
                    })
                    .map { _ in
                        return response
                    }.flatMapError { _ in
                        return SignalProducer.empty
                    }
            })
        }
        onNoValue(responseSignal) {
            self.showLoadingIndicator = false
            self.viewController?.showError(L10n.Login.authenticationError)
        }.observeResult { result in
                switch result {
                case .success(let response):
                    if response == nil {
                        return
                    }
                    self.onSuccessfulLogin(response?.newUser ?? true)
                case .failure:
                    self.showLoadingIndicator = false
                    self.viewController?.showError(L10n.Login.authenticationError)
                }
            }
    }
    
    func login() {
        self.showLoadingIndicator = true
        userRepository.login(username: email, password: password)
            .on(event: { _ in
                self.showLoadingIndicator = false
            })
            .observeResult { result in
                switch result {
                case .success(let response):
                    guard let response = response else {
                        self.viewController?.showError(L10n.Login.authenticationError)
                        return
                    }
                    self.onSuccessfulLogin(response.newUser)
                case .failure:
                    self.showLoadingIndicator = false
                    self.viewController?.showError(L10n.Login.authenticationError)
                }
            }
    }
    
    /// Rejected requests end without a value; runs `action` in that case so the user gets feedback.
    private func onNoValue<T, E>(_ signal: Signal<T, E>, _ action: @escaping () -> Void) -> Signal<T, E> {
        var receivedValue = false
        return signal.on(terminated: {
            if !receivedValue {
                action()
            }
        }, value: { _ in
            receivedValue = true
        })
    }

    func prefillUsername() {
        if email.isValidEmail() {
            username = String(email.split(separator: "@").first ?? "").replacing(/[\s+]/, with: "")
            if username.count > 20 {
                username = String(username[..<username.index(username.startIndex, offsetBy: 20)])
            }
            verifyUsername(initial: true)
        }
    }
}
