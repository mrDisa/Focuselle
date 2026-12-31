import AppKit
import AVFoundation
import Foundation

@main @MainActor
struct TransitionCueTests {
    static func main() throws {
        guard CommandLine.arguments.count == 2,
              let bundle=Bundle(url:URL(fileURLWithPath:CommandLine.arguments[1])) else { preconditionFailure("Expected built app bundle") }
        var urls=[URL]()
        for phase in [FocusTimer.Phase.focus,.shortBreak,.longBreak] {
            guard let url=bundle.url(forResource:phase.transitionCueName,withExtension:"wav",subdirectory:"Sounds"),
                  let sound=NSSound(contentsOf:url,byReference:false) else {
                preconditionFailure("Missing or unreadable transition cue for \(phase)")
            }
            precondition((1.0...1.8).contains(sound.duration))
            urls.append(url)
            print("\(phase): \(url.lastPathComponent), \(sound.duration) sec")
        }
        precondition(urls[0] != urls[1] && urls[1] == urls[2])
        let nativeNames=[FocusTimer.Phase.focus,.shortBreak,.longBreak].map(\.systemTransitionCueName)
        precondition(Set(nativeNames).count==1 && nativeNames.first=="Glass")
        let rates=[FocusTimer.Phase.focus,.shortBreak,.longBreak].map(\.systemTransitionCueRate)
        precondition(rates[0]>rates[1] && rates[0]<1.2 && rates[1]==rates[2] && rates[1]==0.95)
        let volumes=[FocusTimer.Phase.focus,.shortBreak,.longBreak].map(\.systemTransitionCueVolume)
        precondition(volumes[0]==1 && volumes[1]==0.78 && volumes[2]==volumes[1])
        for name in Set(nativeNames) {
            let url=URL(fileURLWithPath:"/System/Library/Sounds").appendingPathComponent(name+".aiff")
            if FileManager.default.fileExists(atPath:url.path) {
                guard let sound=NSSound(contentsOf:url,byReference:true) else {preconditionFailure("Unreadable native alert")}
                let player=try AVAudioPlayer(contentsOf:url);player.enableRate=true;player.rate=rates[0]
                precondition(player.duration>0 && abs(player.rate-rates[0])<0.01)
                print("macOS \(name): \(sound.duration) sec")
            }
        }
        let first = try Data(contentsOf: urls[0])
        let second = try Data(contentsOf: urls[1])
        precondition(first != second && second.count > first.count)
        print("PASS distinct paired bundled cues; native Glass playback rates differ; both rest phases match")
    }
}
