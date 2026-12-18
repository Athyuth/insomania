import Foundation
import Darwin

// Only replace links after the entire signed generation is ready. The old target
// stays valid for readers that resolved the previous link before publication.
let files = FileManager.default
let generation = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let output = URL(fileURLWithPath: ".build", isDirectory: true)
let bundle = "Insomania.app"
let icons = "AppIcon.iconset"

func publish(_ name: String, target: String) throws {
    let path = output.appendingPathComponent(name).path
    if (try? files.destinationOfSymbolicLink(atPath: path)) == target { return }
    let staged = output.appendingPathComponent(".publish-" + UUID().uuidString).path
    try files.createSymbolicLink(atPath: staged, withDestinationPath: target)
    defer { try? files.removeItem(atPath: staged) }
    // Swap also handles the first migration from real, non-empty directories.
    if renamex_np(staged, path, UInt32(RENAME_SWAP)) == 0 { return }
    guard errno == ENOENT, rename(staged, path) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

do {
    guard files.isExecutableFile(atPath: generation.appendingPathComponent(bundle + "/Contents/MacOS/Insomania").path),
          files.fileExists(atPath: generation.appendingPathComponent(icons + "/icon_256x256@2x.png").path)
    else { throw CocoaError(.fileNoSuchFile) }
    try publish("current", target: generation.path)
    try publish(icons, target: "current/" + icons)
    try publish(bundle, target: "current/" + bundle)
} catch {
    FileHandle.standardError.write(Data("Could not publish build: \(error)\n".utf8))
    exit(1)
}
