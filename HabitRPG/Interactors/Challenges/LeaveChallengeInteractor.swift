//
//  LeaveChallengeInteractor.swift
//  Habitica
//
//  Created by Phillip Thelen on 06/03/2017.
//  Copyright © 2017 HabitRPG Inc. All rights reserved.
//

import UIKit
import ReactiveSwift
import Habitica_Models

class LeaveChallengeInteractor: Interactor<ChallengeProtocol, Bool> {
    weak var presentingController: UIViewController?

    private let socialRepository: SocialRepository
    private let taskRepository: TaskRepository

    init(presentingViewController: UIViewController, socialRepository: SocialRepository = SocialRepository(), taskRepository: TaskRepository = TaskRepository()) {
        self.presentingController = presentingViewController
        self.socialRepository = socialRepository
        self.taskRepository = taskRepository
    }

    override func configure(signal: Signal<ChallengeProtocol, NSError>) -> Signal<Bool, NSError> {
        return signal.flatMap(.concat) {[weak self] challenge -> Signal<(Bool, Bool, ChallengeProtocol), NSError> in
            let (signal, observer) = Signal<(Bool, Bool, ChallengeProtocol), NSError>.pipe()
            self?.createConfirmationAlert(challenge: challenge, observer: observer)
            // Each prompt has exactly one answer; completing lets .concat move on to the next prompt
            return signal.take(first: 1)
            }.filter { (shouldLeave, _, _) in
                return shouldLeave
            }.flatMap(.merge) {[weak self] (_, keepTasks, challenge) -> Signal<Bool, NSError> in
                let challengeID = challenge.id ?? ""
                return self?.socialRepository.leaveChallenge(challengeID: challengeID, keepTasks: keepTasks)
                    .flatMap(.latest, { _ in
                        return (self?.taskRepository.retrieveTasks() ?? Signal.empty)
                    })
                    .map({ (_) in
                        return false
                    })
                    .promoteError() ?? Signal.empty
        }
    }

    // internal so tests can answer the prompt without presenting it
    func createConfirmationAlert(challenge: ChallengeProtocol, observer: Signal<(Bool, Bool, ChallengeProtocol), NSError>.Observer) {
        makeConfirmationAlert(challenge: challenge, observer: observer).show()
    }

    func makeConfirmationAlert(challenge: ChallengeProtocol, observer: Signal<(Bool, Bool, ChallengeProtocol), NSError>.Observer) -> HabiticaAlertController {
        let alert = HabiticaAlertController(title: L10n.leaveChallengeTitle,
                                      message: L10n.leaveChallengePrompt)
        alert.addAction(title: L10n.leaveAndKeepTasks, handler: { (_) in
            observer.send(value: (true, true, challenge))
        })
        alert.addAction(title: L10n.leaveAndDeleteTasks, style: .destructive, handler: { (_) in
            observer.send(value: (true, false, challenge))
        })
        alert.addCloseAction { _ in
            observer.send(value: (false, false, challenge))
        }
        return alert
    }
}
