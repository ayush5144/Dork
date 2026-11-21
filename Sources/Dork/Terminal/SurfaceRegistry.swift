import AppKit
import GhosttyKit

/// Maps the token libghostty hands back in callbacks to the live terminal.
///
/// Tokens are never reused, so a callback that arrives after its terminal closed
/// finds nothing instead of touching freed memory or the wrong tab.
final class SurfaceRegistry: @unchecked Sendable {
    static let shared = SurfaceRegistry()

    private final class WeakView { weak var view: TerminalSurfaceView? }

    private let lock = NSLock()
    private var nextToken = 1
    private var surfaces: [Int: ghostty_surface_t] = [:]
    private var views: [Int: WeakView] = [:]

    func register(_ view: TerminalSurfaceView) -> Int {
        lock.lock(); defer { lock.unlock() }
        let token = nextToken
        nextToken += 1
        let box = WeakView()
        box.view = view
        views[token] = box
        return token
    }

    func setSurface(_ surface: ghostty_surface_t, for token: Int) {
        lock.lock(); defer { lock.unlock() }
        surfaces[token] = surface
    }

    func remove(_ token: Int) {
        lock.lock(); defer { lock.unlock() }
        surfaces[token] = nil
        views[token] = nil
    }

    func surface(for token: Int) -> ghostty_surface_t? {
        lock.lock(); defer { lock.unlock() }
        return surfaces[token]
    }

    @MainActor func view(for token: Int) -> TerminalSurfaceView? {
        lock.lock(); defer { lock.unlock() }
        return views[token]?.view
    }

    static func token(fromUserdata userdata: UnsafeMutableRawPointer?) -> Int {
        Int(bitPattern: userdata)
    }
}
