import Foundation

/// Pointy started as a fork of TinyHand. On the first launch, copy the TinyHand
/// settings and custom hands across once, so switching keeps the user's setup.
enum TinyHandMigration {
    private static let doneKey = "migratedFromTinyHand"
    private static let sourceDomains = ["com.kamranahmed.tinyhand.dev", "com.kamranahmed.tinyhand"]
    /// Left out so Pointy sets these up for itself: its own login item, its own
    /// welcome (which asks for the permissions again), AppKit's window state (NS…)
    /// and Sparkle's update state (SU…).
    private static let skippedKeys: Set<String> = ["loginItemSetUp", "welcomeShown"]

    static func runOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else {
            return
        }
        defaults.set(true, forKey: doneKey)

        if let (domain, values) = newestSource() {
            var copied = 0
            for (key, value) in values where !skippedKeys.contains(key) && !key.hasPrefix("NS") && !key.hasPrefix("SU") {
                defaults.set(value, forKey: key)
                copied += 1
            }
            Log.write("migration: copied \(copied) settings from \(domain)")
        }
        copyCustomHands()
    }

    /// The TinyHand settings domain the user changed most recently.
    private static func newestSource() -> (String, [String: Any])? {
        let prefs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        let found = sourceDomains.compactMap { domain -> (String, [String: Any], Date)? in
            guard let values = UserDefaults.standard.persistentDomain(forName: domain), !values.isEmpty else {
                return nil
            }
            let file = prefs.appendingPathComponent("\(domain).plist")
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (domain, values, modified ?? .distantPast)
        }
        return found.max { $0.2 < $1.2 }.map { ($0.0, $0.1) }
    }

    private static func copyCustomHands() {
        let fm = FileManager.default
        let old = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TinyHand/Hands")
        let new = CustomHands.directory
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else {
            return
        }
        do {
            try fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: old, to: new)
            Log.write("migration: copied custom hands from \(old.path)")
        } catch {
            Log.write("migration: copying custom hands failed: \(error.localizedDescription)")
        }
    }
}
