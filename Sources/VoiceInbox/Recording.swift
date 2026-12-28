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
