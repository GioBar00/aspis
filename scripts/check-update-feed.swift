// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

// Checks the feed an installed Aspis reads (Sparkle's format) as Sparkle would: the feed and the image in it are signed with our key, and it names this
// version and this image. Sparkle's own tools check a signature only with the private key at hand.
//
//   swift scripts/check-update-feed.swift APPCAST.xml IMAGE.dmg PUBLIC_KEY VERSION BUILD ADDRESS_OF_THE_IMAGE

import CryptoKit
import Foundation

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data("ERROR: \(text)\n".utf8))
    exit(1)
}

let given = CommandLine.arguments.dropFirst().map { $0 }
guard given.count == 6 else { fail("Usage: check-update-feed.swift APPCAST.xml IMAGE.dmg PUBLIC_KEY VERSION BUILD ADDRESS") }
let (publicKey, version, build, address) = (given[2], given[3], given[4], given[5])
guard let feed = try? Data(contentsOf: URL(fileURLWithPath: given[0])),
      let image = try? Data(contentsOf: URL(fileURLWithPath: given[1])) else { fail("The feed or the image cannot be read.") }
guard let raw = Data(base64Encoded: publicKey), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { fail("The public key is malformed.") }

func signed(_ data: Data, _ signature: String?) -> Bool {
    guard let signature, let bytes = Data(base64Encoded: signature) else { return false }
    return key.isValidSignature(bytes, for: data)
}

// The last comment holds the signature of everything before it.
guard let block = feed.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards),
      let text = String(data: feed[block.upperBound...], encoding: .utf8) else { fail("The feed is not signed.") }
let signature = text.split(separator: "\n").first { $0.hasPrefix("edSignature:") }?.dropFirst("edSignature:".count).trimmingCharacters(in: .whitespaces)
let content = Data(feed[..<block.lowerBound])
guard signed(content, signature) else { fail("The feed is signed with another key, or was changed afterwards.") }

guard let document = try? XMLDocument(data: content, options: .nodeLoadExternalEntitiesNever),
      let items = try? document.nodes(forXPath: "/rss/channel/item"), items.count == 1, let item = items.first as? XMLElement,
      let channel = item.parent as? XMLElement else {
    fail("The feed does not have exactly one version.")
}
func value(_ name: String) -> String { item.elements(forName: name).first?.stringValue ?? "" }
guard value("sparkle:version") == build, value("sparkle:shortVersionString") == version else {
    fail("The feed names \(value("sparkle:shortVersionString")) (\(value("sparkle:version"))), not \(version) (\(build)).")
}
// Sparkle looks for the app beside the version, not in it, and refuses the whole feed if it is not there.
guard channel.elements(forName: "sparkle:bundleIdentifier").contains(where: { $0.stringValue == "dev.barbiero.aspis" }) else {
    fail("The feed does not say, beside the version, that it is for Aspis.")
}
guard let enclosure = item.elements(forName: "enclosure").first else { fail("The feed has no image.") }
func attribute(_ name: String) -> String { enclosure.attribute(forName: name)?.stringValue ?? "" }
guard attribute("url") == address else { fail("The feed names the image at \(attribute("url")), not \(address).") }
guard attribute("length") == String(image.count), signed(image, attribute("sparkle:edSignature")) else {
    fail("The image is not the one the feed was made for.")
}
print("The feed names \(version) (\(build)), and the feed and the image are signed with our key.")
