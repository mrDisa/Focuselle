import Foundation

enum WelcomeStep: Int, CaseIterable {
    case tour, interests, routine, goal, habits, reminders, preview

    var titleKey: String {
        switch self {
        case .tour: "welcomeTour"
        case .interests: "welcomeStart"
        case .routine: "welcomeRoutine"
        case .goal: "welcomeGoal"
        case .habits: "welcomeHabits"
        case .reminders: "welcomeReminders"
        case .preview: "welcomePreview"
        }
    }

    var symbol: String {
        switch self {
        case .tour: "list.bullet.rectangle"
        case .interests: "square.grid.2x2"
        case .routine: "sun.max"
        case .goal: "target"
        case .habits: "repeat"
        case .reminders: "bell"
        case .preview: "checkmark"
        }
    }
}

/// Only fields the onboarding actually replaces belong to this guard.
struct WelcomeSetupBaseline:Equatable {
    let interests:Set<String>
    let endMinutes:Int
    let window:Int
    let habits:[String]
    init(day:DayBook) {
        interests=day.interests;endMinutes=day.dayEndMinutes;window=day.window;habits=day.habitIDs ?? []
    }
}
struct WelcomeDraft {
    let baseline:WelcomeSetupBaseline
    var step: WelcomeStep = .tour
    var interests: Set<String>
    var endMinutes: Int
    var window: Int
    var goal = PersonalGoal(title: "", targetMinutes: 30)
    var habits: [String]
    var planned: Set<String> = []
    var linked: Set<String> = []

    init(day: DayBook) {
        baseline=WelcomeSetupBaseline(day:day)
        interests = day.interests
        endMinutes = day.dayEndMinutes
        window = day.window
        habits = day.habitIDs ?? []
    }

    var goalTitle: String { goal.title.trimmingCharacters(in: .whitespacesAndNewlines) }

    mutating func skip(day: DayBook) {
        switch step {
        case .tour, .reminders: break
        case .interests: interests = day.interests
        case .routine: endMinutes = day.dayEndMinutes; window = day.window
        case .goal: goal.title = ""; linked.removeAll()
        case .habits: habits = day.habitIDs ?? []; planned.removeAll(); linked.removeAll()
        case .preview: return
        }
        advance()
    }

    mutating func advance() {
        step = WelcomeStep(rawValue: step.rawValue + 1) ?? .preview
    }

    mutating func toggleHabit(_ id: String) {
        if habits.contains(id) {
            habits.removeAll { $0 == id }
            planned.remove(id)
            linked.remove(id)
        } else {
            habits.append(id)
        }
    }

    func suggestions(_ items: [Pastime]) -> [Pastime] {
        func rank(_ item: Pastime) -> Int {
            (interests.contains(item.category) ? 2 : 0) + (item.minutes <= window ? 1 : 0)
        }
        return items.sorted { rank($0) > rank($1) }
    }
}

extension AppState {
    @discardableResult
    func finishOnboarding(_ draft: WelcomeDraft, now: Date = .now,workspace:UUID?=nil) -> Bool {
        let generation=workspace ?? proWorkspaceGeneration
        guard storageReady,!dayError,draft.step == .preview,generation==proWorkspaceGeneration,
              draft.baseline==WelcomeSetupBaseline(day:day) else{return false}
        var book = day
        book.interests = draft.interests
        book.dayEndMinutes = draft.endMinutes
        book.window = draft.window
        book.habitIDs = draft.habits
        let existing = Set(book.plans(on: now).map { $0.item.id })
        for id in draft.habits {
            guard let item = pastimes.first(where: { $0.id == id }) else { continue }
            if draft.planned.contains(id), !existing.contains(id) {
                guard book.savePlan(ActivityPlan(item: item, day: LocalDay.string(now))) else { return false }
            }
            if !draft.goalTitle.isEmpty, draft.linked.contains(id), book.goalAssignments?[id] == nil {
                if book.goalAssignments == nil { book.goalAssignments = [:] }
                book.goalAssignments?[id] = draft.goal.id
            }
        }
        book.configured = true
        guard commitWelcomeDay(book,goal:draft.goalTitle.isEmpty ? nil:draft.goal,workspace:generation) else{return false}
        screen = .home
        closeOnboarding()
        return true
    }
}
