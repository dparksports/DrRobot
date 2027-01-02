import Foundation

/// Single source of truth for the version — date-based (release day, zero-padded
/// so it sorts correctly and is a valid CFBundleShortVersionString).
/// `Scripts/make_app.sh` injects it into Info.plist; `Scripts/ci.sh` derives
/// artifact names from it. Bump here on release day, nowhere else.
public enum AppVersion {
    public static let current = "2027.01.01.11"
}
