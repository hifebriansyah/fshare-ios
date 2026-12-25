import Foundation
import Testing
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
}
