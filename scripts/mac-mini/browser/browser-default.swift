// Use Launch Services in the signed-in user's session. Only the explicit
// setup command may prompt, never system activation or the nightly check.
import AppKit

let chrome = URL(fileURLWithPath: "/Applications/Google Chrome.app", isDirectory: true)
let workspace = NSWorkspace.shared
let schemes = ["http", "https"]
func handles(_ scheme: String) -> Bool {
    let url = URL(string: "\(scheme)://example.com/")!
    return workspace.urlForApplication(toOpen: url)?.resolvingSymlinksInPath().path
        == chrome.resolvingSymlinksInPath().path
}

if CommandLine.arguments.last == "set-default" {
    for scheme in schemes where !handles(scheme) {
        let accepted: Bool = await withCheckedContinuation { continuation in
            workspace.setDefaultApplication(at: chrome, toOpenURLsWithScheme: scheme) { error in
                continuation.resume(returning: error == nil)
            }
        }
        if !accepted {
            print("Finish selecting Google Chrome in System Settings > Desktop & Dock.")
            exit(1)
        }
    }
}
for scheme in schemes {
    print("\(scheme.uppercased()) handled by Chrome: \(handles(scheme))")
}
exit(schemes.allSatisfy(handles) ? 0 : 1)
