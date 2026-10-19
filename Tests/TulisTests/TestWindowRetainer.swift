import AppKit
@testable import Tulis

/// Keeps editor text views alive until process exit because AppKit may defer drag-type
/// registration updates onto a CFRunLoop block after a test releases its harness.
@MainActor
enum TestWindowRetainer {
    private static var views: [EditorTextView] = []

    static func retain(_ view: EditorTextView) {
        views.append(view)
    }
}
