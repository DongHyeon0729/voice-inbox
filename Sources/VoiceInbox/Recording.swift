import Foundation

struct Recording: Codable {
    let name: String
    let folder: URL
    let subtitles: Bool
}

enum Conversion {
    case saved(URL)
    case noSpeech
    case failed(String)
}

@MainActor
protocol Transcribing: AnyObject {
    var pendingFolder: URL { get }
    var onChange: (() -> Void)? { get set }
    var onFinish: ((Conversion) -> Void)? { get set }
    var remaining: Int { get }
    var hasFailures: Bool { get }

    func begin(in folder: URL, subtitles: Bool) throws -> URL
    func enqueue(_ audio: URL)
    func cancelEmpty(_ audio: URL)
    func retry(in folder: URL?)
}
