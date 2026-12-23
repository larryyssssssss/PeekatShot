import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    #if NATIVE_GUIDE
    let delegate = NativeGuide()
    #else
    let delegate = AppDelegate()
    #endif
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}

