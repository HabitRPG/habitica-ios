//
//  TaskFormViewModelTests.swift
//  HabiticaTests
//

import XCTest
@testable import Habitica
import Habitica_Models

class TaskFormViewModelTests: XCTestCase {
    private var viewModel: TaskFormViewModel!

    override func setUp() {
        super.setUp()
        viewModel = TaskFormViewModel()
    }

    override func tearDown() {
        viewModel = nil
        super.tearDown()
    }

    private func assertDefaults(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(viewModel.text, "", file: file, line: line)
        XCTAssertEqual(viewModel.notes, "", file: file, line: line)
        XCTAssertEqual(viewModel.priority, 1.0, file: file, line: line)
        XCTAssertEqual(viewModel.frequency, "daily", file: file, line: line)
        XCTAssertEqual(viewModel.stat, "str", file: file, line: line)
        XCTAssertEqual(viewModel.value, 0, file: file, line: line)
        XCTAssertTrue(viewModel.up, file: file, line: line)
        XCTAssertFalse(viewModel.down, file: file, line: line)
        XCTAssertEqual(viewModel.everyX, 1, file: file, line: line)
        XCTAssertNotNil(viewModel.startDate, file: file, line: line)
        XCTAssertEqual(viewModel.startDate?.timeIntervalSinceNow ?? -999, 0, accuracy: 5, file: file, line: line)
        XCTAssertNil(viewModel.dueDate, file: file, line: line)
        XCTAssertTrue(viewModel.selectedTags.isEmpty, file: file, line: line)
        XCTAssertEqual(viewModel.streak, 0, file: file, line: line)
        XCTAssertEqual(viewModel.counterUp, 0, file: file, line: line)
        XCTAssertEqual(viewModel.counterDown, 0, file: file, line: line)
        XCTAssertEqual([viewModel.monday, viewModel.tuesday, viewModel.wednesday, viewModel.thursday,
                        viewModel.friday, viewModel.saturday, viewModel.sunday], Array(repeating: true, count: 7), file: file, line: line)
        XCTAssertEqual(viewModel.daysOfMonth, [], file: file, line: line)
        XCTAssertEqual(viewModel.weeksOfMonth, [], file: file, line: line)
        XCTAssertEqual(viewModel.dayOrWeekMonth, "day", file: file, line: line)
        XCTAssertTrue(viewModel.checklistItems.isEmpty, file: file, line: line)
        XCTAssertTrue(viewModel.reminders.isEmpty, file: file, line: line)
        XCTAssertTrue(viewModel.isTaskEditable, file: file, line: line)
    }

    // MARK: - Create mode / defaults

    func testFreshViewModelHasCreateDefaults() {
        assertDefaults()
        XCTAssertTrue(viewModel.isCreating)
        XCTAssertEqual(viewModel.taskType, .habit)
        XCTAssertNil(viewModel.task)
        XCTAssertFalse(viewModel.isChallengeOwner)
        XCTAssertFalse(viewModel.showStatAllocation)
        XCTAssertFalse(viewModel.showTaskGraphs)
        XCTAssertNil(viewModel.onTaskDelete)
    }

    func testAssigningNilTaskKeepsDefaults() {
        viewModel.task = nil
        assertDefaults()
    }

    func testTaskWithAllOptionalFieldsNilFallsBackToDefaults() {
        let task = PreviewTask()
        task.priority = 1.0
        task.up = true
        viewModel.task = task
        // text/notes/frequency/attribute/startDate/duedate/weekRepeat are all nil
        assertDefaults()
    }

    func testResettingTaskToNilRestoresDefaults() {
        viewModel.task = makeHabit()
        viewModel.task = nil
        assertDefaults()
    }

    // MARK: - Edit mode per task type

    func testHabitFieldsAreLoaded() {
        let tag = MockTag()
        tag.id = "tag-1"
        let task = makeHabit()
        task.tags = [tag]
        viewModel.task = task

        XCTAssertEqual(viewModel.text, "Drink water")
        XCTAssertEqual(viewModel.notes, "8 glasses")
        XCTAssertEqual(viewModel.priority, 1.5)
        XCTAssertEqual(viewModel.stat, "con")
        XCTAssertFalse(viewModel.up)
        XCTAssertTrue(viewModel.down)
        XCTAssertEqual(viewModel.counterUp, 4)
        XCTAssertEqual(viewModel.counterDown, 2)
        XCTAssertEqual(viewModel.frequency, "weekly")
        XCTAssertEqual(viewModel.selectedTags.map { $0.id }, ["tag-1"])
        XCTAssertTrue(viewModel.task === task)
    }

    func testDailyFieldsAreLoaded() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let task = PreviewTask()
        task.type = "daily"
        task.frequency = "weekly"
        task.everyX = 3
        task.streak = 12
        task.startDate = start
        let week = TestWeekRepeat()
        week.monday = false
        week.wednesday = false
        week.sunday = false
        task.weekRepeat = week
        viewModel.task = task

        XCTAssertEqual(viewModel.frequency, "weekly")
        XCTAssertEqual(viewModel.everyX, 3)
        XCTAssertEqual(viewModel.streak, 12)
        XCTAssertEqual(viewModel.startDate, start)
        XCTAssertEqual([viewModel.monday, viewModel.tuesday, viewModel.wednesday, viewModel.thursday,
                        viewModel.friday, viewModel.saturday, viewModel.sunday],
                       [false, true, false, true, true, true, false])
        XCTAssertEqual(viewModel.dayOrWeekMonth, "day")
    }

    func testMonthlyDailyByDayOfMonth() {
        let task = PreviewTask()
        task.frequency = "monthly"
        task.daysOfMonth = [1, 15, 31]
        viewModel.task = task

        XCTAssertEqual(viewModel.daysOfMonth, [1, 15, 31])
        XCTAssertEqual(viewModel.weeksOfMonth, [])
        XCTAssertEqual(viewModel.dayOrWeekMonth, "day")
    }

    func testMonthlyDailyByWeekOfMonthSwitchesToWeekMode() {
        let task = PreviewTask()
        task.frequency = "monthly"
        task.weeksOfMonth = [0, 4]
        viewModel.task = task

        XCTAssertEqual(viewModel.weeksOfMonth, [0, 4])
        XCTAssertEqual(viewModel.dayOrWeekMonth, "week")
    }

    func testTodoFieldsAreLoadedAndChecklistAndRemindersAreDetachedCopies() {
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        let task = PreviewTask()
        task.type = "todo"
        task.duedate = due
        let item = DetachingChecklistItem(id: "c1", text: "Step 1", completed: true)
        task.checklist = [item]
        let reminder = DetachingReminder(id: "r1")
        task.reminders = [reminder]
        viewModel.task = task

        XCTAssertEqual(viewModel.dueDate, due)
        XCTAssertEqual(viewModel.checklistItems.count, 1)
        XCTAssertFalse(viewModel.checklistItems[0] === item, "checklist must use detached copies")
        XCTAssertEqual(viewModel.checklistItems[0].id, "c1")
        XCTAssertEqual(viewModel.checklistItems[0].text, "Step 1")
        XCTAssertTrue(viewModel.checklistItems[0].completed)
        XCTAssertEqual(viewModel.reminders.count, 1)
        XCTAssertFalse(viewModel.reminders[0] === reminder, "reminders must use detached copies")
        XCTAssertEqual(viewModel.reminders[0].id, "r1")

        // Editing the form copy must not touch the original task.
        viewModel.checklistItems[0].text = "Changed"
        XCTAssertEqual(item.text, "Step 1")
    }

    func testRewardValueIsLoaded() {
        let task = PreviewTask()
        task.type = "reward"
        task.value = 25
        viewModel.task = task
        XCTAssertEqual(viewModel.value, 25)
    }

    // MARK: - Value conversion edge cases

    func testFractionalValueIsTruncatedTowardZero() {
        let task = PreviewTask()
        task.value = 2.7
        viewModel.task = task
        XCTAssertEqual(viewModel.value, 2)

        task.value = -3.9
        viewModel.task = task
        XCTAssertEqual(viewModel.value, -3)
    }

    func testLargeValueIsConverted() {
        let task = PreviewTask()
        task.value = 1_000_000
        viewModel.task = task
        XCTAssertEqual(viewModel.value, 1_000_000)
    }

    func testTextIsCopiedVerbatimIncludingWhitespaceAndEmpty() {
        let task = PreviewTask()
        task.text = "  padded  \n"
        task.notes = ""
        viewModel.task = task
        XCTAssertEqual(viewModel.text, "  padded  \n")
        XCTAssertEqual(viewModel.notes, "")
    }

    func testNegativeAndZeroCountersAreCopied() {
        let task = PreviewTask()
        task.everyX = 0
        task.streak = -1
        task.priority = 0.1
        viewModel.task = task
        XCTAssertEqual(viewModel.everyX, 0)
        XCTAssertEqual(viewModel.streak, -1)
        XCTAssertEqual(viewModel.priority, 0.1)
    }

    // MARK: - Editability

    func testChallengeTaskIsNotEditable() {
        let task = PreviewTask()
        task.challengeID = "challenge"
        viewModel.task = task
        XCTAssertFalse(viewModel.isTaskEditable)
    }

    func testGroupTaskIsNotEditable() {
        let task = PreviewTask()
        task.groupID = "group"
        viewModel.task = task
        XCTAssertFalse(viewModel.isTaskEditable)
    }

    func testChallengeOwnerSetBeforeTaskCanEditChallengeTask() {
        // Order used by TaskFormView: challengeTaskDelegate (owner) first, then editedTask.
        viewModel.isChallengeOwner = true
        let task = PreviewTask()
        task.challengeID = "challenge"
        viewModel.task = task
        XCTAssertTrue(viewModel.isTaskEditable)
    }

    func testChallengeOwnerSetAfterTaskCanEditChallengeTask() {
        let task = PreviewTask()
        task.challengeID = "challenge"
        viewModel.task = task
        XCTAssertFalse(viewModel.isTaskEditable)

        viewModel.isChallengeOwner = true
        XCTAssertTrue(viewModel.isTaskEditable)

        viewModel.isChallengeOwner = false
        XCTAssertFalse(viewModel.isTaskEditable)
    }

    func testChallengeOwnerFlagWithoutTaskStaysEditable() {
        viewModel.isChallengeOwner = true
        XCTAssertTrue(viewModel.isTaskEditable)
        viewModel.isChallengeOwner = false
        XCTAssertTrue(viewModel.isTaskEditable)
    }

    func testSwitchingFromChallengeTaskToOwnTaskBecomesEditable() {
        let challengeTask = PreviewTask()
        challengeTask.challengeID = "challenge"
        viewModel.task = challengeTask
        XCTAssertFalse(viewModel.isTaskEditable)

        viewModel.task = PreviewTask()
        XCTAssertTrue(viewModel.isTaskEditable)
    }

    // MARK: - Reassignment

    func testReassigningTaskOverwritesPreviousValues() {
        viewModel.task = makeHabit()
        let other = PreviewTask()
        other.text = "Other"
        other.priority = 2
        viewModel.task = other

        XCTAssertEqual(viewModel.text, "Other")
        XCTAssertEqual(viewModel.notes, "")
        XCTAssertEqual(viewModel.priority, 2)
        XCTAssertEqual(viewModel.stat, "str")
        XCTAssertEqual(viewModel.counterUp, 0)
        XCTAssertTrue(viewModel.selectedTags.isEmpty)
    }

    func testReassigningFromWeekOfMonthTaskResetsDayOrWeekMonth() {
        let weekTask = PreviewTask()
        weekTask.frequency = "monthly"
        weekTask.weeksOfMonth = [1]
        viewModel.task = weekTask
        XCTAssertEqual(viewModel.dayOrWeekMonth, "week")

        let dayTask = PreviewTask()
        dayTask.frequency = "monthly"
        dayTask.daysOfMonth = [10]
        viewModel.task = dayTask
        XCTAssertEqual(viewModel.dayOrWeekMonth, "day")
    }

    func testUserEditsArePlainPublishedValues() {
        viewModel.task = makeHabit()
        viewModel.text = "Edited"
        viewModel.up = true
        XCTAssertEqual(viewModel.text, "Edited")
        XCTAssertTrue(viewModel.up)
        // The view model never writes back into the task itself.
        XCTAssertEqual(viewModel.task?.text, "Drink water")
        XCTAssertFalse(viewModel.task?.up ?? true)
    }

    // MARK: - Helpers

    private func makeHabit() -> PreviewTask {
        let task = PreviewTask()
        task.type = "habit"
        task.text = "Drink water"
        task.notes = "8 glasses"
        task.priority = 1.5
        task.attribute = "con"
        task.up = false
        task.down = true
        task.counterUp = 4
        task.counterDown = 2
        task.frequency = "weekly"
        return task
    }
}

private class TestWeekRepeat: WeekRepeatProtocol {
    var monday = true
    var tuesday = true
    var wednesday = true
    var thursday = true
    var friday = true
    var saturday = true
    var sunday = true
}

private class DetachingChecklistItem: ChecklistItemProtocol {
    var isValid: Bool = true
    var isManaged: Bool = false
    var id: String?
    var text: String?
    var completed: Bool

    init(id: String?, text: String?, completed: Bool) {
        self.id = id
        self.text = text
        self.completed = completed
    }

    func detached() -> ChecklistItemProtocol {
        return DetachingChecklistItem(id: id, text: text, completed: completed)
    }
}

private class DetachingReminder: ReminderProtocol {
    var isValid: Bool = true
    var isManaged: Bool = false
    var id: String?
    var startDate: Date?
    var time: Date?
    var task: TaskProtocol?

    init(id: String?) {
        self.id = id
    }

    func detached() -> ReminderProtocol {
        return DetachingReminder(id: id)
    }
}
