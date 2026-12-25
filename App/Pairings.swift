import Combine
import CryptoKit
import Foundation

/// The Macs this one is paired with, and this Mac's own ID.
///
/// Kept in a file that only this user can read. Not in the keychain: that asks for permission again after every update
/// of an app without a developer signature.
final class Pairings: ObservableObject {
    static let shared = Pairings(folder: URL.applicationSupportDirectory.appending(path: "MacSurround"))

    struct Mac: Codable, Identifiable, Equatable {
        var id: DeviceID
        var name: String
        var key: Data
    }

    private struct File: Codable {
        var id = DeviceID()
        var macs: [Mac] = []
    }

    /// For the lists on screen. Changed on the main queue only.
    @Published private(set) var macs: [Mac] = []
    let id: DeviceID
    /// Set when the pairings cannot be kept.
    @Published private(set) var problem: String?

    private let url: URL
    private let lock = Lock()
    /// The same, for the network queues.
    private var keys: [DeviceID: SymmetricKey] = [:]

    init(folder: URL) {
        url = folder.appending(path: "pairings.json")
        var file = File()
        var isNew = true
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(File.self, from: data) {
            file = saved
            isNew = false
        } else if FileManager.default.fileExists(atPath: url.path) {
            // Damaged or not readable. Kept aside, so nothing is lost for good.
            try? FileManager.default.moveItem(at: url, to: folder.appending(path: "pairings-damaged-\(UUID().uuidString).json"))
        }
        id = file.id
        macs = file.macs.filter { $0.key.count == 32 }
        keys = Dictionary(macs.map { ($0.id, SymmetricKey(data: $0.key)) }, uniquingKeysWith: { $1 })
        if isNew { save() }
    }

    /// Can be called from any queue.
    func key(for id: DeviceID) -> SymmetricKey? { lock.sync { keys[id] } }

    func add(_ mac: PairedMac) {
        lock.sync { keys[mac.id] = mac.key }
        onMain {
            self.macs.removeAll { $0.id == mac.id }
            self.macs.append(Mac(id: mac.id, name: mac.name, key: mac.key.withUnsafeBytes { Data($0) }))
            self.macs.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self.save()
        }
    }

    func forget(_ id: DeviceID) {
        lock.sync { keys[id] = nil }
        onMain {
            self.macs.removeAll { $0.id == id }
            self.save()
        }
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func save() {
        do {
            let files = FileManager.default
            let folder = url.deletingLastPathComponent()
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Private from the moment it exists, and swapped in whole.
            let new = folder.appending(path: "pairings-\(UUID().uuidString).tmp")
            guard files.createFile(atPath: new.path, contents: try JSONEncoder().encode(File(id: id, macs: macs)), attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            guard rename(new.path, url.path) == 0 else {
                try? files.removeItem(at: new)
                throw CocoaError(.fileWriteUnknown)
            }
            problem = nil
        } catch {
            problem = "Pairings could not be saved, so the PIN will be needed again next time: \(error.localizedDescription)"
        }
    }
}
