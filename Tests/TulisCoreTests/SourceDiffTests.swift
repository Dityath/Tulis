import Foundation
import Testing
@testable import TulisCore

private func apply(_ edit: TextEdit, to source: String) -> String? {
    EditTransaction(edits: [edit], selection: NSRange(location: 0, length: 0)).apply(to: source)?.source
}

private func expectBoundary(_ range: NSRange, in text: String) {
    let ns = text as NSString
    for endpoint in [range.location, NSMaxRange(range)] where endpoint < ns.length {
        #expect(ns.rangeOfComposedCharacterSequence(at: endpoint).location == endpoint,
                "endpoint \(endpoint) splits a character in \(text.debugDescription)")
    }
}

private func expectRoundTrip(_ old: String, _ new: String) {
    guard let change = SourceDiff.change(from: old, to: new) else {
        #expect((old as NSString).isEqual(to: new))
        return
    }
    #expect((apply(change.forward, to: old) as NSString?)?.isEqual(to: new) == true)
    #expect((apply(change.inverse, to: new) as NSString?)?.isEqual(to: old) == true)
    expectBoundary(change.forward.range, in: old)
    expectBoundary(change.inverse.range, in: new)
    #expect(!change.forward.replacement.contains("\u{FFFD}") || old.contains("\u{FFFD}") || new.contains("\u{FFFD}"))
    #expect(!change.inverse.replacement.contains("\u{FFFD}") || old.contains("\u{FFFD}") || new.contains("\u{FFFD}"))
}

@Test func sourceDiffBasicChanges() {
    #expect(SourceDiff.change(from: "same", to: "same") == nil)
    let pairs = [
        ("abc", "Xabc"), ("abc", "aXbc"), ("abc", "abcX"),
        ("abcdef", "abef"), ("abcdef", "abXYef"),
        ("", "hello"), ("hello", ""), ("aaa", "aaaa"),
        ("a\r\nb", "a\nb"), ("a😀b", "a😁b"),
        ("e\u{301}", "e\u{300}"), ("\u{E9}", "e\u{300}"), ("xe\u{301}y", "xe\u{301}\u{302}y"),
        ("\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F466}"),
        ("a\u{1F1EE}\u{1F1E9}b", "a\u{1F1EF}\u{1F1F5}b"),
        ("\u{1F44D}\u{1F3FB}", "\u{1F44D}\u{1F3FD}"), ("\u{1F44D}", "\u{1F44D}\u{1F3FF}")
    ]
    for (old, new) in pairs { expectRoundTrip(old, new) }
}

@Test func sourceDiffLargeMinimalEdit() {
    let old = String(repeating: "abcdefghij", count: 25_000)
    let index = old.index(old.startIndex, offsetBy: old.count / 2)
    var new = old
    new.replaceSubrange(index...index, with: "X")
    guard let change = SourceDiff.change(from: old, to: new) else {
        #expect(Bool(false))
        return
    }
    #expect(change.forward.range.length + change.forward.replacement.utf16.count < 16)
    expectRoundTrip(old, new)
}

@Test func sourceDiffSeededRandomRoundTrips() {
    var random = SeededGenerator(state: 0xC0FFEE)
    let alphabet = ["a", "Z", "漢", "😀", "e\u{301}", "\n", "\r\n"]
    for _ in 0..<400 {
        var old = String()
        for _ in 0..<Int.random(in: 0...24, using: &random) {
            old += alphabet[Int.random(in: 0..<alphabet.count, using: &random)]
        }
        var new = old
        let start = new.startIndex
        let length = new.count
        let lower = Int.random(in: 0...length, using: &random)
        let upper = Int.random(in: lower...length, using: &random)
        let lowerIndex = new.index(start, offsetBy: lower)
        let upperIndex = new.index(start, offsetBy: upper)
        var replacement = String()
        for _ in 0..<Int.random(in: 0...4, using: &random) {
            replacement += alphabet[Int.random(in: 0..<alphabet.count, using: &random)]
        }
        new.replaceSubrange(lowerIndex..<upperIndex, with: replacement)
        expectRoundTrip(old, new)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}
