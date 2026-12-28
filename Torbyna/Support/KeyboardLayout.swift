import Carbon.HIToolbox

enum KeyboardLayout {
    /// What a key gives in this layout. `modifiers` are the Carbon ones.
    static func character(_ key: UInt16, modifiers: Int = 0, in layout: TISInputSource) -> String {
        guard let pointer = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData) else { return "" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let keyboard = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return "" }
            var deadKeys: UInt32 = 0
            var length = 0
            var buffer = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                keyboard,
                key,
                UInt16(kUCKeyActionDown),
                UInt32(modifiers >> 8) & 0xFF,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeys,
                buffer.count,
                &length,
                &buffer
            )
            return status == noErr ? String(utf16CodeUnits: buffer, count: length) : ""
        }
    }
}
