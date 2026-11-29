import AppKit
import CoreAudio

/// Works out which app a Core Audio process belongs to.
///
/// Many apps play sound from helper processes rather than the main app
/// (Chrome plays from "Google Chrome Helper", Safari from WebKit processes),
/// so helpers are grouped under the app the user recognises.
struct AppIdentity {
    let key: String
    let name: String
    let icon: NSImage?

    private static let webKitKey = "com.apple.WebKit"

    static func resolve(_ process: AudioProcess) -> AppIdentity? {
        let running = NSWorkspace.shared.runningApplications

        // 1. The process is itself a normal app.
        if let app = NSRunningApplication(processIdentifier: process.pid),
           app.activationPolicy == .regular,
           let id = app.bundleIdentifier {
            return AppIdentity(key: id, name: app.localizedName ?? id, icon: app.icon)
        }

        let bundleID = process.bundleID

        // 2. A helper whose bundle ID extends a running app's, e.g. com.google.Chrome.helper.
        if !bundleID.isEmpty,
           let parent = running
               .filter({ $0.activationPolicy == .regular && $0.bundleIdentifier != nil })
               .filter({ bundleID.hasPrefix($0.bundleIdentifier! + ".") })
               .max(by: { $0.bundleIdentifier!.count < $1.bundleIdentifier!.count }),
           let parentID = parent.bundleIdentifier {
            return AppIdentity(key: parentID, name: parent.localizedName ?? parentID, icon: parent.icon)
        }

        // 3. WebKit web content (Safari, Mail, and other apps using web views).
        if bundleID.hasPrefix(webKitKey) {
            let safari = running.first { $0.bundleIdentifier == "com.apple.Safari" }
            return AppIdentity(key: webKitKey,
                               name: safari != nil ? "Safari & Web" : "Web Content",
                               icon: safari?.icon ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil))
        }

        // 4. Anything else with a bundle ID: show it rather than hide it.
        if !bundleID.isEmpty {
            let app = NSRunningApplication(processIdentifier: process.pid)
            let fallbackName = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
            return AppIdentity(key: bundleID,
                               name: app?.localizedName ?? fallbackName,
                               icon: app?.icon ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil))
        }

        // 5. No way to identify it: skip.
        return nil
    }
}
