import AppKit
import TorbynaCore

/// The menus of a table and a picture. They are the same in the row of styles, at the pointer and at the handles.
extension ActionMenu {
    /// - Parameter isRow: only what is about the row or the column of a handle
    func addTable(_ table: TableState, isRow: Bool? = nil, _ l10n: L10n, perform: @escaping @MainActor (TextCommand) -> Void) {
        func add(_ action: TableAction, isOn: Bool = false, isDestructive: Bool = false) {
            let command = TextCommand.table(action)
            self.add(
                l10n(command.name),
                key: command.key?.key ?? "",
                modifiers: command.key?.modifiers ?? [],
                isOn: isOn,
                isDestructive: isDestructive,
                isEnabled: table.possible.contains(action)
            ) { perform(command) }
        }
        func add(_ actions: [TableAction]) {
            for action in actions { add(action) }
        }
        let hasRow = isRow != false
        let hasColumn = isRow != true
        if hasRow { add([.rowAbove, .rowBelow]) }
        if hasColumn { add([.columnLeft, .columnRight]) }
        addItem(.separator())
        if hasRow { add([.rowUp, .rowDown]) }
        if hasColumn { add([.moveLeft, .moveRight]) }
        if hasRow { add(.headerRow, isOn: table.hasHeaderRow) }
        if hasColumn {
            addItem(.separator())
            add([.sort(isRising: true), .sort(isRising: false)])
        }
        addItem(.separator())
        if hasRow { add(.deleteRow, isDestructive: isRow == true) }
        if hasColumn { add(.deleteColumn, isDestructive: isRow == false) }
        if isRow == nil { add(.deleteTable, isDestructive: true) }
    }

    func addPicture(
        canEnlarge: Bool,
        _ l10n: L10n,
        enlarge: @escaping @MainActor () -> Void,
        delete: @escaping @MainActor () -> Void,
        perform: @escaping @MainActor (TextCommand) -> Void
    ) {
        add(l10n("Enlarge"), key: " ", isEnabled: canEnlarge, action: enlarge)
        addItem(.separator())
        for command in [TextCommand.moveUp, .moveDown] {
            add(l10n(command.name), key: command.key?.key ?? "", modifiers: command.key?.modifiers ?? []) { perform(command) }
        }
        addItem(.separator())
        add(l10n("Delete Image"), key: "\u{8}", isDestructive: true, action: delete)
    }
}
