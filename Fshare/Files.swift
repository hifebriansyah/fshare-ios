import Foundation

enum Kind: String, CaseIterable, Sendable { case image, video, audio, pdf, text, other }

/// A file or a folder on the server. `previewType` is the type the server shows it as, nil when it has no preview.
struct SharedFile: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let size: Int64
    let addedAt: Date
    let previewType: String?
    /// the id of the folder it is in, nil at the top
    var folder: String?
    var isFolder = false
    var inTrash = false

    var kind: Kind {
        guard let previewType else { return .other }
        if previewType == "application/pdf" { return .pdf }
        return Kind.allCases.first { previewType.hasPrefix($0.rawValue + "/") } ?? .other
    }

    /// the server has small pictures of these only; the one of a HEIC comes from the phone that sent it
    var hasThumbnail: Bool { size > 0 && ["image/jpeg", "image/png", "image/heic"].contains(previewType) }
}

extension SharedFile {
    private enum Key: CodingKey { case id, name, size, addedAt, previewType, folder, isFolder, trashedAt }

    init(from decoder: any Decoder) throws {
        let o = try decoder.container(keyedBy: Key.self)
        let added = try o.decode(String.self, forKey: .addedAt)
        // the server writes up to nine decimals of a second, which no parser of iOS takes
        guard let date = try? Date(added.replacing(/\.[0-9]+/, with: ""), strategy: .iso8601) else {
            throw DecodingError.dataCorruptedError(forKey: .addedAt, in: o, debugDescription: "not a time")
        }
        self.init(id: try o.decode(String.self, forKey: .id), name: try o.decode(String.self, forKey: .name), size: try o.decode(Int64.self, forKey: .size),
                  addedAt: date, previewType: try o.decodeIfPresent(String.self, forKey: .previewType),
                  folder: try o.decodeIfPresent(String.self, forKey: .folder), isFolder: try o.decodeIfPresent(Bool.self, forKey: .isFolder) ?? false, inTrash: o.contains(.trashedAt))
    }
}

/// What is in a place: `path` are the folders from the top down to it, `files` the newest first.
struct Listed: Decodable, Equatable, Sendable {
    var path: [SharedFile]
    var folders: [SharedFile]
    var files: [SharedFile]
    /// with this the server can tell that nothing changed
    var tag: String?
}

/// Somebody in the photos. `face` is the address of a picture of them.
struct Person: Decodable, Identifiable, Equatable, Sendable {
    let id, name: String
    let count: Int
    let face: String
}

/// A folder and the way to it from the top.
struct FolderPath: Decodable, Identifiable, Sendable {
    let id, path: String
}

/// A day of the history and its files, from the oldest to the newest.
struct FileDay: Equatable, Identifiable {
    let date: Date
    let label: String
    let files: [SharedFile]
    var id: Date { date }
}

/// `files` come from the server, the newest first; the history is drawn with the newest at the bottom.
func timeline(_ files: [SharedFile], query: String, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> [FileDay] {
    let wanted = query.trimmingCharacters(in: .whitespaces)
    let found = files.filter { wanted.isEmpty || $0.name.localizedCaseInsensitiveContains(wanted) }
    let today = calendar.startOfDay(for: now)
    return Dictionary(grouping: found.reversed()) { calendar.startOfDay(for: $0.addedAt) }.sorted { $0.key < $1.key }.map { date, files in
        let label: String
        if date == today {
            label = "Today"
        } else if date == calendar.date(byAdding: .day, value: -1, to: today) {
            label = "Yesterday"
        } else {
            var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
            style.timeZone = calendar.timeZone
            label = date.formatted(style)
        }
        return FileDay(date: date, label: label, files: files)
    }
}

func sizeLabel(_ bytes: Int64, locale: Locale = .current) -> String {
    var size = Double(bytes)
    var units = ["B", "KB", "MB", "GB", "TB"][...]
    while size >= 1024, units.count > 1 {
        size /= 1024
        units.removeFirst()
    }
    return size.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + " " + units.first!
}

func durationLabel(_ seconds: Double) -> String {
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// A name the server takes: no slashes or control characters, not empty and at most 512 bytes (the end, with the extension, stays).
func uploadName(_ name: String?) -> String {
    let limit = 512
    var clean = String((name ?? "").map { "/\\".contains($0) || $0.unicodeScalars.contains { $0.properties.generalCategory == .control } ? "_" : $0 })
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty { clean = "Shared file" }
    if clean.utf8.count <= limit { return clean }
    let ext = clean.split(separator: ".", omittingEmptySubsequences: false).last!
    let end = ext.count > 16 || ext.count == clean.count ? "" : "." + ext
    var start = clean.dropLast(end.count)
    while start.utf8.count + end.utf8.count > limit { start.removeLast() }
    return start + end
}

/// "mf-asus.local" or "http://192.168.1.5:3004/" as the start of every address; nil when it is not one. Without a port it is 3004.
func serverAddress(_ text: String) -> String? {
    var typed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    while typed.hasSuffix("/") { typed.removeLast() }
    guard let m = typed.wholeMatch(of: #/(?:(https?)://)?([a-z0-9.-]+|\[[0-9a-f:.]+\])(?::([0-9]{1,5}))?/#) else { return nil }
    if let port = m.3 {
        guard let number = Int(port), (1...65535).contains(number) else { return nil }
        return "\(m.1 ?? "http")://\(m.2):\(port)"
    }
    return m.1.map { "\($0)://\(m.2)" } ?? "http://\(m.2):3004"
}

/// "mf-asus" for http://mf-asus.local:3004; an IP address stays whole.
func serverName(_ address: String) -> String {
    let host = address.components(separatedBy: "://").last!.replacing(/:[0-9]+$/, with: "")
    return host.contains(where: \.isLetter) && !host.hasPrefix("[") ? String(host.prefix { $0 != "." }) : host
}
