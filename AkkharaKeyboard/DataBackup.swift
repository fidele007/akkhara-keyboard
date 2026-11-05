//
//  DataBackup.swift
//  AkkharaKeyboard
//
//  Everything the app and keyboard keep, in one file to save and restore:
//  the settings in the App Group, and the keyboard's learned data, which
//  the keyboard copies there for us (SharedStore.keyboardDataURL).
//

import Foundation

enum DataBackup {

    enum Failure: LocalizedError {
        case unreadable, noAppGroup

        var errorDescription: String? {
            switch self {
            case .unreadable: SharedStore.localized("This isn’t an Akkhara Keyboard backup.")
            case .noAppGroup: SharedStore.localized("This install can’t share data with the keyboard.")
            }
        }
    }

    private static let version = 1

    /// The backup as a binary property list: the settings, and the
    /// keyboard's files by name.
    static func encode(settings: [String: Any], files: [String: Data], photo: Data? = nil) throws -> Data {
        var backup: [String: Any] = ["version": version, "settings": settings, "keyboard": files]
        backup["photo"] = photo
        return try PropertyListSerialization.data(fromPropertyList: backup, format: .binary, options: 0)
    }

    /// Reads a backup made by `encode`. Only plain file names are kept, so a
    /// crafted file can't write outside the keyboard's folder.
    static func decode(_ data: Data) throws -> (settings: [String: Any], files: [String: Data], photo: Data?) {
        guard let backup = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              backup["version"] as? Int == version,
              let settings = backup["settings"] as? [String: Any],
              let files = backup["keyboard"] as? [String: Data] else { throw Failure.unreadable }
        return (settings, files.filter { name, _ in
            !name.hasPrefix(".") && (name as NSString).lastPathComponent == name
        }, backup["photo"] as? Data)
    }

    /// Writes this install's backup to a temporary file for the share sheet,
    /// which deletes it when done.
    static func export() throws -> URL {
        guard let defaults = SharedStore.defaults else { throw Failure.noAppGroup }
        defaults.synchronize()
        var settings = defaults.persistentDomain(forName: SharedStore.appGroupID) ?? [:]
        SharedStore.installOnlyKeys.forEach { settings[$0] = nil }
        // Pinned snippets only: the rest is whatever was copied lately, passwords included.
        settings[SharedStore.clipboardItemsKey] = try? JSONEncoder().encode(SharedStore.clipboardItems.filter(\.pinned))
        var files: [String: Data] = [:]
        if let folder = SharedStore.keyboardDataURL,
           let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) {
            for name in names {
                files[name] = try? Data(contentsOf: folder.appendingPathComponent(name))
            }
        }
        let day = Date().formatted(.iso8601.year().month().day())
        try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)
        let url = exportFolder.appendingPathComponent("Akkhara Backup \(day).plist")
        let photo = SharedStore.backgroundImageColor == nil ? nil : SharedStore.backgroundImageURL.flatMap { try? Data(contentsOf: $0) }
        try encode(settings: settings, files: files, photo: photo).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    private static let exportFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Backup")

    /// Deletes the file `export` wrote, once it has been shared.
    static func removeExport() {
        try? FileManager.default.removeItem(at: exportFolder)
    }

    /// Replaces this install's settings and the keyboard's learned data with
    /// the backup's. The keyboard loads its part the next time it opens.
    static func restore(_ data: Data) throws {
        let backup = try decode(data)
        guard let defaults = SharedStore.defaults, let folder = SharedStore.keyboardDataURL else {
            throw Failure.noAppGroup
        }
        let installOnly = Set(SharedStore.installOnlyKeys)
        for key in (defaults.persistentDomain(forName: SharedStore.appGroupID) ?? [:]).keys
        where !installOnly.contains(key) && backup.settings[key] == nil {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in backup.settings where !installOnly.contains(key) {
            defaults.set(value, forKey: key)
        }
        // Saving the mappings bumps their version, so the keyboard rebuilds with them.
        SharedStore.customMappings = SharedStore.customMappings
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, file) in backup.files {
            try file.write(to: folder.appendingPathComponent(name), options: .atomic)
        }
        // The keyboard's background photo: the backup's, or none. A new stamp makes it reload.
        if let url = SharedStore.backgroundImageURL {
            if let photo = backup.photo { try photo.write(to: url, options: .atomic) } else { try? FileManager.default.removeItem(at: url) }
        }
        SharedStore.backgroundImageStamp = Int(Date().timeIntervalSince1970)
        SharedStore.keyboardRestoreCount += 1
    }
}
