import Foundation

/// Gives every shell Dork starts a clean environment, as if Dork were opened from Finder.
///
/// Without this, launching Dork from another terminal (or from Claude Code) leaks that
/// program's variables into Dork's shells. Claude Code inside Dork then thinks it is
/// nested inside another session.
enum LaunchEnvironment {
    private static let keep: Set<String> = [
        "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG",
        "SSH_AUTH_SOCK", "__CF_USER_TEXT_ENCODING", "XPC_FLAGS", "XPC_SERVICE_NAME",
    ]

    /// Call first thing at launch, before libghostty starts.
    static func sanitize() {
        for key in ProcessInfo.processInfo.environment.keys where !keep.contains(key) && !key.hasPrefix("LC_") {
            unsetenv(key)
        }
        // The login shell builds the real PATH from the user's profile.
        setenv("PATH", "/usr/bin:/bin:/usr/sbin:/sbin", 1)
        if let resources = ghosttyResourcesDirectory() {
            setenv("GHOSTTY_RESOURCES_DIR", resources, 1)
        }
    }

    /// libghostty's shell integration and terminfo.
    /// Inside Dork.app: Contents/Resources/ghostty. In a development build: vendor/ghostty/zig-out/share/ghostty.
    static func ghosttyResourcesDirectory() -> String? {
        let fm = FileManager.default
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("ghostty"),
           fm.fileExists(atPath: bundled.appendingPathComponent("shell-integration").path) {
            return bundled.path
        }
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let dev = repo.appendingPathComponent("vendor/ghostty/zig-out/share/ghostty")
        return fm.fileExists(atPath: dev.path) ? dev.path : nil
    }
}
