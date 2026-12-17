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
        Window("Hunter · 需求分析与公开答疑",id:"main"){
            Desk(s:store).onDisappear { store.stopComment(); store.cancelSearch(); store.apiKey="" }
        }.defaultSize(width:1280,height:820)
    }
}
