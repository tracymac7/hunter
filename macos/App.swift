import SwiftUI
import AppKit
class ApplicationDelegate:NSObject,NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApplication.shared.activate(ignoringOtherApps:true)
    }
}
@main struct EyewearApp:App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) var delegate
    @StateObject var store=Store()
    var body:some Scene {
        Window("镜架定制 · 公开答疑",id:"main"){
            Desk(s:store)
        }.defaultSize(width:1100,height:790)
    }
}
