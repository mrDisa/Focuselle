import Foundation

@main
struct FocusTimerTests {
    static func main() {
        var timer = FocusTimer()
        timer.toggle(now: 100)
        precondition(!timer.refresh(now: 160))
        precondition(timer.remaining == 1440)
        timer.toggle(now: 170)
        precondition(!timer.isRunning && timer.remaining == 1430)
        _ = timer.refresh(now: 5000)
        precondition(timer.remaining == 1430, "Paused time must not count")
        timer.toggle(now: 5000)
        precondition(timer.refresh(now: 6430))
        precondition(!timer.refresh(now: 6500), "Completion must fire only once")
        precondition(!timer.isRunning && timer.remaining == 0)
        timer.reset()
        precondition(timer.remaining == 1500)
        timer.select(.shortBreak, minutes: 5)
        precondition(timer.duration == 300 && timer.remaining == 300)
        timer.toggle(now: 7000)
        timer.reset()
        precondition(!timer.isRunning && !timer.refresh(now: 9000))
        for pomodoro in [false,true] {
            for activity in [false,true] {
                let route=WorkspaceIntervalPresentation.resolve(hasPomodoro:pomodoro,hasActivity:activity)
                precondition(route == (pomodoro ? .pomodoro : activity ? .activity : .idle))
                precondition(route.showsDock(fullSessionPage:false) == (pomodoro || activity))
                precondition(!route.showsDock(fullSessionPage:true))
                precondition(route.showsDock(fullSessionPage:true,conflictingActivity:true) == pomodoro)
            }
        }
        let now=Date(timeIntervalSince1970:1_000)
        let active=ActivityCountdown(end:now.addingTimeInterval(65.1),now:now)
        precondition(active.seconds==66 && active.digits=="01:06" && !active.timeUp)
        let expired=ActivityCountdown(end:now.addingTimeInterval(-2),now:now)
        precondition(expired.timeUp && expired.digits=="00:00" && expired.statusKey=="activityTimeUp")
        precondition(ActivityCountdown(end:now.addingTimeInterval(144_000),now:now).seconds==86400)
        precondition(FocusTimer.displaySeconds(.infinity)==0 && FocusTimer.displaySeconds(-10)==0)
        precondition(FocusTimer.displaySeconds(1e100)==86400)
        timer.select(.focus,minutes:Int.max);precondition(timer.duration==86400)
        precondition(FocusTimer.subject(phase:.focus,task:"A",goal:"B",free:"Free",breakTitle:"Rest")=="A")
        precondition(FocusTimer.subject(phase:.focus,task:" ",goal:"B",free:"Free",breakTitle:"Rest")=="B")
        precondition(FocusTimer.subject(phase:.longBreak,task:"A",goal:"B",free:"Free",breakTitle:"Rest")=="Rest")
        print("Passed: pause/resume, delayed refresh, one completion, reset, phase selection, activity countdown and dock routing")
    }
}
