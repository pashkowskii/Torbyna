import Carbon.HIToolbox

/// The only keys that the app takes outside its own panel. macOS reports the shortcut itself, so the app sees no other keys and needs no permission.
@MainActor
final class GlobalShortcut {
    /// "TRBN"
    static let signature: OSType = 0x5452_424E
    var onPress: () -> Void = {}
    private(set) var shortcut: Shortcut?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// `false` if macOS does not give the shortcut. Then nothing is registered.
    @discardableResult
    func set(_ new: Shortcut?) -> Bool {
        guard new != shortcut else { return true }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        (hotKey, shortcut) = (nil, nil)
        guard let new else { return true }
        guard installHandler() else { return false }
        let status = RegisterEventHotKey(
            UInt32(new.keyCode),
            UInt32(new.carbonModifiers),
            EventHotKeyID(signature: Self.signature, id: 1),
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        guard status == noErr, hotKey != nil else { return false }
        shortcut = new
        return true
    }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // The handler keeps the object, because it is never removed.
        return InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                var id = EventHotKeyID()
                guard let context,
                    GetEventParameter(
                        event,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &id
                    ) == noErr, id.signature == GlobalShortcut.signature
                else { return OSStatus(eventNotHandledErr) }
                let object = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
                // Carbon calls it on the main thread.
                MainActor.assumeIsolated { object.onPress() }
                return noErr
            },
            1,
            &type,
            Unmanaged.passRetained(self).toOpaque(),
            &handler
        ) == noErr
    }
}
