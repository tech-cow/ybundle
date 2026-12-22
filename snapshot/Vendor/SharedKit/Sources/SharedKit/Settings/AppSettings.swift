import Foundation

/// Snapshot uses only the center-lock preference from the original settings.
public struct AppSettings {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Extra key that, with Shift, grows a 1:1 selection from the click center.
    /// Shift itself is not stored and cannot be changed.
    public var squareCenterLockShortcut: SquareCenterLockShortcut {
        get {
            SquareCenterLockShortcut(
                storedKeyCode: defaults.object(forKey: "squareCenterLockKeyCode") as? Int,
                storedDisplayCharacter: defaults.string(forKey: "squareCenterLockDisplayCharacter")
            )
        }
        set {
            defaults.set(Int(newValue.keyCode), forKey: "squareCenterLockKeyCode")
            defaults.set(newValue.displayCharacter, forKey: "squareCenterLockDisplayCharacter")
        }
    }
}
