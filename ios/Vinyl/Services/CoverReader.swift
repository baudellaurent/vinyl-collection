import SwiftUI
import UIKit
import Vision

/// Reads the text printed on an album cover (on the device, with Vision) and
/// works out the artist and the album title, checked against Discogs.
/// Covers often print names in capitals or with odd casing: every comparison
/// ignores case and accents.
enum CoverReader {
    struct Guess: Equatable {
        var artist: String
        var album: String
        /// Confirmed by a Discogs result (else the raw text of the cover).
        var confirmed: Bool
    }

    enum Failure: LocalizedError {
        case noText
        var errorDescription: String? { "Aucun texte lisible sur cette photo. Cadre la pochette de face, bien éclairée." }
    }

    static func read(_ image: UIImage) async throws -> Guess {
        let lines = try await textLines(in: image)
        guard !lines.isEmpty else { throw Failure.noText }
        return await guess(from: lines)
    }

    // MARK: Text recognition

    /// The cover's lines of text, largest print first (artist and title are
    /// usually the biggest words on a cover).
    static func textLines(in image: UIImage) async throws -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error { return continuation.resume(throwing: error) }
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                let lines = observations
                    .compactMap { observation -> (String, CGFloat)? in
                        guard let text = observation.topCandidates(1).first?.string else { return nil }
                        return (clean(text), observation.boundingBox.height)
                    }
                    .filter { isUseful($0.0) }
                    .sorted { $0.1 > $1.1 }
                    .map(\.0)
                var seen = Set<String>()
                continuation.resume(returning: lines.filter { seen.insert(key($0)).inserted })
            }
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["fr-FR", "en-US"]
            request.usesLanguageCorrection = false // band names are not dictionary words
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try VNImageRequestHandler(cgImage: cgImage, orientation: orientation).perform([request])
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Words printed on many covers that are never the artist or the title.
    private static let noise: Set<String> = [
        "stereo", "mono", "lp", "vinyl", "rpm", "33", "45", "remastered", "remaster",
        "explicit content", "parental advisory", "limited edition", "deluxe edition",
    ]

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    private static func isUseful(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        return letters.count >= 2 && !noise.contains(key(text))
    }

    // MARK: Matching

    /// Case- and accent-insensitive form used for every comparison.
    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Tries the biggest lines as artist + album on Discogs and keeps the
    /// first result whose artist and title both appear on the cover.
    static func guess(from lines: [String]) async -> Guess {
        let top = Array(lines.prefix(3))
        let coverText = key(lines.joined(separator: " "))
        var pairs: [(String, String)] = []
        for i in top.indices {
            for j in top.indices where i != j { pairs.append((top[i], top[j])) }
        }
        if pairs.isEmpty, let only = top.first { pairs = [(only, ""), ("", only)] }

        for (artist, album) in pairs.prefix(4) {
            guard let page = try? await APIClient.shared.search(artist: artist, album: album, country: "", page: 1, sort: "relevance")
            else { continue }
            if let match = page.results.first(where: { matches($0, coverText) }) {
                return Guess(artist: match.artist, album: match.displayTitle, confirmed: true)
            }
        }
        return Guess(artist: readable(top.first ?? ""), album: readable(top.count > 1 ? top[1] : ""), confirmed: false)
    }

    /// A Discogs result fits the cover when its artist and title are printed on it.
    static func matches(_ release: Release, _ coverText: String) -> Bool {
        let artist = key(release.artist.replacingOccurrences(of: "\\s*\\(\\d+\\)$", with: "", options: .regularExpression))
        let title = key(release.displayTitle)
        guard !artist.isEmpty, !title.isEmpty else { return false }
        return coverText.contains(artist) && coverText.contains(title)
    }

    /// "PINK FLOYD" → "Pink Floyd"; text already in mixed case stays as is.
    static func readable(_ text: String) -> String {
        text == text.uppercased() && text != text.lowercased() ? text.capitalized : text
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

/// The system camera, returning one photo.
struct CameraPicker: UIViewControllerRepresentable {
    var onPick: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPick: (UIImage?) -> Void
        init(onPick: @escaping (UIImage?) -> Void) { self.onPick = onPick }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onPick(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onPick(nil) }
    }
}
