import AppKit
import SwiftUI

@MainActor private final class BadgeBackend:UpdateBackend {
    var canCheck=true
    var isBusy=false
    var automaticallyChecks=true
    var probes=0
    var presentations=0
    private var receive:((UpdateEvent)->Void)?
    func start(_ receive:@escaping(UpdateEvent)->Void){self.receive=receive}
    func probe(){probes+=1}
    func present(){presentations+=1}
    func found(){receive?(.found(version:"9.9.9",build:"999"))}
}

@main @MainActor struct UpdateBadgePresentationTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let out=root.appendingPathComponent(".build/update-sidebar")
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let suite="focuselle.update-sidebar.fixture."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        defer {defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:temp)}
        let state=AppState(defaults:defaults,storageURL:temp.appendingPathComponent("guest.sqlite"),
            resourceBundle:Bundle(url:out.appendingPathComponent("Focuselle.app"))!,accountConfiguration:nil,supabaseProject:nil)
        state.finishAccountAuth(initial:true);state.closeOnboarding();state.language="ru"
        let backend=BadgeBackend()
        let updates=UpdateController(backend:backend,defaults:defaults,installedBuild:"12",automaticallyMonitor:false)
        let size=CGSize(width:870,height:640)
        let host=NSHostingView(rootView:WorkspaceView(state:state,updatesOverride:updates)
            .environment(\.colorScheme,.dark).frame(width:size.width,height:size.height))
        let window=NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:.darkAqua);window.contentView=host
        window.setFrameOrigin(NSPoint(x:-10000,y:-10000));host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(350))
        func capture(_ name:String)throws->NSBitmapImageRep {
            guard let image=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent(name))
            return image
        }
        let before=try capture("update-before-dark.png")
        updates.start()
        precondition(backend.probes==1 && backend.presentations==0)
        backend.found()
        try await Task.sleep(for:.milliseconds(350))
        precondition(updates.availableVersion=="9.9.9" && state.screen == .home)
        let after=try capture("update-available-dark.png")
        let sx=CGFloat(after.pixelsWide)/size.width,sy=CGFloat(after.pixelsHigh)/size.height
        // The icon must be added immediately above the avatar, not replace
        // it or change the page. Compare the actual rendered sidebar pixels.
        var changed=0
        for y in Int((size.height-116)*sy)..<Int((size.height-57)*sy) {
            for x in Int(6*sx)..<Int(50*sx) {
                guard let a=before.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB),
                      let b=after.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else{continue}
                if abs(a.redComponent-b.redComponent)+abs(a.greenComponent-b.greenComponent)+abs(a.blueComponent-b.blueComponent)>0.25 {changed+=1}
            }
        }
        precondition(changed>25,"The update badge must render above the profile automatically")
        precondition(backend.presentations==0,"No unsolicited update dialog")
        window.orderOut(nil)
        print("PASS automatic sidebar update icon above profile, no Settings opening and no unsolicited dialog")
    }
}
