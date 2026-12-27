// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing

@testable import VimactionCore

@Suite struct ConfigFileTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path

    func permissions(_ path: String) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    }

    @Test func createsPrivatelyAndNeverTouchesWhatExists() throws {
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let path = folder + "/sub/config.json"
        try ConfigFile.createIfMissing(atPath: path, contents: "{}")
        #expect(try permissions(path) == 0o600)
        #expect(try permissions(folder + "/sub") == 0o700)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        try ConfigFile.createIfMissing(atPath: path, contents: "other")
        #expect(try permissions(path) == 0o644)
        #expect(ConfigFile.read(atPath: path) == Data("{}".utf8))
    }

    @Test func readsRegularFilesAndLinksToThemOnly() throws {
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let file = folder + "/real"
        try Data("{}".utf8).write(to: URL(fileURLWithPath: file))
        try FileManager.default.createSymbolicLink(atPath: folder + "/link", withDestinationPath: file)
        #expect(ConfigFile.read(atPath: folder + "/link") == Data("{}".utf8))

        #expect(mkfifo(folder + "/pipe", 0o600) == 0)
        #expect(ConfigFile.read(atPath: folder + "/pipe") == nil)
        #expect(ConfigFile.read(atPath: folder) == nil)
        #expect(ConfigFile.read(atPath: folder + "/missing") == nil)

        try Data(count: ConfigFile.maximumSize + 1).write(to: URL(fileURLWithPath: folder + "/large"))
        #expect(ConfigFile.read(atPath: folder + "/large") == nil)
    }
}
