import Foundation

/// The languages the model accepts, as the codes it takes.
enum SpokenLanguage: String, Codable, CaseIterable {
    case automatic = "auto"
    case arabic = "ar", german = "de", greek = "el", english = "en", spanish = "es", french = "fr"
    case italian = "it", japanese = "ja", korean = "ko", dutch = "nl", polish = "pl", portuguese = "pt"
    case vietnamese = "vi", chinese = "zh"

    // Not .automatic when the Mac's language is known: it hears short Korean memos as Japanese.
    static func preferred(among languages: [String]) -> SpokenLanguage {
        let code = languages.first.flatMap { Locale.Language(identifier: $0).languageCode?.identifier }
        return code.flatMap(SpokenLanguage.init(rawValue:)) ?? .automatic
    }
}

struct Recording: Codable {
    let name: String
    let folder: URL
    let subtitles: Bool
    let language: SpokenLanguage
}

extension Recording {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        folder = try values.decode(URL.self, forKey: .folder)
        subtitles = try values.decode(Bool.self, forKey: .subtitles)
        // Version 1.0 transcribed Korean only and wrote no language.
        language = try values.decodeIfPresent(SpokenLanguage.self, forKey: .language) ?? .korean
    }
}

enum Conversion {
    case saved(URL)
    case noSpeech
    case failed(String)
}
