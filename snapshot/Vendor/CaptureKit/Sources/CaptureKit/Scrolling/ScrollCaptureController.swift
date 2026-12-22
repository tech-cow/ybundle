// Packages/CaptureKit/Sources/CaptureKit/Scrolling/ScrollCaptureController.swift
import CoreGraphics
import Foundation
import Vision

/// LongShot owns the capture loop. Only static frame alignment is needed here.
public enum ScrollCaptureController {
    /// Rows that stay put while the page scrolls.
    public struct FixedRegions: Equatable, Sendable {
        public var header = 0
        public var footer = 0

        public static func detect(frame1: CGImage, frame2: CGImage) -> FixedRegions {
            FixedRegions(
                header: HeaderDetector.detectHeaderHeight(frame1: frame1, frame2: frame2),
                footer: HeaderDetector.detectFooterHeight(frame1: frame1, frame2: frame2)
            )
        }

        func scrollingArea(in frame: CGImage) -> CGRect? {
            let rect = CGRect(
                x: 0, y: header,
                width: frame.width, height: frame.height - header - footer
            )
            return rect.height > 0 ? rect : nil
        }
    }

    /// How many pixel rows `later` is scrolled down relative to `earlier`
    /// (negative when scrolled up), measured only inside the scrolling area.
    public static func verticalOffset(from earlier: CGImage, to later: CGImage, ignoring fixed: FixedRegions) -> Int? {
        guard let area = fixed.scrollingArea(in: earlier),
              let a = earlier.cropping(to: area),
              let b = later.cropping(to: area) else { return nil }

        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: a)
        do {
            try VNImageRequestHandler(cgImage: b, options: [:]).perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first as? VNImageTranslationAlignmentObservation else {
            return nil
        }
        return Int(observation.alignmentTransform.ty.rounded())
    }
}
