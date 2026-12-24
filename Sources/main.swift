import AppKit
import EventKit
import SwiftUI
import ServiceManagement

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let state = StateModel()
    let store = Store()
    var window: IslandWindow!
    var timer: Timer?
    var leave: Date?
    var pointer = PanelPointer()
    var screen: NSScreen?
    var menuActive = false
    var monitor: Any?
    private var hoverMonitor: Any?
    private var spaceUpdate: DispatchWorkItem?
    func applicationDidFinishLaunching(_ note:Notification) {
        window = IslandWindow()
        state.focus = { [weak self] in self?.window.makeKey() }
        window.contentView = NSHostingView(rootView:PanelView(state:state,store:store))
        monitor = NSEvent.addLocalMonitorForEvents(matching:.rightMouseDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            self.settings(event)
            return nil
        }
        store.start()
        place()
        NotificationCenter.default.addObserver(self,selector:#selector(place),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(place),name:NSWorkspace.didWakeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(spaceChanged),name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        // Background timers can be throttled when all windows are hidden.
        hoverMonitor = NSEvent.addGlobalMonitorForEvents(matching:.mouseMoved) { [weak self] _ in
            guard let self, !self.state.open else { return }
            self.check()
        }
        let refresh = Timer(timeInterval:120,target:self,selector:#selector(sync),userInfo:nil,repeats:true)
        refresh.tolerance = 15
        RunLoop.main.add(refresh,forMode:.common)
        poll()
    }
    @objc func sync() { store.refresh() }
    @objc func spaceChanged() {
        spaceUpdate?.cancel()
        leave = nil
        pointer = PanelPointer()
        restorePanel()
        // WindowServer can finish moving windows after the Space notification.
        let update = DispatchWorkItem { [weak self] in self?.restorePanel() }
        spaceUpdate = update
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4,execute:update)
    }
    private func restorePanel() {
        place()
        if state.open && !menuActive { window.showOnCurrentSpace() }
        check()
    }
    @objc func place() {
        guard let s = NSScreen.screens.first(where:{$0.safeAreaInsets.top > 0}) ?? NSScreen.main else { return }
        screen = s
        state.notch = max(24,s.safeAreaInsets.top)
        if let a = s.auxiliaryTopLeftArea, let b = s.auxiliaryTopRightArea {
            state.width = max(120,b.minX-a.maxX)
        } else { state.width = 160 }
        window.setFrameTopLeftPoint(NSPoint(x:s.frame.midX-200,y:s.frame.maxY))
    }
    func poll() {
        timer?.invalidate()
        let idle = hoverMonitor == nil ? 0.085 : 0.35
        timer = Timer(timeInterval:state.open ? 0.033 : idle,target:self,selector:#selector(check),userInfo:nil,repeats:true)
        timer?.tolerance = 0.008
        RunLoop.main.add(timer!,forMode:.common)
    }
    @objc func check() {
        guard let s = screen, !menuActive else { return }
        let p = NSEvent.mouseLocation
        let dx = abs(p.x-s.frame.midX), dy = s.frame.maxY-p.y
        if !state.open {
            guard dx <= state.width/2,dy >= 0,dy <= state.notch else { return }
            pointer = PanelPointer()
            window.showOnCurrentSpace()
            window.ignoresMouseEvents = false
            state.open = true
            store.refresh()
            poll()
        } else {
            let returning = pointer.update(x:p.x-s.frame.midX,y:dy,height:state.height(store),
                                           mouseDown:NSEvent.pressedMouseButtons != 0)
            if returning {
                leave = nil
                window.ignoresMouseEvents = true
                return
            }
            // The date popover lives outside the panel's bounds.
            if state.choosingDate {
                leave = nil
                window.ignoresMouseEvents = false
                return
            }
            state.trackBottom(store,dx:dx,dy:dy)
            let height = state.height(store)
            pointer.recordFooterChange(height:height)
            let inside = dx <= 172 && dy >= 0 && dy <= height
            window.ignoresMouseEvents = !inside || (dy < state.notch && dx > state.width/2)
            if inside { leave = nil; return }
            if !store.finishing.isEmpty { leave = nil; return }
            if leave == nil { leave = Date() }
            guard Date().timeIntervalSince(leave!) > ((state.editing || state.target != nil) ? 0.55 : 0.16) else { return }
            leave = nil
            state.open = false
            window.hideAfterCollapse()
            poll()
        }
    }
    func settings(_ event:NSEvent) {
        menuActive = true
        defer { menuActive = false }
        let menu = NSMenu()
        for (i,name) in ["日历待办","系统提醒事项"].enumerated() {
            let option = menu.addItem(withTitle:name,action:#selector(switchSource(_:)),keyEquivalent:"")
            option.target = self
            option.tag = i
            option.state = (store.useEvents == (i == 0)) ? .on : .off
        }
        if store.useEvents && store.allowed {
            let sub = NSMenu()
            for cal in store.calendars {
                let item = sub.addItem(withTitle:cal.title + " · " + cal.source.title,action:#selector(selectCalendar(_:)),keyEquivalent:"")
                item.representedObject = cal.calendarIdentifier
                item.target = self
                item.state = store.selected?.calendarIdentifier == cal.calendarIdentifier ? .on : .off
            }
            menu.addItem(withTitle:"选择日历",action:nil,keyEquivalent:"").submenu = sub
        }
        menu.addItem(.separator())
        let start = menu.addItem(withTitle:"登录时启动",action:#selector(login),keyEquivalent:"")
        start.target = self
        start.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle:"刷新",action:#selector(sync),keyEquivalent:"").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle:"退出 Island",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q").target = NSApp
        NSMenu.popUpContextMenu(menu,with:event,for:window.contentView!)
    }
    @objc func switchSource(_ sender:NSMenuItem) {
        state.target = nil
        state.editing = false
        store.useEvents = sender.tag == 0
        store.error = nil
        store.refresh()
    }
    @objc func selectCalendar(_ sender:NSMenuItem) {
        state.target = nil
        UserDefaults.standard.set(sender.representedObject as? String,forKey:"eventCalendar")
        store.error = nil
        store.refresh()
    }
    @objc func login() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() }
            else if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            else {
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { store.error = error.localizedDescription }
    }
}
@main struct Island {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Delegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
