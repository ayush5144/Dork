#if DEBUG
import AppKit

/// Developer tool, debug builds only: `swift run Dork --dump-views out.png [--dump-delay 8]` saves an
/// image of the window after 4 (or the given) seconds. Used to check layout without screen-recording
/// permission. Agent data (ports, git, sessions) arrives with the scan every 5 seconds, so use a delay of
/// 7 or more to see it. `--show files|find|agents|apps|history` opens that panel section first.
@MainActor
enum ViewDump {
    static func run() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--dump-views"), arguments.indices.contains(index + 1) else { return }
        let path = arguments[index + 1]
        let delay = arguments.firstIndex(of: "--dump-delay").flatMap { arguments.indices.contains($0 + 1) ? Double(arguments[$0 + 1]) : nil } ?? 4
        if let showIndex = arguments.firstIndex(of: "--show"), arguments.indices.contains(showIndex + 1) {
            let selector: Selector? = switch arguments[showIndex + 1] {
            case "files": #selector(MainSplitViewController.showFiles(_:))
            case "find": #selector(MainSplitViewController.showFind(_:))
            case "agents": #selector(MainSplitViewController.showAgents(_:))
            case "apps": #selector(MainSplitViewController.showAllApps(_:))
            case "history": #selector(MainSplitViewController.showHistory(_:))
            case "local": #selector(MainSplitViewController.showLocal(_:))
            case "split": #selector(MainSplitViewController.splitRight(_:))
            case "processes": #selector(MainSplitViewController.showAgents(_:))
            case "tabdrop": #selector(MainSplitViewController.showFiles(_:))
            default: nil
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated {
                    if let selector, let split = NSApp.windows.first(where: { $0.contentViewController is MainSplitViewController })?.contentViewController {
                        split.perform(selector, with: nil)
                        // "tabdrop": two tabs selected and dragged over empty sidebar space (frozen mid-drag).
                        if arguments[showIndex + 1] == "tabdrop", let split = split as? MainSplitViewController {
                            let store = WorkspaceStore.shared
                            if let workspace = store.activeWorkspace {
                                store.addTab(to: workspace); store.addTab(to: workspace)
                                if let group = workspace.focusedGroup {
                                    let bar = group.view.tabBar
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                        MainActor.assumeIsolated {
                                            bar.testClick(group.tabs[1], modifiers: .command)
                                            bar.testDrag(group.tabs[1], toWindowPoint: split.sidebar.testEmptySpacePoint)
                                        }
                                    }
                                }
                            }
                        }
                        // "processes": also open the biggest session's process list once the scan has run.
                        if arguments[showIndex + 1] == "processes" {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                                MainActor.assumeIsolated {
                                    let biggest = AgentMonitor.shared.sessions.max { $0.processes.count < $1.processes.count }
                                    if let biggest, let panel = (split as? MainSplitViewController)?.rightPanel.agentsPanel {
                                        panel.toggleProcesses(biggest)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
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
