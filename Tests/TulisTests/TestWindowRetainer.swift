import AppKit

/// Keeps offscreen harness windows alive until process exit because AppKit may defer
/// drag-type registration updates onto a CFRunLoop block after a test releases its window.
@MainActor
enum TestWindowRetainer {
    private static var windows: [NSWindow] = []

    static func retain(_ window: NSWindow) {
        windows.append(window)
    }
}
