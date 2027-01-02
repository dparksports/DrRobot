import Foundation

/// Single source of truth for the version — date-based with a zero-padded
/// two-digit daily postfix (`YYYY.MM.DD.NN`, e.g. `2027.01.02.01`) so versions
/// sort lexicographically and remain a valid `CFBundleShortVersionString`.
/// `Scripts/make_app.sh` injects it into Info.plist; `Scripts/ci.sh` derives
/// artifact names from it. Bump here on release day, nowhere else.
public enum AppVersion {
    public static let current = "2027.01.01.13"
}
