import Foundation
import AppKit

// Line-buffer stdout so logs show up immediately when redirected to a file (daemon mode)
setvbuf(stdout, nil, _IOLBF, 0)

// Run silently in background without appearing in macOS Dock or App Switcher
_ = NSApplication.shared.setActivationPolicy(.prohibited)

print("""
-----------------------------------------------------------
     ChemFoam — macOS Native Host Application (v1.1)
-----------------------------------------------------------
""")

// 1. Check Screen Recording & Accessibility Permissions
let hasScreenAccess = ScreenCaptureManager.shared.checkScreenCaptureAccess()
print("[Permissions] Screen Recording Access: \(hasScreenAccess ? "GRANTED" : "NOT GRANTED")")
if !hasScreenAccess {
    print("[Permissions] Requesting Screen Capture Access...")
    _ = ScreenCaptureManager.shared.requestScreenCaptureAccess()
}

let hasA11yAccess = InputInjector.shared.checkAccessibilityPermissions()
print("[Permissions] Accessibility Control Access: \(hasA11yAccess ? "GRANTED" : "NOT GRANTED")")
if !hasA11yAccess {
    print("[Permissions] Please grant Accessibility permission in System Settings -> Privacy & Security -> Accessibility to allow remote mouse and keyboard control.")
}

// 2. Identify Device
let hostName = Host.current().localizedName ?? "MacBook Pro"
let deviceId = "mac_" + UUID().uuidString.prefix(8).lowercased()

// 3. Connect to Signaling Server
let signalingUrlString = ProcessInfo.processInfo.environment["CHEMFOAM_SIGNALING_URL"] ?? "ws://127.0.0.1:3000"
guard var signalingComponents = URLComponents(string: signalingUrlString) else {
    fatalError("Invalid signaling URL: \(signalingUrlString)")
}
// Authenticate with the server's access key (required whenever the server has one)
if let token = ProcessInfo.processInfo.environment["CHEMFOAM_TOKEN"], !token.isEmpty {
    signalingComponents.queryItems = (signalingComponents.queryItems ?? []) + [URLQueryItem(name: "k", value: token)]
}
guard let signalingUrl = signalingComponents.url else {
    fatalError("Invalid signaling URL: \(signalingUrlString)")
}

let client = SignalingClient(serverURL: signalingUrl)
client.connect()

// Run loop
dispatchMain()

