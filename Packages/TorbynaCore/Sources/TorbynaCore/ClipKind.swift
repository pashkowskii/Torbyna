/// Item type. The raw values are stored in the `kind` column of `clipboard_items`, so they must not change.
public enum ClipKind: String, CaseIterable, Sendable {
    case text, code, json, url, command, email, uuid, color, image, file
}
