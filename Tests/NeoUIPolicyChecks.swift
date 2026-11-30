import SwiftUI

// The runner compiles the shipping UI sources. Only host palette values are
// supplied here; no command/selection implementation is copied into the test.
enum Neo {
    static let accent = Color.blue
    static let canvas = Color.gray
    static let surface = Color.white
    static let inset = Color.gray
    static let separator = Color.gray
}

@main
@MainActor
private enum NeoUIPolicyChecks {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }
    static func main() throws {
        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ message: String) throws {
            guard value() else { throw Failure(description: message) }
            checks += 1
        }
        func command(_ id: String, _ key: KeyEquivalent, modifiers: EventModifiers = .command,
                     enabled: Bool = true, action: @escaping () -> Void = {}) -> NeoCommand {
            NeoCommand(id: id, title: id, key: key, modifiers: modifiers, isEnabled: enabled, action: action)
        }

        try expect(NeoCommand.resolved([]).isEmpty, "empty command scopes")
        let distinct = [command("new", "n"), command("save", "s")]
        try expect(NeoCommand.resolved(distinct).map(\.id) == ["new", "save"], "distinct shortcut order")
        try expect(NeoCommand.resolved([command("disabled", "s", enabled: false)]).isEmpty,
                   "disabled commands are absent")
        let duplicateID = NeoCommand.resolved([command("save", "s"), command("save", "w")])
        try expect(duplicateID.count == 1 && duplicateID.first?.key == "w", "deeper duplicate identifier wins")
        var invoked = ""
        let nested = NeoCommand.resolved([
            command("host.search", "f", action: { invoked = "host" }),
            command("notes.search", "f", action: { invoked = "notes" })
        ])
        try expect(nested.map(\.id) == ["notes.search"], "deeper feature owns its duplicate key")
        nested.first?.action()
        try expect(invoked == "notes", "resolved action targets current feature")
        try expect(NeoCommand.resolved([command("host.save", "s"), command("inactive.save", "s", enabled: false)])
            .map(\.id) == ["host.save"], "disabled feature does not consume a valid shortcut")
        try expect(NeoCommand.resolved([command("undo", "z"), command("redo", "z", modifiers: [.command, .shift])]).count == 2,
                   "modifier combinations have independent shortcuts")

        var selection = NeoSelectionState<Int>()
        let order = [1, 2, 3, 4, 5]
        try expect(!selection.activate(2, orderedIDs: order, modifiers: []) && selection.ids.isEmpty,
                   "ordinary clicks remain feature activation")
        try expect(selection.activate(2, orderedIDs: order, modifiers: .command)
            && selection.ids == [2] && selection.anchor == 2, "command-click selects and anchors")
        _ = selection.activate(2, orderedIDs: order, modifiers: .command)
        try expect(selection.ids.isEmpty && selection.anchor == 2, "command-click toggles selection")
        _ = selection.activate(4, orderedIDs: order, modifiers: .shift)
        try expect(selection.ids == [2, 3, 4] && selection.anchor == 2, "forward shift range")
        _ = selection.activate(1, orderedIDs: order, modifiers: .shift)
        try expect(selection.ids == [1, 2] && selection.anchor == 2, "reverse shift range keeps anchor")
        _ = selection.activate(5, orderedIDs: order, modifiers: [.command, .shift])
        try expect(selection.ids == Set(order), "command-shift adds a range")
        _ = selection.activate(4, orderedIDs: [1, 4, 5], modifiers: .shift)
        try expect(selection.ids == [4] && selection.anchor == 4, "deleted anchor resets range and prunes removed items")
        _ = selection.activate(999, orderedIDs: [1, 4, 5], modifiers: .command)
        try expect(selection.ids == [4], "unknown item cannot enter selection")

        print("PASS: \(checks) shipping UI command and selection policy checks")
    }
}
