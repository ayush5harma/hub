#if canImport(Vision)
import Foundation
import CoreGraphics
import ImageIO
import Vision

/// Reads the MP Bhulekh portal's 5-character image captcha (200x80 PNG, dark letters over coloured
/// noise and thin lines) with Apple's text recognition, on the device. The recipe read 12 of 12
/// live samples on 20 Dec 2026 (macOS Vision, each confirmed by the portal): keep only the dark
/// pixels, draw them black on white at 4x, recognise without language correction, and accept a
/// reading only when it is exactly five letters or digits. A second try erodes then dilates the mask
/// by one pixel to remove one-pixel noise lines; the last is the untouched image.
public enum CaptchaReader {
    public static let length = 5
    /// A pixel counts as ink when red, green and blue are all below this.
    static let inkLimit: UInt8 = 90
    static let scale = 4

    /// The five characters, upper case, or nil when no variant of the image reads as exactly five.
    /// Synchronous and CPU-bound (a few hundred milliseconds): call it off the main actor.
    public static func read(_ png: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil), let raw = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let pixels = Pixels(raw) else { return nil }
        let ink = pixels.ink(below: inkLimit)
        let variants: [() -> CGImage?] = [
            { image(ink, width: pixels.width, height: pixels.height) },
            { image(dilate(erode(ink, pixels.width, pixels.height), pixels.width, pixels.height), width: pixels.width, height: pixels.height) },
            { raw },
        ]
        for variant in variants {
            if Task.isCancelled { return nil }
            if let picture = variant(), let text = recognise(picture), text.count == length { return text }
        }
        return nil
    }

    /// ASCII letters and digits of the recognised lines, joined and upper-cased.
    static func recognise(_ picture: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        do { try VNImageRequestHandler(cgImage: picture, options: [:]).perform([request]) } catch { return nil }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let text = lines.joined().uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return text.isEmpty ? nil : String(text)
    }

    /// The image as RGBA bytes over a white background, so a transparent PNG does not read as black.
    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        init?(_ image: CGImage) {
            let w = image.width, h = image.height
            guard w > 0, h > 0 else { return nil }
            var buffer = [UInt8](repeating: 255, count: w * h * 4)
            let drawn: Bool = buffer.withUnsafeMutableBytes { raw in
                guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: w, height: h))
                context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drawn else { return nil }
            width = w; height = h; bytes = buffer
        }

        func ink(below limit: UInt8) -> [Bool] {
            (0..<(width * height)).map { bytes[$0 * 4] < limit && bytes[$0 * 4 + 1] < limit && bytes[$0 * 4 + 2] < limit }
        }
    }

    /// A pixel stays only when its whole 3x3 neighbourhood is ink (the edge counts as not ink).
    static func erode(_ mask: [Bool], _ width: Int, _ height: Int) -> [Bool] {
        var out = [Bool](repeating: false, count: mask.count)
        for y in 1..<max(height - 1, 1) {
            for x in 1..<max(width - 1, 1) {
                var all = true
                scan: for dy in -1...1 {
                    for dx in -1...1 where !mask[(y + dy) * width + x + dx] { all = false; break scan }
                }
                out[y * width + x] = all
            }
        }
        return out
    }

    /// Every ink pixel spreads to its 3x3 neighbourhood.
    static func dilate(_ mask: [Bool], _ width: Int, _ height: Int) -> [Bool] {
        var out = [Bool](repeating: false, count: mask.count)
        for y in 0..<height {
            for x in 0..<width where mask[y * width + x] {
                for dy in -1...1 {
                    for dx in -1...1 {
                        let xx = x + dx, yy = y + dy
                        if xx >= 0, yy >= 0, xx < width, yy < height { out[yy * width + xx] = true }
                    }
                }
            }
        }
        return out
    }

    /// Ink black on white, scaled up with high-quality interpolation: the recogniser reads small,
    /// hard-edged letters badly.
    static func image(_ mask: [Bool], width: Int, height: Int) -> CGImage? {
        var gray = mask.map { $0 ? UInt8(0) : UInt8(255) }
        let small: CGImage? = gray.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
        guard let small, let big = CGContext(data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        big.interpolationQuality = .high
        big.draw(small, in: CGRect(x: 0, y: 0, width: width * scale, height: height * scale))
        return big.makeImage()
    }
}
#endif
