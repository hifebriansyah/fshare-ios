import AVFoundation
import UIKit

/// A video's first frame and length. `frame` is nil when iOS could not read the video.
struct Poster: Sendable {
    let frame: UIImage?
    let seconds: Double
}

/// The small pictures of the history, kept in memory. A file never changes on the server, so its id is enough.
@MainActor
enum Pictures {
    private static var thumbnails: [String: UIImage] = [:]
    private static var posters: [String: Poster] = [:]

    static func thumbnail(_ api: Api, _ file: SharedFile) async -> UIImage? {
        if let known = thumbnails[file.id] { return known }
        guard let data = try? await api.thumbnail(file.id), let picture = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        if thumbnails.count > 150 { thumbnails = [:] }
        thumbnails[file.id] = picture
        return picture
    }

    static func face(_ api: Api, _ person: Person) async -> UIImage? {
        if let known = thumbnails[person.face] { return known }
        guard let data = try? await api.face(person), let picture = UIImage(data: data) else { return nil }
        if thumbnails.count > 150 { thumbnails = [:] }
        thumbnails[person.face] = picture
        return picture
    }

    static func poster(_ api: Api, _ file: SharedFile) async -> Poster {
        if let known = posters[file.id] { return known }
        let video = video(api, file)
        let seconds = (try? await video.load(.duration).seconds) ?? 0
        let generator = AVAssetImageGenerator(asset: video)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        let frame = try? await generator.image(at: .zero).image
        let poster = Poster(frame: frame.map { UIImage(cgImage: $0) }, seconds: seconds.isFinite ? seconds : 0)
        if poster.frame != nil { posters[file.id] = poster }
        return poster
    }

    /// The address has no extension, so AVFoundation is told what it is.
    static func video(_ api: Api, _ file: SharedFile) -> AVURLAsset {
        var options: [String: Any] = [AVURLAssetHTTPCookiesKey: api.cookies]
        options[AVURLAssetOverrideMIMETypeKey] = file.previewType
        return AVURLAsset(url: api.preview(file.id).url!, options: options)
    }
}
