#if DEBUG
import AppKit

/// Developer tool, debug builds only: `swift run Dork --dump-views out.png` saves an image of the
/// window after 4 seconds. Used to check layout without screen-recording permission.
@MainActor
enum ViewDump {
    static func run() {
        guard let index = CommandLine.arguments.firstIndex(of: "--dump-views"), CommandLine.arguments.indices.contains(index + 1) else { return }
        let path = CommandLine.arguments[index + 1]
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            MainActor.assumeIsolated {
                guard let window = NSApp.windows.first(where: { $0.contentViewController is MainSplitViewController }),
                      let frameView = window.contentView?.superview,
                      let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
                frameView.cacheDisplay(in: frameView.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
        }
    }
}
#endif
