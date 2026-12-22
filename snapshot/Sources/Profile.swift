import Foundation
import Carbon.HIToolbox
import AnnotationKit

/// The allowlist doubles as the portable, version-controlled preference format.
/// No clipboard item, display ID, file reference or permission is exported.
struct Profile: Codable, Sendable {
    let shortcutKey: String
    let initialTool: String
    let penColor: String
    let strokeWidth: Double
    let counterRadius: Double
    let highlighterWidth: Double
    let mosaicBlockSize: Double
    let textSize: Double
    let recordingFPS: Int
    let ocrLanguages: [String]

    enum Problem: LocalizedError {
        case invalid
        var errorDescription: String? { "请检查配置的快捷键、标注工具和数字范围。" }
    }

    private static let letterKeys = [0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]
    var keyCode: Int? {
        guard shortcutKey.utf8.count == 1, let c = shortcutKey.utf8.first, (65...90).contains(c) else { return nil }
        return Self.letterKeys[Int(c - 65)]
    }
    static var userFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ybundle/snapshot/config.json")
    }

    static func load(_ url: URL) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        let tools: Set<String> = ["spotlight","rectangle","arrow","counter","pixelate","text","highlighter","freehand","select"]
        guard value.keyCode != nil, tools.contains(value.initialTool),
              value.penColor.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil,
              (1...32).contains(value.strokeWidth), (4...72).contains(value.counterRadius),
              (1...128).contains(value.highlighterWidth), (2...128).contains(value.mosaicBlockSize),
              (6...256).contains(value.textSize), (1...60).contains(value.recordingFPS),
              (1...12).contains(value.ocrLanguages.count),
              value.ocrLanguages.allSatisfy({ $0.range(of:"^[a-zA-Z0-9-]{2,24}$",options:.regularExpression) != nil })
        else { throw Problem.invalid }
        return value
    }

    static var bundled: Self {
        guard let url = Bundle.main.url(forResource:"Defaults", withExtension:"json"),
              let profile = try? load(url) else { fatalError("Missing or invalid Resources/Defaults.json") }
        return profile
    }

    static let active: Self = {
        if CommandLine.arguments.contains("--self-test") || CommandLine.arguments.contains("--check-ocr") {
            return bundled
        }
        return (try? load(userFile)) ?? bundled
    }()

    var preferences: [String:Any] {
        ["snapshotInitialTool":initialTool, "annotationLastColor":penColor,
         "annotationShapeWidth":strokeWidth, "annotationCounterSize":counterRadius,
         "annotationHighlighterWidth":highlighterWidth, "annotationBlockSize":mosaicBlockSize,
         "annotationTextFontSize":textSize, "annotationRedactionMode":0, "NSInitialToolTipDelay":250]
    }

    func apply() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: preferences)
        // Reset just the style overrides after the user installs a changed profile.
        let data = try? encoded()
        if defaults.data(forKey: "appliedProfile") != data {
            for key in preferences.keys where key.hasPrefix("annotation") {
                defaults.removeObject(forKey:key)
            }
            defaults.set(data, forKey:"appliedProfile")
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    func effectiveProfile() -> Self {
        let d = UserDefaults.standard
        d.register(defaults:preferences)
        return Self(shortcutKey:shortcutKey, initialTool:initialTool,
                    penColor: AnnotationColor(rawValue:d.string(forKey:"annotationLastColor") ?? penColor)?.hexRGB ?? penColor,
                    strokeWidth:d.double(forKey:"annotationShapeWidth"), counterRadius:d.double(forKey:"annotationCounterSize"),
                    highlighterWidth:d.double(forKey:"annotationHighlighterWidth"), mosaicBlockSize:d.double(forKey:"annotationBlockSize"),
                    textSize:d.double(forKey:"annotationTextFontSize"), recordingFPS:recordingFPS, ocrLanguages:ocrLanguages)
    }
}
