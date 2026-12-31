import Foundation

/// The one PC this watch controls. Kept in the app's own container, readable only after the
/// watch has been unlocked, and never backed up.
struct PairStore {
    struct Record: Codable {
        var id: Data
        var key: Data
        /// "address:port" for the Wi-Fi fallback, if the PC has it switched on.
        var host: String?
    }

    private static var url: URL {
        URL.applicationSupportDirectory.appending(path: "pair.json")
    }

    static func load() -> Record? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: d)
    }

    static func save(_ record: Record) -> Bool {
        do {
            try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var file = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? file.setResourceValues(values)
            return true
        } catch { return false }
    }
}
