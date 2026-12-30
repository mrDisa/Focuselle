import Foundation

@main
struct ReportRangeTests {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let t = ISO8601DateFormatter().date(from: "2026-11-02T18:00:00Z")!
        func range(_ period: ReportPeriod) -> ReportRange {
            .make(period: period, now: t, customStart: t, customEnd: t, calendar: calendar)
        }
        precondition(range(.today).count == 1 && range(.sevenDays).count == 7 && range(.thirtyDays).count == 30)
        let week = range(.sevenDays)
        precondition(week.days.count == 7 && week.contains(day: "2026-10-27") && !week.contains(day: "2026-10-26"))
        precondition(week.interval.duration == 7 * 86400 + 3600, "Day ranges must respect the DST transition")
        let keys = week.dayKeys
        precondition(keys.first == "2026-10-27" && keys.last == "2026-11-02")
        // The native history can now use a half-open date interval for actual
        // timestamps, and a captured string range for date-only records.
        // Match both at every boundary, including the 25-hour DST day.
        let bounds = week.interval
        for offset in stride(from: -3600.0, through: bounds.duration + 3600, by: 300) {
            let stamp = bounds.start.addingTimeInterval(offset)
            let key = LocalDay.string(stamp, timeZone: calendar.timeZone)
            precondition(keys.contains(key) == week.contains(day: key))
            precondition(keys.contains(key) == (stamp >= bounds.start && stamp < bounds.end))
        }
        let empty = ReportRange(start: week.end, end: week.start, calendar: calendar).dayKeys
        precondition(!empty.contains("2026-10-31"), "Reversed raw ranges cannot trap")

        let first = calendar.date(byAdding: .day, value: -2, to: t)!
        let custom = ReportRange.make(period: .custom, now: t, customStart: first, customEnd: t, calendar: calendar)
        precondition(custom.count == 3 && custom.days.count == 3 && custom.contains(day: "2026-10-31"))
        let reversed = ReportRange.make(period: .custom, now: t, customStart: t, customEnd: first, calendar: calendar)
        precondition(custom == reversed)
        let currentWindow=GoalPlanHistoryWindow(plans:[],range:week,now:t,calendar:calendar)
        precondition(currentWindow.cells.count==91 && currentWindow.visibleEnd==calendar.startOfDay(for:t))
        let historicEnd=calendar.date(byAdding:.month,value:-8,to:t)!
        let historic=ReportRange.make(period:.custom,now:t,customStart:historicEnd,customEnd:historicEnd,calendar:calendar)
        let historicWindow=GoalPlanHistoryWindow(plans:[],range:historic,now:t,retainedAnchor:currentWindow.anchor,calendar:calendar)
        precondition(historicWindow.cells.contains{LocalDay.string($0.date,timeZone:calendar.timeZone)==LocalDay.string(historicEnd,timeZone:calendar.timeZone)})
        precondition(historicWindow.visibleEnd<t && historicWindow.cells.count==91)
        let inside=historicWindow.cells[24].date
        let clickedDay=ReportRange.make(period:.custom,now:t,customStart:inside,customEnd:inside,calendar:calendar)
        let retained=GoalPlanHistoryWindow(plans:[],range:clickedDay,now:t,retainedAnchor:historicWindow.anchor,calendar:calendar)
        precondition(retained.anchor==historicWindow.anchor && retained.cells.first?.date==historicWindow.cells.first?.date,"Clicking a day keeps the visible heatmap")
        let returned=GoalPlanHistoryWindow(plans:[],range:week,now:t,retainedAnchor:historicWindow.anchor,calendar:calendar)
        precondition(returned.visibleEnd==currentWindow.visibleEnd)
        var ledger = ActivityLedger()
        ledger.days["2026-10-31"] = ActivityDay(applications: ["test.editor": 600])
        ledger.days["2026-11-02"] = ActivityDay(applications: ["test.editor": 1200])
        let activity = ledger.summary(dates: custom.days, calendar: calendar)
        precondition(activity.total.applications["test.editor"] == 1800 && activity.entries.count == 3 && activity.entries[1].day == nil)
        let session = FocusSession(id: "one", startedAt: first, endedAt: first, focusSeconds: 300, status: "completed", localDay: "2026-10-31", timeZoneID: calendar.timeZone.identifier)
        let focus = FocusInsights(sessions: [session], endingAt: custom.end, count: custom.count, calendar: calendar)
        precondition(focus.totalSeconds == 300 && focus.days.count == 3)
        let goal = PersonalGoal(title: "Goal")
        let sample = GoalActivitySegment(goalID: goal.id, bundleID: "test.editor", start: first, end: first.addingTimeInterval(600))
        precondition(GoalProgress(goal: goal, tasks: [], sessions: [], activity: [sample], now: t, calendar: calendar, reporting: custom).seconds == 600)
        precondition(GoalProgress(goal: goal, tasks: [], sessions: [], activity: [sample], now: t, calendar: calendar, reporting: range(.today)).seconds == 0)
        func plan(_ day: String, _ seconds: Double, id: String = "english") -> DailyGoalPlan {
            DailyGoalPlan(day: day, goalID: id, title: id, targetSeconds: 600, seconds: seconds)
        }
        let plans = [plan("2026-10-29", 500), plan("2026-10-31", 600),
                     plan("2026-11-02", 1200), plan("2026-11-02", 0, id: "reading")]
        let today = GoalPlanSummary(plans: plans, range: range(.today))
        precondition(today.score == 0.5 && today.completed == 1 && today.count == 2)
        precondition(today.remaining == 600 && today.seconds == 1200)
        let period = GoalPlanSummary(plans: plans, range: custom)
        precondition(period.score == 0.75 && period.completed == 1 && period.count == 2)
        precondition(period.byGoal["english"]?.reduce(0) { $0 + $1.seconds } == 1800)
        precondition(period.byGoal["reading"]?.count == 1)
        precondition(period.seconds == 1800 && GoalPlanSummary(plans: [], range: custom).score == nil)
        var changed = plan("2026-10-27", 0)
        changed.targetSeconds = 900
        let snapshots = [changed, plan("2026-10-26", 999), plan("2026-11-03", 999)] + plans.reversed()
        let weekly = GoalPlanSummary(plans: snapshots, range: week)
        let english = weekly.week(for: "english")!
        precondition(english.days.map(\.date) == week.days && english.recorded == 4 && english.hasTrend)
        precondition(english.days[0].plan?.seconds == 0 && english.days[1].plan == nil)
        precondition(english.days.last?.plan?.seconds == 1200 && english.peak == 1200)
        precondition(english.target == 2700 && english.actual == 2300, "Sum historical targets and uncapped actuals only on recorded days")
        let single = weekly.week(for: "reading")!
        precondition(!single.hasTrend && single.recorded == 1 && single.target == 600 && single.actual == 0)
        let absent = weekly.week(for: "missing")!
        precondition(!absent.hasTrend && absent.recorded == 0 && absent.days.allSatisfy { $0.plan == nil })
        precondition(today.week(for: "english") == nil && period.week(for: "english") == nil)
        print("PASS weekly goal trends, DST, target changes, extra time, missing days, zero and single records")
        print("PASS: shared today/7/30/custom range, inclusive dates, DST, matching focus/activity/goal intervals, missing coverage")
    }
}
