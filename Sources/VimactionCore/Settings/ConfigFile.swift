// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Reads and creates the config file without trusting what is found at its path.
public enum ConfigFile {
    public static let maximumSize = 64 * 1024

    /// Writes `contents` when there is nothing at `path`. What is there is left as it is,
    /// permissions included.
    public static func createIfMissing(atPath path: String, contents: String) throws {
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { return }
        try FileHandle(fileDescriptor: descriptor, closeOnDealloc: true).write(contentsOf: Data(contents.utf8))
    }

    /// The contents of a regular file of at most `maximumSize`, reached directly or through a
    /// link. Nil for anything else, such as a pipe, which would block the launch.
    public static func read(atPath path: String) -> Data? {
        // One descriptor, so that what is checked is what is read.
        let descriptor = open(path, O_RDONLY | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG, status.st_size <= maximumSize,
            let data = try? handle.read(upToCount: maximumSize + 1) ?? Data(), data.count <= maximumSize
        else { return nil }
        return data
    }
}
