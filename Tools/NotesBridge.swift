#!/usr/bin/env swift
import Foundation
import CryptoKit

// Optional, local macOS bridge. Invoked with "swift Tools/NotesBridge.swift ...".
struct Receipt: Codable {
    var digest: String
    var noteID: String
    var version: String
    var rootFolder: String?
}

struct BridgeError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func digest(_ string: String) -> String {
    SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
}

func html(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&#39;")
}

func render(_ text: String, title: String) throws -> String? {
    let marker = try NSRegularExpression(pattern: #"(?s)<!-- polya ([A-Fa-f0-9-]{36}) -->\n(.*?)\n<!-- /polya \1 -->"#)
    let blocks = marker.matches(in: text, range: NSRange(text.startIndex..., in: text))
    guard !blocks.isEmpty else { return nil }
    guard blocks.count == text.components(separatedBy: "<!-- polya ").count - 1 else {
        throw BridgeError("Повреждены границы заметок.")
    }
    var result = "<h1>\(html(title))</h1>"
    var ids = Set<UUID>()
    for block in blocks {
        let id = (text as NSString).substring(with: block.range(at: 1))
        var lines = (text as NSString).substring(with: block.range(at: 2)).components(separatedBy: "\n")
        let captions = ["Открыть в Версо", "Открыть в Полях"]
        guard let last = lines.popLast(), last.hasSuffix(")"),
            let caption = captions.first(where: { last.hasPrefix("[\($0)](") }),
            let prefix = last.range(of: "]("),
            let url = URL(string: String(last[prefix.upperBound...].dropLast())),
            url.scheme == "polya-reader", url.host == "read", url.pathComponents.count == 5,
            url.lastPathComponent == id, let uuid = UUID(uuidString: id), ids.insert(uuid).inserted
        else {
            throw BridgeError("Проверьте ссылку и идентификатор заметки.")
        }
        for line in lines where !line.isEmpty {
            let heading = line.hasPrefix("## ")
            let quote = line.hasPrefix("> ")
            let clean = String(line.dropFirst(heading ? 3 : quote ? 2 : 0))
            let value = html(clean.replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression))
            if heading {
                result += "<h3>\(value)</h3>"
            } else if quote {
                result += "<blockquote>\(value)</blockquote>"
            } else {
                result += "<div>\(value)</div>"
            }
        }
        result += "<div><a href=\"\(html(url.absoluteString))\">\(caption)</a></div><div><br></div>"
    }
    return result
}

func update(title: String, rootFolder: String, folders: [String], content: String, previous: Receipt?) throws -> Receipt
{
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Notes.applescript")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try content.write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    task.arguments =
        [script.path, title, file.path, previous?.noteID ?? "", previous?.version ?? "", rootFolder] + folders
    task.standardOutput = pipe
    try task.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    let fields = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines).components(separatedBy: "\n")
    guard task.terminationStatus == 0, fields.count == 2, !fields[0].isEmpty else {
        throw BridgeError("Заметки не подтвердили запись.")
    }
    return Receipt(digest: digest(content), noteID: fields[0], version: fields[1], rootFolder: rootFolder)
}

func sync(_ root: URL, preview: Bool) throws {
    let fm = FileManager.default
    let storage = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        .appendingPathComponent("PolyaNotesBridge", isDirectory: true)
    guard
        let files = fm.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants])
    else {
        throw BridgeError("Проверьте путь к папке.")
    }
    var failures = 0
    for case let file as URL in files where file.pathExtension.lowercased() == "md" {
        do {
            let meta = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard meta.isRegularFile == true, meta.isSymbolicLink != true else { continue }
            let relative = Array(file.pathComponents.dropFirst(root.pathComponents.count))
            let title = file.deletingPathExtension().lastPathComponent
            let path = relative.joined(separator: "/")
            let text = try String(contentsOf: file, encoding: .utf8)
            guard let body = try render(text, title: title) else { continue }
            let state = storage.appendingPathComponent(digest(file.path) + ".json")
            let old =
                fm.fileExists(atPath: state.path)
                ? try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: state)) : nil
            // Receipts from the original release refer to the existing folder.
            let folder = old.map { $0.rootFolder ?? "Поля" } ?? "Версо"
            if preview { print("\(folder)/\(path.dropLast(3))\n\(body)"); continue }
            if old?.digest == digest(body) { continue }
            try fm.createDirectory(at: storage, withIntermediateDirectories: true)
            let receipt = try update(
                title: title, rootFolder: folder, folders: Array(relative.dropLast()), content: body, previous: old)
            try JSONEncoder().encode(receipt).write(to: state, options: .atomic)
            print("Сохранено — \(path)")
        } catch { failures += 1; print("\(file.lastPathComponent) — \(error.localizedDescription)") }
    }
    if failures > 0 { throw BridgeError("Пропущено файлов — \(failures).") }
}

let args = CommandLine.arguments
guard args.count == 3, ["--preview", "--sync", "--watch"].contains(args[1]) else {
    print("swift Tools/NotesBridge.swift --preview|--sync|--watch <папка>")
    exit(2)
}
let root = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
var folder: ObjCBool = false
guard FileManager.default.fileExists(atPath: root.path, isDirectory: &folder), folder.boolValue else {
    print("Укажите существующую папку."); exit(2)
}
repeat {
    do { try sync(root, preview: args[1] == "--preview") } catch {
        print(error.localizedDescription)
        if args[1] != "--watch" { exit(1) }
    }
    if args[1] == "--watch" { Thread.sleep(forTimeInterval: 20) }
} while args[1] == "--watch"
