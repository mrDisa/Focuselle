import AppKit
import SwiftUI

struct FocusPalette {
    let dark: Bool
    var background: Color {dark ? .black:.white}
    var panel: Color {background}
    var border: Color {.gray}
}

@main @MainActor struct WorkspaceModalTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        for width:CGFloat in [340,780] {
            for allowed in [true,false] {
                let w=NSWindow(contentRect:NSRect(x:-5000,y:-5000,width:width,height:500),styleMask:[.borderless],backing:.buffered,defer:false)
                var closed=0, underlying=0, button=0
                let screen=ZStack {
                    Color.red.onTapGesture{underlying+=1}
                    WorkspaceModalBackdrop(palette:FocusPalette(dark:true),preferredWidth:510,preferredHeight:320,canDismiss:allowed,close:{closed+=1}) {
                        Button("Inside"){button+=1}
                    }
                }
                let host=NSHostingView(rootView:screen.frame(width:width,height:500))
                w.contentView=host;w.orderFront(nil)
                try await Task.sleep(for:.milliseconds(300))
                click(w,NSPoint(x:width/2,y:250))
                try await Task.sleep(for:.milliseconds(80))
                precondition(button==1 && closed==0 && underlying==0)
                click(w,NSPoint(x:width/2,y:160))
                try await Task.sleep(for:.milliseconds(80))
                precondition(closed==0 && underlying==0,"Blank card taps must not dismiss or leak")
                click(w,NSPoint(x:5,y:250))
                try await Task.sleep(for:.milliseconds(80))
                precondition(closed==(allowed ? 1:0) && underlying==0,"Scrim taps must be intercepted and gated")
                w.orderOut(nil)
            }
        }
        print("PASS native modal shell: 340/780, inner button, card padding, scrim, protected dismiss")
    }
    static func click(_ w:NSWindow,_ p:NSPoint){
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp]{
            let e=NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            w.sendEvent(e)
        }
    }
}
