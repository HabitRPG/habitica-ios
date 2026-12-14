//
//  TaskRepository.swift
//  Habitica
//
//  Created by Phillip Thelen on 14.02.18.
//  Copyright © 2018 HabitRPG Inc. All rights reserved.
//

import Foundation
import ReactiveSwift
import Habitica_Models
import Habitica_API_Client
import Habitica_Database

enum UserQuestStatus {
    case noQuest
    case questCollect
    case questBoss
    case questUnknown
}

class TaskRepository: BaseRepository<TaskLocalRepository> {
    
    static var currentUserQuestStatus: UserQuestStatus = .noQuest
    static var currentQuestKey: String?
    var feedback: RepositoryFeedback = AppRepositoryFeedback.shared
    var questStatus: () -> UserQuestStatus = { TaskRepository.currentUserQuestStatus }
    
    func retrieveTasks(dueOnDay: Date? = nil) -> Signal<[TaskProtocol]?, Never> {
        let call = RetrieveTasksCall(dueOnDay: dueOnDay)
        
        return call.arraySignal.on(value: {[weak self] tasks in
            if let tasks = tasks, dueOnDay == nil {
                self?.localRepository.save(userID: self?.currentUserId, tasks: tasks)
            }
        })
    }
    
    func retrieveCompletedTodos() -> Signal<[TaskProtocol]?, Never> {
        let call = RetrieveTasksCall(type: "completedTodos")
        
        return call.arraySignal.on(value: {[weak self] tasks in
            if let tasks = tasks {
                self?.localRepository.save(userID: self?.currentUserId, tasks: tasks, removeCompletedTodos: true)
            }
        })
    }
    
    func clearCompletedTodos() -> Signal<[TaskProtocol]?, Never> {
        let call = ClearCompletedTodosCall()
        
        return call.arraySignal
    }
    
    func getTasks(predicate: NSPredicate, sortKey: String = "order") -> SignalProducer<ReactiveResults<[TaskProtocol]>, ReactiveSwiftRealmError> {
        return currentUserIDProducer.skipNil().flatMap(.latest, {[weak self] (userID) in
            return self?.localRepository.getTasks(userID: userID, predicate: predicate, sortKey: sortKey) ?? SignalProducer.empty
        })
    }
    
    func getTasks(type: TaskType) -> SignalProducer<ReactiveResults<[TaskProtocol]>, ReactiveSwiftRealmError> {
        var predicate = NSPredicate(format: "type == %@", type.rawValue)
        if type == .todo {
            predicate = NSPredicate(format: "type == 'todo' && completed == false")
        }
        return getTasks(predicate: predicate)
    }
    
    func getDueTasks() -> SignalProducer<ReactiveResults<[TaskProtocol]>, ReactiveSwiftRealmError> {
        return currentUserIDProducer.skipNil().flatMap(.latest, {[weak self] (userID) in
            return self?.localRepository.getTasks(userID: userID,
                                                  predicate: NSPredicate(format: "(type == 'daily' && isDue == true) || (type == 'todo' && completed == false)"),
                                                  sortKey: "order") ?? SignalProducer.empty
        })
    }
    
    func getTags() -> SignalProducer<ReactiveResults<[TagProtocol]>, ReactiveSwiftRealmError> {
        return currentUserIDProducer.skipNil().flatMap(.latest, {[weak self] (userID) in
            return self?.localRepository.getTags(userID: userID) ?? SignalProducer.empty
        })
    }
    
    func save(_ tasks: [TaskProtocol], order: [String: [String]]) {
        localRepository.save(userID: currentUserId, tasks: tasks, order: order)
    }
    
    func save(task: TaskProtocol) {
        localRepository.save(userID: currentUserId, task: task)
    }
        
    func score(task: TaskProtocol, direction: TaskScoringDirection) -> Signal<TaskResponseProtocol?, Never> {
            if !task.isValid {
                return Signal.empty
            }
            feedback.haptic(.tap)
            
            let scoreCall = ScoreTaskCall(task: task, direction: direction)
            let scoreSignal = scoreCall.objectSignal
            
            let userId = AuthenticationManager.shared.currentUserId ?? ""
            // Starts with nil, so a score result is never dropped when no stats are stored yet
            let statsProducer = localRepository.getUserStats(id: userId)
                .map { Optional($0) }
                .flatMapError { _ -> SignalProducer<StatsProtocol?, Never> in
                    return SignalProducer.empty
                }
                .prefix(value: nil)
            
            let combinedSignal = scoreSignal.withLatest(from: statsProducer)
            
            return combinedSignal.on(value: {[weak self] (taskResponse, stats) in
                guard let response = taskResponse else {
                    return
                }
                if !task.isValid {
                    return
                }
                guard let stats = stats else {
                    // The local update needs stored stats; refetch so tasks and stats match the server
                    UserRepository().retrieveUser(withTasks: true, forced: true).observeCompleted {}
                    return
                }

                let healthDiff = (response.health ?? 0) - stats.health
                let magicDiff = (response.magic ?? 0) - stats.mana
                var expDiff = (response.experience ?? 0) - stats.experience
                if stats.level < (response.level ?? 0) {
                    self?.feedback.showLevelUp()
                    
                    expDiff = stats.toNextLevel - stats.experience + (response.experience ?? 0)
                    // score response lacks toNextLevel, so fetch the user to get the new target
                    UserRepository().retrieveUser(withTasks: false, forced: true).observeCompleted {}
                }
                let goldDiff = (response.gold ?? 0) - stats.gold
                let questDamage = (response.temp?.quest?.progressDelta ?? 0)
                
                if let taskId = task.id {
                    self?.localRepository.update(taskID: taskId, userID: self?.currentUserId ?? "", stats: stats, direction: direction, response: response)
                }
                if task.type == "reward" {
                    let formatter = NumberFormatter()
                    formatter.minimumFractionDigits = 0
                    formatter.maximumFractionDigits = 2
                    self?.feedback.showToast(L10n.buyReward(task.text ?? "", formatter.string(from: NSNumber(value: task.value)) ?? ""), color: .green, delay: 0)
                } else if [healthDiff, magicDiff, goldDiff, questDamage].contains(where: { $0 != 0 }) && (response.level ?? 0) > 0 {
                    let questDamageToShow: Float = {
                        switch self?.questStatus() ?? .noQuest {
                        case .questBoss:
                            return questDamage
                        default:
                            return 0
                        }
                    }()
                    
                    self?.feedback.showScoreChange(ScoreChange(health: healthDiff, mana: magicDiff, experience: expDiff, gold: goldDiff, questDamage: questDamageToShow))
                }
                if let drop = response.temp?.drop {
                    self?.feedback.showToast(drop.dialog ?? "You found a \(drop.key ?? "")", color: .gray, delay: 0)
                }
                if self?.questStatus() == .questCollect, let questItemsFound = response.temp?.quest?.collection, questItemsFound > 0 {
                    self?.feedback.showToast(questItemsFound == 1 ? L10n.oneQuestItemFound : L10n.questItemsFound(questItemsFound), color: .gray, delay: 0)
                }
            }).map({ (response, _) in
                return response
            })
    }
    
    func score(checklistItem: ChecklistItemProtocol, task: TaskProtocol) -> Signal<TaskProtocol?, Never> {
        let call = ScoreChecklistItem(item: checklistItem, task: task)
        
        return call.objectSignal.on(value: {[weak self] task in
                if let task = task {
                    self?.localRepository.save(userID: self?.currentUserId, task: task)
                }
            })
    }
    
    func getNewTask() -> TaskProtocol {
        return localRepository.getNewTask()
    }
    
    func getNewTag(id: String? = nil) -> TagProtocol {
        return localRepository.getNewTag(id: id)
    }
    
    func getNewChecklistItem() -> ChecklistItemProtocol {
        return localRepository.getNewChecklistItem()
    }
    
    func getNewReminder() -> ReminderProtocol {
        return localRepository.getNewReminder()
    }
    
    func getEditableTask(id: String) -> TaskProtocol? {
        return localRepository.getEditableTask(id: id)
    }
    
    func getEditableTag(id: String) -> TagProtocol? {
        return localRepository.getEditableTag(id: id)
    }
    
    func createTask(_ task: TaskProtocol) -> Signal<TaskProtocol?, Never> {
        localRepository.save(userID: currentUserId, task: task)
        localRepository.setTaskSyncing(userID: currentUserId, task: task, isSyncing: true)
        
        let call = CreateTaskCall(task: task)
        Signal.merge(call.errorSignal, call.serverErrorSignal).observeValues({[weak self] _ in
            self?.localRepository.setTaskSyncing(userID: self?.currentUserId, task: task, isSyncing: false)
        })
        
        return call.objectSignal.on(value: {[weak self] returnedTask in
            if let returnedTask = returnedTask {
                let adjustedTask = returnedTask
                adjustedTask.isNewTask = false
                adjustedTask.isSynced = true
                
                self?.localRepository.save(userID: self?.currentUserId, task: returnedTask)
            }
            
            let defaults = UserDefaults.standard
            if !Calendar.current.isDateInToday(Date(timeIntervalSince1970: defaults.double(forKey: "last_task_create_report"))) {
                HabiticaAnalytics.shared.log("task created", withEventProperties: [:])
                defaults.set(Date().timeIntervalSince1970, forKey: "last_task_create_report")
            }
        })
    }
    
    func createChallengeTask(challengeID: String, task: TaskProtocol) -> Signal<TaskProtocol?, Never> {
        return CreateChallengeTaskCall(challengeID: challengeID, task: task).objectSignal
    }
    
    func createTasks(_ tasks: [TaskProtocol]) -> Signal<[TaskProtocol]?, Never> {
        let call = CreateTasksCall(tasks: tasks)
        return call.arraySignal
    }
    
    func updateTask(_ task: TaskProtocol) -> Signal<TaskProtocol?, Never> {
        localRepository.save(userID: currentUserId, task: task)
        localRepository.setTaskSyncing(userID: currentUserId, task: task, isSyncing: true)
        let call = UpdateTaskCall(task: task)
        
        Signal.merge(call.errorSignal, call.serverErrorSignal).observeValues({[weak self] _ in
            self?.localRepository.setTaskSyncing(userID: self?.currentUserId, task: task, isSyncing: false)
        })
        return call.objectSignal.on(value: {[weak self]returnedTask in
            if let returnedTask = returnedTask {
                returnedTask.order = task.order
                self?.localRepository.save(userID: self?.currentUserId, task: returnedTask)
            }
        })
    }
    
    func syncTask(_ task: TaskProtocol) -> Signal<TaskProtocol?, Never> {
        if task.isNewTask {
            return self.createTask(task)
        } else {
            return self.updateTask(task)
        }
        
    }
    
    func deleteTask(_ task: TaskProtocol) -> Signal<EmptyResponseProtocol?, Never> {
        if !task.isValid {
            return Signal.empty
        }
        
        let call = DeleteTaskCall(task: task)
        
        call.httpResponseSignal.observeValues {[weak self] (response) in
            if response.statusCode == 200, task.isValid {
                self?.localRepository.deleteTask(task)
            }
        }
        return call.objectSignal
    }
    
    func createTag(_ tag: TagProtocol) -> Signal<TagProtocol?, Never> {
        let localID = tag.id
        let order = tag.order
        if localID?.isEmpty == false {
            localRepository.save(userID: currentUserId, tag: tag)
        }
        let call = CreateTagCall(tag: tag)

        Signal.merge(call.errorSignal, call.serverErrorSignal).observeValues {[weak self] _ in
            if let self = self, let localID = localID, !localID.isEmpty {
                self.localRepository.deleteTag(self.localRepository.getNewTag(id: localID))
            }
        }
        return call.objectSignal.on(value: {[weak self]returnedTag in
            if let returnedTag = returnedTag, let self = self {
                returnedTag.order = order
                if let localID = localID, !localID.isEmpty {
                    if self.localRepository.getEditableTag(id: localID) == nil {
                        return
                    }
                    if returnedTag.id != localID {
                        self.localRepository.deleteTag(self.localRepository.getNewTag(id: localID))
                    }
                }
                self.localRepository.save(userID: self.currentUserId, tag: returnedTag)
            }
        })
    }
    
    func updateTag(_ tag: TagProtocol) -> Signal<TagProtocol?, Never> {
        let order = tag.order
        if !tag.isManaged {
            localRepository.save(userID: currentUserId, tag: tag)
        }
        let call = UpdateTagCall(tag: tag)

        return call.objectSignal.on(value: {[weak self]returnedTag in
            if let returnedTag = returnedTag {
                returnedTag.order = order
                self?.localRepository.save(userID: self?.currentUserId, tag: returnedTag)
            }
        })
    }
    
    func deleteTag(_ tag: TagProtocol) -> Signal<EmptyResponseProtocol?, Never> {
        let call = DeleteTagCall(tag: tag)
        localRepository.deleteTag(tag)
        return call.objectSignal
    }
    
    func moveTask(_ task: TaskProtocol, toPosition: Int) -> Signal<[String]?, Never> {
        let call = MoveTaskCall(task: task, toPosition: toPosition)
        
        return call.arraySignal.on(value: {[weak self] taskOrder in
            if let taskType = task.type, let taskOrder = taskOrder {
                self?.localRepository.updateTaskOrder(taskType: taskType, order: taskOrder)
            }
        })
    }
    
    func fixTaskOrder(movedTask: TaskProtocol, toPosition: Int) {
        localRepository.fixTaskOrder(movedTask: movedTask, toPosition: toPosition)
    }
    
    func getReminders() -> SignalProducer<ReactiveResults<[ReminderProtocol]>, ReactiveSwiftRealmError> {
        return currentUserIDProducer.skipNil().flatMap(.latest, {[weak self] (userID) in
            return self?.localRepository.getReminders(userID: userID) ?? SignalProducer.empty
        })
    }
    
    func getChallengeTasks(id challengeID: String) -> SignalProducer<ReactiveResults<[TaskProtocol]>, ReactiveSwiftRealmError> {
        return currentUserIDProducer.skipNil().flatMap(.latest, {[weak self] (userID) in
            return self?.localRepository.getTasks(userID: userID,
                                                  predicate: NSPredicate(format: "challengeID == %@", challengeID),
                                                  sortKey: "order") ?? SignalProducer.empty
        })
    }
    
    func unlinkAllTasks(challengeID: String, keepOption: String) -> Signal<[TaskProtocol]?, Never> {
        let call = UnlinkAllTasksCall(challengeID: challengeID, keepOption: keepOption)
        return call.objectSignal.flatMap(.latest) {[weak self] _ in
            return self?.retrieveTasks() ?? Signal.empty
        }
    }

    func unlinkOneTask(task: TaskProtocol, keepOption: String) -> Signal<[TaskProtocol]?, Never> {
        let call = UnlinkOneTaskCall(taskID: task.id ?? "", keepOption: keepOption)
        return call.objectSignal.flatMap(.latest) {[weak self] _ -> Signal<[TaskProtocol]?, Never> in
            if keepOption == "remove" {
                self?.localRepository.deleteTask(task)
            }
            return self?.retrieveTasks() ?? Signal.empty
        }
    }
}
