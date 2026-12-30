import AppKit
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
        precondition(nativeNames[0] != nativeNames[1] && nativeNames[1] == nativeNames[2])
        for name in Set(nativeNames) {
            let url=URL(fileURLWithPath:"/System/Library/Sounds").appendingPathComponent(name+".aiff")
            if FileManager.default.fileExists(atPath:url.path) {
                guard let sound=NSSound(contentsOf:url,byReference:true) else {preconditionFailure("Unreadable native alert")}
                print("macOS \(name): \(sound.duration) sec")
            }
        }
        let first = try Data(contentsOf: urls[0])
        let second = try Data(contentsOf: urls[1])
        precondition(first != second)
        print("PASS two distinct bundled sounds; focus and both rest phases route correctly; NSSound decodes both")
    }
}
