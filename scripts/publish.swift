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

// Keep the current and two previous signed generations from this checkout.
// Only remove our own complete, non-symlink generations inside the build cache.
func pruneCache() throws {
    let cache = generation.deletingLastPathComponent()
    guard cache.lastPathComponent.range(of: "^local[.]insomania-[0-9a-f]{64}$", options: .regularExpression) != nil else { return }
    let entries = try files.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.isSymbolicLinkKey])
    let older = entries.compactMap { entry -> (URL, Int)? in
        guard entry.lastPathComponent != generation.lastPathComponent,
              entry.lastPathComponent.range(of: "^release[.][a-zA-Z0-9]{8}$", options: .regularExpression) != nil,
              (try? entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let data = try? Data(contentsOf: entry.appendingPathComponent(bundle + "/Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "local.insomania",
              let value = info["CFBundleVersion"] as? String, let number = Int(value)
        else { return nil }
        return (entry, number)
    }.sorted { $0.1 > $1.1 }
    for (entry, _) in older.dropFirst(2) { try files.removeItem(at: entry) }
}

do {
    guard files.isExecutableFile(atPath: generation.appendingPathComponent(bundle + "/Contents/MacOS/Insomania").path),
          files.fileExists(atPath: generation.appendingPathComponent(icons + "/icon_256x256@2x.png").path)
    else { throw CocoaError(.fileNoSuchFile) }
    try publish("current", target: generation.path)
    try publish(icons, target: "current/" + icons)
    try publish(bundle, target: "current/" + bundle)
    do { try pruneCache() }
    catch { FileHandle.standardError.write(Data("Cache cleanup failed: \(error)\n".utf8)) }
} catch {
    FileHandle.standardError.write(Data("Could not publish build: \(error)\n".utf8))
    exit(1)
}
