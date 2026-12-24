// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import CryptoKit
import Foundation

/// Parsed target from a filter list's `! Diff-Path:` header.
public struct DiffPatchReference: Equatable, Sendable {
    public let patchURL: URL
    public let patchName: String?
}

/// One named RCS diff section extracted from a uBlock Origin `.patch` bundle.
public struct DiffPatchBlock: Equatable, Sendable {
    public let name: String?
    public let expectedSHA1Prefix: String?
    public let commands: [String]
}

public enum DiffPatchExtractionResult: Equatable, Sendable {
    case found(DiffPatchBlock)
    /// Valid patch bundle fetched, but this list had no changes in this patch window.
    case unchangedInBundle
    /// File was not a valid uBO patch bundle (fall back to full HTTPS fetch).
    case invalidPatchFile
}

public enum DifferentialPatchError: Error, LocalizedError, Equatable, Sendable {
    case invalidCommand(String)
    case nonMonotonicOffset(line: Int, cursor: Int)
    case outOfBounds(line: Int, count: Int, totalLines: Int)
    case unexpectedEOF
    case invalidChecksum(String)
    case checksumMismatch(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .invalidCommand(let line):
            "Invalid RCS diff command: \(line)"
        case .nonMonotonicOffset(let line, let cursor):
            "RCS diff command targeted line \(line) behind current cursor \(cursor)."
        case .outOfBounds(let line, let count, let total):
            "RCS diff range (\(line), count \(count)) exceeds base list (\(total) lines)."
        case .unexpectedEOF:
            "RCS patch ended unexpectedly while reading added lines."
        case .invalidChecksum(let value):
            "RCS patch checksum '\(value)' must be 8–40 hexadecimal characters."
        case .checksumMismatch(let expected, let actual):
            "Patched list SHA-1 (\(actual.prefix(10))) did not match expected prefix (\(expected))."
        }
    }
}

/// Pure Swift implementation of uBlock Origin's `! Diff-Path:` RCS differential patching protocol.
///
/// Reduces filter-list update bandwidth by fetching small RCS `.patch` bundles, applying
/// `d<line> <count>` / `a<line> <count>` operations locally with overflow-safe bounds checks,
/// monotonic offset validation, and mandatory ≥8-hex-char SHA-1 checksum verification.
public enum DifferentialPatcher {
    public static let minChecksumHexLength = 8
    public static let maxChecksumHexLength = 40

    /// Resolves a `! Diff-Path:` header value relative to the list's origin URL.
    /// Rejects unexpanded templates (`%diffpath%`), non-HTTPS schemes, and cross-origin hosts.
    public static func parseDiffReference(
        diffPath rawPath: String?,
        sourceURL: URL
    ) -> DiffPatchReference? {
        guard let rawPath else { return nil }
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("%"),
              !trimmed.contains(" ")
        else {
            return nil
        }

        let hashIndex = trimmed.firstIndex(of: "#") ?? trimmed.endIndex
        let pathPart = String(trimmed[..<hashIndex])
        let fragment = String(trimmed[hashIndex...].dropFirst())

        guard !pathPart.isEmpty,
              let resolved = URL(string: pathPart, relativeTo: sourceURL)?.absoluteURL,
              resolved.scheme?.lowercased() == "https",
              let resolvedHost = resolved.host?.lowercased(),
              let sourceHost = sourceURL.host?.lowercased(),
              resolvedHost == sourceHost,
              !EphemeralHTTPSClient.isDisallowedHost(resolvedHost)
        else {
            return nil
        }

        return DiffPatchReference(patchURL: resolved, patchName: fragment.isEmpty ? nil : fragment)
    }

    /// Validates that a patch SHA-1 prefix is 8–40 ASCII hexadecimal characters.
    public static func isValidSHA1Prefix(_ candidate: String?) -> Bool {
        guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.count >= minChecksumHexLength,
              raw.count <= maxChecksumHexLength
        else {
            return false
        }
        return raw.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66) || (b >= 0x41 && b <= 0x46)
        }
    }

    /// Extracts the matching `diff name:... lines:... checksum:...` block from a uBO `.patch` bundle.
    public static func extractPatchBlock(
        from patchFileText: String,
        patchName: String?
    ) -> DiffPatchExtractionResult {
        let normalized = patchFileText.replacingOccurrences(of: "\r\n", with: "\n")
        let allLines = splitLinesPreservingStructure(normalized).lines

        var index = 0
        var parsedSectionCount = 0
        var singleFallback: DiffPatchBlock?

        while index < allLines.count {
            let line = allLines[index]
            if line.isEmpty {
                index += 1
                continue
            }

            guard line.hasPrefix("diff ") else {
                // Unexpected non-diff content at top level (e.g. HTML error page)
                if parsedSectionCount == 0 {
                    return .invalidPatchFile
                }
                index += 1
                continue
            }

            let fields = parseDiffHeader(line)
            guard let expectedLineCount = fields.lines,
                  expectedLineCount >= 0
            else {
                return .invalidPatchFile
            }
            index += 1
            // Overflow-safe remaining-line check (`index + expectedLineCount` could trap on Int.max)
            let remaining = allLines.count - index
            guard expectedLineCount <= remaining else {
                return .invalidPatchFile
            }

            let commands = Array(allLines[index..<(index + expectedLineCount)])
            index += expectedLineCount
            parsedSectionCount += 1

            let block = DiffPatchBlock(
                name: fields.name,
                expectedSHA1Prefix: fields.checksum,
                commands: commands
            )

            if let targetName = patchName {
                if fields.name == targetName {
                    guard isValidSHA1Prefix(fields.checksum) else {
                        return .invalidPatchFile
                    }
                    return .found(block)
                }
            } else if parsedSectionCount == 1 {
                singleFallback = block
            }
        }

        if patchName != nil {
            return parsedSectionCount > 0 ? .unchangedInBundle : .invalidPatchFile
        }
        // Without a name only a bundle with one section is clear.
        if parsedSectionCount == 1, let singleFallback, isValidSHA1Prefix(singleFallback.expectedSHA1Prefix) {
            return .found(singleFallback)
        }
        return .invalidPatchFile
    }

    /// Applies GNU `diff -n` (RCS) commands to `baseText` with overflow-safe bounds checks,
    /// monotonic cursor enforcement, and strict ≥8-hex-char SHA-1 checksum validation.
    public static func applyRCSPatch(
        baseText: String,
        commands: [String],
        expectedSHA1Prefix: String? = nil
    ) throws -> String {
        if let expectedSHA1Prefix {
            guard isValidSHA1Prefix(expectedSHA1Prefix) else {
                throw DifferentialPatchError.invalidChecksum(expectedSHA1Prefix)
            }
        }

        let baseUsedCRLF = baseText.contains("\r\n")
        let normalizedBase = baseText.replacingOccurrences(of: "\r\n", with: "\n")
        let split = splitLinesPreservingStructure(normalizedBase)
        let baseLines = split.lines

        var output: [String] = []
        output.reserveCapacity(baseLines.count)

        var cursor = 0 // 0-based index into baseLines
        var cmdIdx = 0

        while cmdIdx < commands.count {
            let command = commands[cmdIdx]
            cmdIdx += 1
            if command.isEmpty { continue }

            guard let op = command.first, op == "d" || op == "a" else {
                throw DifferentialPatchError.invalidCommand(command)
            }

            let parts = command.dropFirst().split(separator: " ")
            guard parts.count == 2,
                  let lineNum = Int(parts[0]),
                  let count = Int(parts[1]),
                  count >= 0
            else {
                throw DifferentialPatchError.invalidCommand(command)
            }

            if op == "d" {
                guard lineNum >= 1, count >= 1 else {
                    throw DifferentialPatchError.invalidCommand(command)
                }
                let startZero = lineNum - 1
                guard startZero >= cursor else {
                    throw DifferentialPatchError.nonMonotonicOffset(line: lineNum, cursor: cursor)
                }
                // Overflow-safe check: startZero + count <= baseLines.count
                guard startZero <= baseLines.count, count <= baseLines.count - startZero else {
                    throw DifferentialPatchError.outOfBounds(line: lineNum, count: count, totalLines: baseLines.count)
                }
                if cursor < startZero {
                    output.append(contentsOf: baseLines[cursor..<startZero])
                }
                cursor = startZero + count
            } else {
                // `a<after> <count>` inserts `count` lines after 1-based line `after` (`a0` = prepend)
                guard lineNum >= 0, lineNum <= baseLines.count else {
                    throw DifferentialPatchError.outOfBounds(line: lineNum, count: count, totalLines: baseLines.count)
                }
                // An `a` line may follow the lines a `d` just deleted (lineNum == cursor), but never go back.
                guard lineNum >= cursor else {
                    throw DifferentialPatchError.nonMonotonicOffset(line: lineNum, cursor: cursor)
                }
                if cursor < lineNum {
                    output.append(contentsOf: baseLines[cursor..<lineNum])
                    cursor = lineNum
                }
                // Overflow-safe check: cmdIdx + count <= commands.count
                let remainingCommands = commands.count - cmdIdx
                guard count <= remainingCommands else {
                    throw DifferentialPatchError.unexpectedEOF
                }
                output.append(contentsOf: commands[cmdIdx..<(cmdIdx + count)])
                cmdIdx += count
            }
        }

        if cursor < baseLines.count {
            output.append(contentsOf: baseLines[cursor...])
        }

        func text(separator: String, endsWithNewline: Bool) -> String {
            output.joined(separator: separator) + (endsWithNewline && !output.isEmpty ? separator : "")
        }
        guard let expected = expectedSHA1Prefix?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return text(separator: "\n", endsWithNewline: split.hadTrailingNewline)
        }

        // The checksum tells which line endings the publisher used.
        var firstHash = ""
        for separator in baseUsedCRLF ? ["\n", "\r\n"] : ["\n"] {
            for endsWithNewline in [split.hadTrailingNewline, !split.hadTrailingNewline] {
                let candidate = text(separator: separator, endsWithNewline: endsWithNewline)
                let hash = sha1Hex(candidate)
                if hash.hasPrefix(expected) { return candidate }
                if firstHash.isEmpty { firstHash = hash }
            }
        }

        throw DifferentialPatchError.checksumMismatch(expected: expected, actual: firstHash)
    }

    public static func sha1Hex(_ text: String) -> String {
        Insecure.SHA1.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    // MARK: - Private Helpers

    private static func splitLinesPreservingStructure(_ normalized: String) -> (lines: [String], hadTrailingNewline: Bool) {
        if normalized.isEmpty {
            return ([], false)
        }
        let hadTrailing = normalized.hasSuffix("\n")
        var pieces = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if hadTrailing, pieces.last == "" {
            pieces.removeLast()
        }
        return (pieces, hadTrailing)
    }

    private static func parseDiffHeader(_ line: String) -> (name: String?, lines: Int?, checksum: String?) {
        var name: String?
        var lines: Int?
        var checksum: String?

        for token in line.dropFirst(5).split(separator: " ") {
            guard let colon = token.firstIndex(of: ":") else { continue }
            let key = token[..<colon]
            let val = String(token[token.index(after: colon)...])
            switch key {
            case "name": name = val
            case "lines": lines = Int(val)
            case "checksum": checksum = val
            default: break
            }
        }
        return (name, lines, checksum)
    }
}
