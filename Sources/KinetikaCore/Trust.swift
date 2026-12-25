/// macOS ties the permission to control the Mac to one version of an app that is not signed by a registered developer.
/// After an update the old entry stays in the list, switched on, but it does not work for the new version.
public enum Trust {
    /// Noted at the very first launch, when no version could have had the permission yet.
    public static let new = "new"

    /// Is an entry of an older version in the way?
    /// - known: the version that had the permission; `new`: none so far; nil: Kinetika was used before it kept this note.
    /// - current: how macOS recognises this version.
    public static func isStale(trusted: Bool, known: String?, current: String?) -> Bool {
        guard !trusted, let current else { return false }
        return known != new && known != current
    }

    public static var advice: String {
        L("Kinetika was updated, but macOS still keeps the permission of the old version. System Settings → Privacy & Security → Accessibility: select Kinetika and press −. Then press Allow in Kinetika's settings and turn it on in the list.")
    }
}
