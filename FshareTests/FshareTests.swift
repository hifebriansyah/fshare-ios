import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Fshare

struct FilesTests {
    private func file(_ id: String, _ at: String) throws -> SharedFile {
        try JSONDecoder().decode(SharedFile.self, from: Data(#"{"id":"\#(id)","name":"\#(id).txt","size":1,"addedAt":"\#(at)"}"#.utf8))
    }

    @Test func readsTheServersList() throws {
        let json = """
            [{"id":"a","name":"x.mp4","size":42770684,"addedAt":"2026-12-23T06:57:38.254863989Z","previewType":"video/mp4"},
             {"id":"b","name":"y.mov","size":0,"addedAt":"2026-12-23T06:56:55Z"},{"id":"c","name":"z","size":1,"addedAt":"2026-12-23T06:56:55Z","previewType":"application/pdf"}]
            """
        let files = try JSONDecoder().decode([SharedFile].self, from: Data(json.utf8))
        #expect(files.map(\.kind) == [.video, .other, .pdf])
        #expect(files[0].size == 42770684)
        #expect(files[0].addedAt.timeIntervalSince(files[1].addedAt) == 43)
        #expect(files[1].previewType == nil)
    }

    @Test func readsFoldersAndTheTrash() throws {
        let json = """
            {"path":[{"id":"f","name":"Photos","size":0,"addedAt":"2026-12-23T06:57:38Z","isFolder":true}],"folders":[],
             "files":[{"id":"a","name":"a.heic","size":1,"addedAt":"2026-12-23T06:57:38Z","previewType":"image/heic","folder":"f","trashedAt":"2026-12-24T06:57:38Z"}]}
            """
        let listed = try JSONDecoder().decode(Listed.self, from: Data(json.utf8))
        #expect(listed.path.map(\.isFolder) == [true])
        #expect(listed.files[0].folder == "f" && listed.files[0].inTrash && listed.files[0].hasThumbnail)
        #expect(listed.tag == nil)
    }

    @Test func aPhotoGoesInTheMonthOfThePhonesTime() throws {
        let date = try Date("2026-11-30T18:00:00Z", strategy: .iso8601)
        #expect(month(date, in: TimeZone(identifier: "Asia/Jakarta")!) == "2026-12")
        #expect(Api(base: "http://h:1").upload("a", to: ["path": "Photos/2026-12", "at": "x"]).url?.absoluteString == "http://h:1/api/files?name=a&at=x&path=Photos%2F2026-12")
    }

    @Test func daysAreThePhonesDaysAndTheNewestIsLast() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        // 01:00 on the 25th, 23:00 and 22:00 on the 24th, and the 20th
        let files = [try file("a", "2026-12-24T18:00:00Z"), try file("b", "2026-12-24T16:00:00Z"), try file("b2", "2026-12-24T15:00:00Z"), try file("c", "2026-12-20T00:00:00Z")]
        let now = try Date("2026-12-25T05:00:00Z", strategy: .iso8601)
        let days = timeline(files, query: "", now: now, calendar: calendar, locale: Locale(identifier: "en_US"))
        #expect(days.map(\.label) == ["Dec 20, 2026", "Yesterday", "Today"])
        #expect(days.map { $0.files.map(\.id) } == [["c"], ["b2", "b"], ["a"]])
        #expect(timeline(files, query: " B.TX ", now: now, calendar: calendar).map { $0.files.map(\.id) } == [["b"]])
    }

    @Test func sizesAndLengths() {
        let sizes: [Int64] = [0, 1023, 1024, 42_770_684, 2048 << 40]
        #expect(sizes.map { sizeLabel($0, locale: Locale(identifier: "en_US")) } == ["0 B", "1,023 B", "1 KB", "40.8 MB", "2,048 TB"])
        #expect([5.9, 725, 3600].map(durationLabel) == ["0:05", "12:05", "1:00:00"])
    }

    @Test func namesTheServerTakes() {
        #expect(uploadName("a/b\\c.txt") == "a_b_c.txt")
        #expect(uploadName(nil) == "Shared file")
        #expect(uploadName("  ") == "Shared file")
        let long = uploadName(String(repeating: "😀", count: 200) + ".jpeg")
        #expect((505...512).contains(long.utf8.count))
        #expect(long.hasSuffix("😀.jpeg"))
        #expect(uploadName(String(repeating: "a", count: 600)).utf8.count == 512)
    }

    @Test func serverAddresses() {
        #expect(serverAddress(" mf-asus.local ") == Server.standard)
        #expect(serverAddress("192.168.1.5") == "http://192.168.1.5:3004")
        #expect(serverAddress("http://192.168.1.5:80/") == "http://192.168.1.5:80")
        #expect(serverAddress("https://Files.example.com") == "https://files.example.com")
        for bad in ["", "two words", "http://", "host:99999", "ftp://host/x", "host/path"] { #expect(serverAddress(bad) == nil, "\(bad)") }
        #expect(serverName(Server.standard) == "mf-asus")
        #expect(serverName("http://192.168.1.5:3004") == "192.168.1.5")
    }

    @Test func theNameIsPartOfTheUploadsAddress() {
        #expect(Api(base: "http://h:1").upload("a b&c/é.txt").url?.absoluteString == "http://h:1/api/files?name=a%20b%26c%2F%C3%A9.txt")
    }

    @Test func onlyPrivateRequestsCarryTheSession() {
        let own = Api(base: "http://h:1", isPrivate: true, token: "ani.1")
        #expect(own.upload("a").url?.absoluteString == "http://h:1/me/api/files?name=a")
        #expect(own.file("x").value(forHTTPHeaderField: "Authorization") == "Bearer ani.1")
        #expect(own.cookies.map(\.value) == ["ani.1"])
        let shared = Api(base: "http://h:1", token: "ani.1")
        #expect(shared.file("x").url?.absoluteString == "http://h:1/files/x")
        #expect(shared.file("x").value(forHTTPHeaderField: "Authorization") == nil)
        #expect(shared.cookies.isEmpty)
        #expect(Api(base: "http://h:1", isPrivate: true).loggedOut)
    }

    @Test func throughTheTunnelEverythingNeedsALogin() {
        let shared = Api(base: Server.tunnelAddress, token: "ani.1")
        #expect(shared.file("x").value(forHTTPHeaderField: "Authorization") == "Bearer ani.1")
        #expect(shared.cookies.map(\.path) == ["/"])
        #expect(Api(base: Server.tunnelAddress).loggedOut)
        #expect(shared.needsParts(Api.part + 1) && !shared.needsParts(Api.part) && !Api(base: Server.standard).needsParts(1 << 40))
    }

    @Test func aLoginHasASecretOfItsOwn() {
        #expect(SignIn.challenge("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let one = SignIn()
        #expect(one.verifier.wholeMatch(of: /[0-9a-f]{64}/) != nil && one.verifier != SignIn().verifier)
        #expect(one.code(in: URL(string: "fshare://signin?code=c&state=\(one.state)")!) == "c")
        #expect(one.code(in: URL(string: "fshare://signin?code=c&state=other")!) == nil)
    }

    @Test func aBigFileIsCutInParts() throws {
        let (file, piece) = (URL.temporaryDirectory.appending(path: UUID().uuidString), URL.temporaryDirectory.appending(path: UUID().uuidString))
        try (Data(count: Api.part) + Data("end".utf8)).write(to: file)
        defer { for file in [file, piece] { try? FileManager.default.removeItem(at: file) } }
        try Api.cut(file, at: 0, to: piece)
        #expect(try piece.resourceValues(forKeys: [.fileSizeKey]).fileSize == Api.part)
        try Api.cut(file, at: Api.part, to: piece)
        #expect(try Data(contentsOf: piece) == Data("end".utf8))
    }
}

/// Photo sync takes only what a camera made.
struct CameraTests {
    private func file(_ data: Data) throws -> URL {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString) // without an extension, like the sync
        try data.write(to: file)
        return file
    }

    private func picture(_ about: [CFString: Any]) throws -> URL {
        let pixel = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let data = NSMutableData()
        let to = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(to, pixel.makeImage()!, about as CFDictionary)
        #expect(CGImageDestinationFinalize(to))
        return try file(data as Data)
    }

    @Test func knowsPicturesOfTheCamera() async throws {
        #expect(await isFromCamera(try picture([kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple"]]), video: false))
        #expect(await !isFromCamera(try picture([:]), video: false))
        #expect(await !isFromCamera(try file(Data("text".utf8)), video: false))
    }

    @Test func knowsVideosOfTheCamera() async throws {
        // a black frame each, the first one with "com.apple.quicktime.make"
        let own = "AAAAFGZ0eXBxdCAgAAAAAHF0ICAAAAAId2lkZQAAAHBtZGF0AAAAHgYFGkdWStxcTEM/lO/FETzRQ6gB/8zM/wIAAeYAgAAAAEIluCAf3gjlTP+CzB6bUNuzFeOietABEo8M/nvv8ZJ4W4C4X4gXt2czavD6eChMQMkGAAAXlAr/+AZMI+iThpCXt+EAAAOSbW9vdgAAAGxtdmhkAAAAAOdT807nU/NOAAACWAAAACgAAQAAAQAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAp90cmFrAAAAXHRraGQAAAAP51PzTudT804AAAABAAAAAAAAACgAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAEAAAABAAAAAAABEdGFwdAAAABRjbGVmAAAAAABAAAAAQAAAAAAAFHByb2YAAAAAAEAAAABAAAAAAAAUZW5vZgAAAAAAQAAAAEAAAAAAACRlZHRzAAAAHGVsc3QAAAAAAAAAAQAAACgAAAAAAAEAAAAAAdNtZGlhAAAAIG1kaGQAAAAA51PzTudT804AAAJYAAAAKFXEAAAAAAAxaGRscgAAAABtaGxydmlkZWFwcGwAAAAAAAAAABBDb3JlIE1lZGlhIFZpZGVvAAABem1pbmYAAAAUdm1oZAAAAAEAQIAAgACAAAAAADhoZGxyAAAAAGRobHJhbGlzYXBwbAAAAAAAAAAAF0NvcmUgTWVkaWEgRGF0YSBIYW5kbGVyAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADGFsaXMAAAABAAABAnN0YmwAAACRc3RzZAAAAAAAAAABAAAAgWF2YzEAAAAAAAAAAQAAAAAAAAAAAAACAAAAAgAAQABAAEgAAABIAAAAAAAAAAEFSC4yNjQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAY//8AAAAnYXZjQwFkAAv/4QAMJ2QAC6xWUMN4EGEUAQAEKO48sP34+AAAAAAAAAAAGHN0dHMAAAAAAAAAAQAAAAEAAAAoAAAADXNkdHAAAAAAIAAAABxzdHNjAAAAAAAAAAEAAAABAAAAAQAAAAEAAAAUc3RzegAAAAAAAABoAAAAAQAAABRzdGNvAAAAAAAAAAEAAAAkAAAAf21ldGEAAAAiaGRscgAAAAAAAAAAbWR0YQAAAAAAAAAAAAAAAAAAAAAAMGtleXMAAAAAAAAAAQAAACBtZHRhY29tLmFwcGxlLnF1aWNrdGltZS5tYWtlAAAAJWlsc3QAAAAdAAAAAQAAABVkYXRhAAAAAQAAAABBcHBsZQ=="
        let other = "AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAAIZnJlZQAAAsxtZGF0AAACrQYF//+p3EXpvebZSLeWLNgg2SPu73gyNjQgLSBjb3JlIDE2NSByMzIyMiBiMzU2MDVhIC0gSC4yNjQvTVBFRy00IEFWQyBjb2RlYyAtIENvcHlsZWZ0IDIwMDMtMjAyNSAtIGh0dHA6Ly93d3cudmlkZW9sYW4ub3JnL3gyNjQuaHRtbCAtIG9wdGlvbnM6IGNhYmFjPTEgcmVmPTMgZGVibG9jaz0xOjA6MCBhbmFseXNlPTB4MzoweDExMyBtZT1oZXggc3VibWU9NyBwc3k9MSBwc3lfcmQ9MS4wMDowLjAwIG1peGVkX3JlZj0xIG1lX3JhbmdlPTE2IGNocm9tYV9tZT0xIHRyZWxsaXM9MSA4eDhkY3Q9MSBjcW09MCBkZWFkem9uZT0yMSwxMSBmYXN0X3Bza2lwPTEgY2hyb21hX3FwX29mZnNldD0tMiB0aHJlYWRzPTEgbG9va2FoZWFkX3RocmVhZHM9MSBzbGljZWRfdGhyZWFkcz0wIG5yPTAgZGVjaW1hdGU9MSBpbnRlcmxhY2VkPTAgYmx1cmF5X2NvbXBhdD0wIGNvbnN0cmFpbmVkX2ludHJhPTAgYmZyYW1lcz0zIGJfcHlyYW1pZD0yIGJfYWRhcHQ9MSBiX2JpYXM9MCBkaXJlY3Q9MSB3ZWlnaHRiPTEgb3Blbl9nb3A9MCB3ZWlnaHRwPTIga2V5aW50PTI1MCBrZXlpbnRfbWluPTUgc2NlbmVjdXQ9NDAgaW50cmFfcmVmcmVzaD0wIHJjX2xvb2thaGVhZD00MCByYz1jcmYgbWJ0cmVlPTEgY3JmPTIzLjAgcWNvbXA9MC42MCBxcG1pbj0wIHFwbWF4PTY5IHFwc3RlcD00IGlwX3JhdGlvPTEuNDAgYXE9MToxLjAwAIAAAAAPZYiEAD///vdonwKbXmG5AAADFG1vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAAADIAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAIAAAI/dHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAAADIAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAQAAAAEAAAAAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAAyAAAAAAAAQAAAAABt21kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAAAKAAAAAgAVcQAAAAAAC1oZGxyAAAAAAAAAAB2aWRlAAAAAAAAAAAAAAAAVmlkZW9IYW5kbGVyAAAAAWJtaW5mAAAAFHZtaGQAAAABAAAAAAAAAAAAAAAkZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMdXJsIAAAAAEAAAEic3RibAAAAL5zdHNkAAAAAAAAAAEAAACuYXZjMQAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAQABAASAAAAEgAAAAAAAAAARRMYXZjNjMuMS4xMDEgbGlieDI2NAAAAAAAAAAAAAAAABj//wAAADRhdmNDAWQACv/hABdnZAAKrNlewEQAAAMABAAAAwAoPEiWWAEABmjr48siwP34+AAAAAAQcGFzcAAAAAEAAAABAAAAFGJ0cnQAAAAAAABuoAAAAAAAAAAYc3R0cwAAAAAAAAABAAAAAQAACAAAAAAcc3RzYwAAAAAAAAABAAAAAQAAAAEAAAABAAAAFHN0c3oAAAAAAAACxAAAAAEAAAAUc3RjbwAAAAAAAAABAAAAMAAAAGF1ZHRhAAAAWW1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAG1kaXJhcHBsAAAAAAAAAAAAAAAALGlsc3QAAAAkqXRvbwAAABxkYXRhAAAAAQAAAABMYXZmNjMuMS4xMDE="
        #expect(await isFromCamera(try file(Data(base64Encoded: own)!), video: true))
        #expect(await !isFromCamera(try file(Data(base64Encoded: other)!), video: true))
    }
}
