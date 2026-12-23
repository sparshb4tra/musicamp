import AppKit

/// A submenu that adds its items the first time it opens, for lists too long to build up front.
final class LazyMenu: NSMenu, NSMenuDelegate {
    private var fill: ((NSMenu) -> Void)?

    init(fill: @escaping (NSMenu) -> Void) {
        self.fill = fill
        super.init(title: "")
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let fill else { return }
        self.fill = nil
        fill(self)
    }

    /// None of its items has a shortcut, so a key press needn't build it.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
                              action: UnsafeMutablePointer<Selector?>) -> Bool { false }
}
