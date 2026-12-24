import AppKit

final class IslandWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect:NSRect, to screen:NSScreen?) -> NSRect { frameRect }

    private var pendingHide: DispatchWorkItem?

    init() {
        super.init(contentRect:NSRect(x:0,y:0,width:400,height:560),
                   styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces,.canJoinAllApplications,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
    }

    func showOnCurrentSpace() {
        pendingHide?.cancel()
        pendingHide = nil
        // A panel ordered out on another desktop can still belong to that Space.
        // Move only the panel, then restore its all-desktops policy.
        if !isOnActiveSpace {
            let policy = collectionBehavior
            orderOut(nil)
            collectionBehavior = policy.subtracting(.canJoinAllSpaces).union(.moveToActiveSpace)
            orderFrontRegardless()
            collectionBehavior = policy
        } else {
            orderFrontRegardless()
        }
    }

    func hideAfterCollapse() {
        ignoresMouseEvents = true
        resignKey()
        pendingHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in self?.orderOut(nil) }
        pendingHide = hide
        DispatchQueue.main.asyncAfter(deadline:.now()+0.42,execute:hide)
    }
}
