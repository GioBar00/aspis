// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import CloudKit

/// The user's private database in the container `iCloud.` + bundle ID. An app without the entitlement for it crashes when it asks
/// for it, so this happens only once sync is on.
///
/// Released versions use the names in here, and a CloudKit schema can only grow: never rename or reuse them.
struct CloudKitSettingsCloud: SettingsCloud {
    private static let zone = CKRecordZone.ID(zoneName: "Settings")
    private static let recordType = "Settings"
    /// Encrypted by the device. With Advanced Data Protection only the user has the key, otherwise Apple keeps it.
    private static let dataField = "data"

    private var database: CKDatabase { CKContainer.default().privateCloudDatabase }

    func account() async throws -> String {
        try await asking {
            let container = CKContainer.default()
            switch try await container.accountStatus() {
            case .available: return try await container.userRecordID().recordName
            case .noAccount, .restricted: throw SyncProblem.signedOut
            default: throw SyncProblem.unreachable
            }
        }
    }

    func load(_ parts: [SyncedPart]) async throws -> [SyncedPart: CloudCopy]? {
        try await asking {
            do {
                let answers = try await database.records(for: parts.map(Self.id))
                return try parts.reduce(into: [:]) { copies, part in
                    guard let answer = answers[Self.id(part)] else { return }
                    do {
                        copies[part] = try Self.copy(of: answer.get())
                    } catch let error as CKError where error.code == .unknownItem {
                        return // This part was never saved.
                    }
                }
            } catch let error as CKError where Self.isPlaceMissing(error) {
                return nil
            }
        }
    }

    func createPlace() async throws {
        try await asking { _ = try await database.save(CKRecordZone(zoneID: Self.zone)) }
    }

    func save(_ data: Data, as part: SyncedPart, replacing old: CloudCopy?) async throws -> Bool {
        try await asking {
            let record = try old.map { try Self.record(from: $0) } ?? CKRecord(recordType: Self.recordType, recordID: Self.id(part))
            record.encryptedValues[Self.dataField] = data
            do {
                _ = try await database.save(record)
                return true
            } catch let error as CKError where error.code == .serverRecordChanged || Self.isPlaceMissing(error) {
                return false // Another device saved or deleted something.
            }
        }
    }

    func deleteEverything() async throws {
        try await asking {
            do {
                _ = try await database.deleteRecordZone(withID: Self.zone)
            } catch let error as CKError where Self.isPlaceMissing(error) {
                return // Another device was faster.
            }
        }
    }

    // MARK: - Records

    private static func id(_ part: SyncedPart) -> CKRecord.ID { CKRecord.ID(recordName: part.rawValue, zoneID: zone) }

    private static func copy(of record: CKRecord) throws -> CloudCopy {
        // Without the data, a newer version keeps it somewhere else.
        guard let data = record.encryptedValues[dataField] as? Data else { throw SyncProblem.needsNewerVersion }
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        return CloudCopy(data: data, version: archiver.encodedData)
    }

    private static func record(from copy: CloudCopy) throws -> CKRecord {
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: copy.version)
        defer { unarchiver.finishDecoding() }
        guard let record = CKRecord(coder: unarchiver) else { throw SyncProblem.needsNewerVersion }
        return record
    }

    // MARK: - Errors

    private static func isPlaceMissing(_ error: CKError) -> Bool {
        if [.zoneNotFound, .userDeletedZone].contains(error.code) { return true }
        let parts = (error.partialErrorsByItemID ?? [:]).values.compactMap { $0 as? CKError }
        return parts.contains { [.zoneNotFound, .userDeletedZone].contains($0.code) }
    }

    private func asking<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as CKError {
            throw switch error.code {
            case .notAuthenticated: SyncProblem.signedOut
            case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy, .accountTemporarilyUnavailable:
                SyncProblem.unreachable
            case .quotaExceeded: SyncProblem.storageFull
            case .limitExceeded: SyncProblem.tooLarge
            default: SyncProblem.other(error.localizedDescription)
            }
        }
    }
}
