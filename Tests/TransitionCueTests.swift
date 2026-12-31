import AppKit
import AVFoundation
import Foundation

@main @MainActor
struct TransitionCueTests {
    static func main() throws {
        guard CommandLine.arguments.count == 2,
              let bundle=Bundle(url:URL(fileURLWithPath:CommandLine.arguments[1])) else { preconditionFailure("Expected built app bundle") }
        for name in ["Focuselle-Return", "Focuselle-Rest"] {
            precondition(bundle.url(forResource:name,withExtension:"wav",subdirectory:"Sounds") == nil,
                         "Retired built-in cue must not ship")
        }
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
        print("PASS native-only Glass cues; work/rest rates differ; both rest phases match; retired cues absent")
    }
}
