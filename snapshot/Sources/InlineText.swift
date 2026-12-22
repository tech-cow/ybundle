import Foundation
import CoreGraphics
import OCRKit

enum InlineText {
    static func recognize(_ image:CGImage) async throws -> [TextRegion] {
        try await TextRecognizer.recognize(image:image, languages:Profile.active.ocrLanguages, level:.accurate, detectURLs:false)
    }

    static func read(_ image:CGImage) async throws -> String {
        let parts = try await recognize(image)
        return parts.map(\.text).joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
    }
}
