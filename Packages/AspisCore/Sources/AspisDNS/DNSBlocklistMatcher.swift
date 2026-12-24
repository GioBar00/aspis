// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@_exported import AspisModel
import CryptoKit
import Foundation

/// Zero-copy binary domain table backed by `mmap`-loaded `dns-blocklist.bin` (`ADNS` v1).
/// Keeps dirty heap usage near zero inside iOS's 50 MB NetworkExtension Jetsam budget.
public struct DNSBinaryBlocklistTable: Sendable, Equatable {
    private let data: Data
    public let blockedCount: Int
    private let blockedTableOffset: Int
    private let blockedBlobOffset: Int
    public let allowedCount: Int
    private let allowedTableOffset: Int
    private let allowedBlobOffset: Int
    public let sha256Hex: String

    public init?(data: Data) {
        guard data.count >= DNSDomainListCodec.binaryHeaderSize else { return nil }

        guard data.prefix(4).elementsEqual(DNSDomainListCodec.binaryMagic) else { return nil }

        let version = Self.readLE32(data, at: 4)
        guard version == DNSDomainListCodec.binaryVersion else { return nil }

        let bCount = Int(Self.readLE32(data, at: 8))
        let bTable = Int(Self.readLE32(data, at: 12))
        let bBlob = Int(Self.readLE32(data, at: 16))
        let aCount = Int(Self.readLE32(data, at: 20))
        let aTable = Int(Self.readLE32(data, at: 24))
        let aBlob = Int(Self.readLE32(data, at: 28))

        // Bounds-check header offsets & offset-table ranges up front so lookups never crash
        let bTableEnd = bTable + (bCount + 1) * 4
        let aTableEnd = aTable + (aCount + 1) * 4
        guard bTable >= DNSDomainListCodec.binaryHeaderSize,
              bTableEnd <= bBlob,
              bBlob <= aTable,
              aTableEnd <= aBlob,
              aBlob <= data.count
        else {
            return nil
        }

        let bLastOffset = Int(Self.readLE32(data, at: bTable + bCount * 4))
        let aLastOffset = Int(Self.readLE32(data, at: aTable + aCount * 4))
        guard bBlob + bLastOffset <= aTable, aBlob + aLastOffset <= data.count else {
            return nil
        }

        let digestRange = (data.startIndex + 32)..<(data.startIndex + 64)

        self.data = data
        self.blockedCount = bCount
        self.blockedTableOffset = bTable
        self.blockedBlobOffset = bBlob
        self.allowedCount = aCount
        self.allowedTableOffset = aTable
        self.allowedBlobOffset = aBlob
        self.sha256Hex = hexadecimal(data[digestRange])
    }

    /// Loads `dns-blocklist.bin` with `.mappedIfSafe` (`mmap`) so iOS Jetsam treats pages as clean evictable VM.
    public static func loadMapped(from url: URL) -> DNSBinaryBlocklistTable? {
        guard let mapped = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return nil
        }
        return DNSBinaryBlocklistTable(data: mapped)
    }

    public func containsBlocked(_ domainUTF8: UnsafeBufferPointer<UInt8>) -> Bool {
        binarySearch(
            needle: domainUTF8,
            count: blockedCount,
            tableOffset: blockedTableOffset,
            blobOffset: blockedBlobOffset
        )
    }

    public func containsAllowed(_ domainUTF8: UnsafeBufferPointer<UInt8>) -> Bool {
        binarySearch(
            needle: domainUTF8,
            count: allowedCount,
            tableOffset: allowedTableOffset,
            blobOffset: allowedBlobOffset
        )
    }

    private func binarySearch(
        needle: UnsafeBufferPointer<UInt8>,
        count: Int,
        tableOffset: Int,
        blobOffset: Int
    ) -> Bool {
        guard count > 0, !needle.isEmpty else { return false }
        return data.withUnsafeBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.baseAddress else { return false }
            let totalBytes = rawBuffer.count
            var low = 0
            var high = count - 1

            while low <= high {
                let mid = low + ((high - low) >> 1)
                let startOff = Int(Self.readLE32Unchecked(base, at: tableOffset + mid * 4))
                let endOff = Int(Self.readLE32Unchecked(base, at: tableOffset + (mid + 1) * 4))
                guard endOff >= startOff, blobOffset + endOff <= totalBytes else { return false }

                let entryLen = endOff - startOff
                let entryPtr = base.advanced(by: blobOffset + startOff).assumingMemoryBound(to: UInt8.self)
                let cmp = Self.compareUTF8(entryPtr, entryLen, needle)
                if cmp == 0 {
                    return true
                } else if cmp < 0 {
                    low = mid + 1
                } else {
                    high = mid - 1
                }
            }
            return false
        }
    }

    private static func compareUTF8(
        _ lhs: UnsafePointer<UInt8>,
        _ lhsCount: Int,
        _ rhs: UnsafeBufferPointer<UInt8>
    ) -> Int {
        let minLen = min(lhsCount, rhs.count)
        for i in 0..<minLen {
            let a = lhs[i]
            let b = rhs[i]
            if a != b {
                return a < b ? -1 : 1
            }
        }
        if lhsCount == rhs.count { return 0 }
        return lhsCount < rhs.count ? -1 : 1
    }

    private static func readLE32(_ data: Data, at offset: Int) -> UInt32 {
        data.withUnsafeBytes { raw in
            readLE32Unchecked(raw.baseAddress!, at: offset)
        }
    }

    private static func readLE32Unchecked(_ base: UnsafeRawPointer, at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        memcpy(&value, base.advanced(by: offset), 4)
        return UInt32(littleEndian: value)
    }
}

/// Memory-compact domain suffix matcher for Layer 3 DNS filtering.
///
/// Supports either a zero-copy `mmap`-backed `DNSBinaryBlocklistTable` (used inside NetworkExtensions
/// to stay safely under iOS's 50 MB Jetsam cap) or an in-memory `Set<String>` (used in unit tests),
/// combined with a small overlay for user custom block/allow overrides and dynamic DoH self-protection.
///
/// Walks labels from most-specific (`safe.doubleclick.net`) to apex (`doubleclick.net`):
/// explicit allowlist entries win at equal or higher specificity over blocklist entries.
public struct DNSBlocklistMatcher: Sendable, Equatable {
    public enum Verdict: Equatable, Sendable {
        case blocked(matchedDomain: String)
        case allowed
    }

    private let binaryTable: DNSBinaryBlocklistTable?
    private let blockedDomains: Set<String>
    private let allowedDomains: Set<String>
    private let extraProtectedHosts: Set<String>
    public let sha256: String

    public init(
        blockedDomains: Set<String>,
        allowedDomains: Set<String> = [],
        extraProtectedHosts: Set<String> = [],
        sha256: String? = nil
    ) {
        self.binaryTable = nil
        self.blockedDomains = DNSDomainListCodec.normalizedSet(blockedDomains)
        self.allowedDomains = DNSDomainListCodec.normalizedSet(allowedDomains)
        self.extraProtectedHosts = DNSDomainListCodec.normalizedSet(extraProtectedHosts)
        self.sha256 = sha256 ?? hexadecimal(Self.computeSHA256(blocked: blockedDomains, allowed: allowedDomains))
    }

    /// Initializes a zero-copy `mmap`-backed matcher with tiny runtime user-override overlays.
    public init(
        binaryTable: DNSBinaryBlocklistTable,
        overlayBlocked: Set<String> = [],
        overlayAllowed: Set<String> = [],
        extraProtectedHosts: Set<String> = []
    ) {
        self.binaryTable = binaryTable
        self.blockedDomains = DNSDomainListCodec.normalizedSet(overlayBlocked)
        self.allowedDomains = DNSDomainListCodec.normalizedSet(overlayAllowed)
        self.extraProtectedHosts = DNSDomainListCodec.normalizedSet(extraProtectedHosts)
        self.sha256 = binaryTable.sha256Hex
    }

    public static let empty = DNSBlocklistMatcher(blockedDomains: [], allowedDomains: [], sha256: "empty")

    public var blockedCount: Int {
        (binaryTable?.blockedCount ?? 0) + blockedDomains.count
    }

    /// Evaluates a queried hostname against allowed & blocked domains in O(labels) with minimal allocation.
    public func evaluate(_ rawDomain: String) -> Verdict {
        let host = DNSDomainListCodec.normalizeDomain(rawDomain)
        guard !host.isEmpty else { return .allowed }

        // Always allow critical Apple/local bootstrap & DoH hosts (including user's custom DoH host)
        if Self.protectedHosts.contains(host) || extraProtectedHosts.contains(host) {
            return .allowed
        }

        // Walk most-specific -> apex (`a.b.c.com`, `b.c.com`, `c.com`) using UTF-8 byte offsets.
        let bytes = Array(host.utf8)
        var start = 0
        while start < bytes.count {
            let suffix = bytes[start...]
            if Self.isListed(suffix, in: allowedDomains, or: binaryTable?.containsAllowed) { return .allowed }
            if Self.isListed(suffix, in: blockedDomains, or: binaryTable?.containsBlocked) {
                return .blocked(matchedDomain: String(decoding: suffix, as: UTF8.self))
            }
            start = (suffix.firstIndex(of: UInt8(ascii: ".")) ?? bytes.endIndex) + 1
        }
        return .allowed
    }

    /// Makes a string only for the sets, which are mostly empty next to a table.
    private static func isListed(
        _ name: ArraySlice<UInt8>,
        in domains: Set<String>,
        or tableContains: ((UnsafeBufferPointer<UInt8>) -> Bool)?
    ) -> Bool {
        if let tableContains, name.withUnsafeBufferPointer(tableContains) { return true }
        return !domains.isEmpty && domains.contains(String(decoding: name, as: UTF8.self))
    }

    /// Serializes blocked & filter-list allowed domains into a `dns-blocklist.bin` (`ADNS` v1) binary table
    /// with embedded SHA-256 digest.
    public static func serializeBinaryTable(
        blocked: Set<String>,
        allowed: Set<String> = []
    ) -> (data: Data, sha256Hex: String) {
        let digest = computeSHA256(blocked: blocked, allowed: allowed)
        let data = DNSDomainListCodec.serializeBinary(blocked: blocked, allowed: allowed, sha256Bytes: digest)
        return (data, hexadecimal(digest))
    }

    private static func computeSHA256(blocked: Set<String>, allowed: Set<String>) -> [UInt8] {
        var hasher = SHA256()
        hasher.update(data: DNSDomainListCodec.serialize(blocked))
        hasher.update(data: [0x1F])
        hasher.update(data: DNSDomainListCodec.serialize(allowed))
        return Array(hasher.finalize())
    }

    /// Built-in upstream DoH & Apple captive-portal hosts that must never be self-blocked.
    private static let protectedHosts: Set<String> = [
        "dns.quad9.net",
        "cloudflare-dns.com",
        "one.one.one.one",
        "captive.apple.com"
    ]
}

private func hexadecimal(_ bytes: some Sequence<UInt8>) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}
