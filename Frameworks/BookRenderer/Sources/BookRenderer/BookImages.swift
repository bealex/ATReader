//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import CoreGraphics
import ImageIO
import Memoirs
import Synchronization
import UIKit

/// The two colours a page is set in, and whether its pictures are held to them.
public struct PagePalette: Equatable {
    public var foreground: UIColor
    public var background: UIColor
    /// Every picture is drawn in the page's own two colours, colour art included.
    public var isMonochrome: Bool

    public init(foreground: UIColor, background: UIColor, isMonochrome: Bool) {
        self.foreground = foreground
        self.background = background
        self.isMonochrome = isMonochrome
    }

    /// True where the page is set light on dark, which is what a colour picture is faded into.
    public var isDark: Bool { Self.luminance(of: background) < 0.5 }

    /// The paler of the page's two colours, which is what the light parts of a picture land on.
    public var lighter: UIColor {
        Self.luminance(of: foreground) > Self.luminance(of: background) ? foreground : background
    }

    /// The deeper of the two, which is what the dark parts land on.
    public var darker: UIColor {
        Self.luminance(of: foreground) > Self.luminance(of: background) ? background : foreground
    }

    /// How bright a colour is, resolved against whatever light or dark the page is being drawn in.
    private static func luminance(of colour: UIColor) -> CGFloat {
        var reds: CGFloat = 0
        var greens: CGFloat = 0
        var blues: CGFloat = 0
        var alpha: CGFloat = 0

        guard
            colour.resolvedColor(with: .current).getRed(&reds, green: &greens, blue: &blues, alpha: &alpha)
        else { return 0 }

        return 0.299 * reds + 0.587 * greens + 0.114 * blues
    }
}

public extension NSAttributedString.Key {
    /// The picture a block stands for, on a block that is a picture rather than text.
    static let pageImage = NSAttributedString.Key("ATPageImage")
}

/// A picture the app drew itself, with how many of its pixels make a point.
public struct DrawnPicture: Sendable {
    public let image: CGImage
    public let scale: CGFloat
}

/// One picture from a book, decoded once and ready for a page to draw.
///
/// Its size is known from the start, which is all setting a page asks of it. A picture read off a file
/// decodes the first time a page is made ready with it or draws it, so a chapter of plates opens on its
/// first page without reading the rest.
///
/// A picture is either colour art, which the page shows as it is, or monochrome: line art, a scan,
/// anything grey. A monochrome picture is redrawn in the page's own two colours, so an illustration is
/// set in the same ink as the text around it rather than carrying its own paper onto the page. Which of
/// the two a picture is comes from its pixels, since nothing in the file says.
///
/// A picture the reader has chosen to see in monochrome takes that path whatever it is made of.
public final class PageImage: Sendable {
    public enum Kind: Sendable {
        /// Colour art, shown as it was drawn.
        case colour
        /// Line art, a scan, anything grey: drawn in the page's own two colours.
        case monochrome
    }

    /// The picture's own size, in pixels.
    public let size: CGSize
    /// Pixels to the point at the picture's own size: more than one for a picture drawn by the app.
    public let scale: CGFloat

    /// What the picture is made of, which decodes it where it hasn't been.
    public var kind: Kind { decoded()?.kind ?? .monochrome }

    /// A picture decoded: what it is made of and the two renderings a page draws from.
    fileprivate struct Pixels: Sendable {
        var kind: Kind
        /// The picture's own pixels. Only colour art keeps them.
        var colour: CGImage?
        /// How dark each pixel is, white for black: what the page paints its deeper colour through.
        var darkness: CGImage?
    }

    private struct Held: Sendable {
        var pixels: Pixels?
        var isRead = false
    }

    private let held: Mutex<Held>
    private let read: (@Sendable () -> Pixels?)?
    /// The picture at its own size, read again for the one thing that wants it: looking for its subject.
    private let original: (@Sendable () -> CGImage?)?
    /// The darkness at the size it was last drawn, in pixels: a mask drawn at its own size is copied,
    /// where one drawn at another is resampled on every draw of the page.
    private let fitted = Mutex<(pixels: CGSize, mask: CGImage)?>(nil)

    /// Where the subject stands, once looked for: what a dark page keeps as drawn.
    private let subject = Mutex<PictureSubject.Outcome?>(nil)
    /// The subject's mask at the size it was last drawn, kept for the same reason the darkness is.
    private let fittedSubject = Mutex<(pixels: CGSize, mask: CGImage)?>(nil)

    /// A picture already decoded.
    fileprivate init(size: CGSize, scale: CGFloat, pixels: Pixels) {
        self.size = size
        self.scale = scale
        held = Mutex(Held(pixels: pixels, isRead: true))
        read = nil
        original = nil
    }

    /// A picture whose size is known and whose pixels `read` decodes when first asked for.
    fileprivate init(
        size: CGSize,
        scale: CGFloat,
        read: @escaping @Sendable () -> Pixels?,
        original: (@Sendable () -> CGImage?)? = nil
    ) {
        self.size = size
        self.scale = scale
        held = Mutex(Held())
        self.read = read
        self.original = original
    }

    /// The picture's pixels, decoded once. Whoever asks while it is decoding waits for that one decode.
    private func decoded() -> Pixels? {
        held.withLock { held in
            if !held.isRead {
                held.pixels = read?()
                held.isRead = true
            }

            return held.pixels
        }
    }

    /// Resamples the picture for a draw at `size` and `scale` away from the main actor, where it is drawn
    /// in the page's colours, so that draw copies it. Its subject is looked for here too, since a dark
    /// page keeps it as drawn and finding it is far too slow for a draw.
    @concurrent
    public nonisolated func ready(fitting size: CGSize, at scale: CGFloat, inPageColours: Bool) async {
        guard
            let pixels = decoded(),
            let darkness = pixels.darkness,
            pixels.kind == .monochrome || inPageColours
        else { return }

        _ = mask(darkness, fitting: size, at: scale)

        if case let .found(found) = lookForSubject(in: darkness) {
            _ = mask(found, fitting: size, at: scale, isSubject: true)
        }
    }

    /// What looking for the subject came to, looked for the first time it is asked.
    private func lookForSubject(in darkness: CGImage) -> PictureSubject.Outcome {
        if let looked = subject.withLock({ $0 }) { return looked }

        let outcome =
            original?().map { PictureSubject.look(original: $0, scaledTo: darkness.width, height: darkness.height) }
            ?? PictureSubject.look(darkness: darkness)

        subject.withLock { $0 = outcome }
        return outcome
    }

    /// The darkness resampled once to `size` at `scale`, and kept for the next draw at that size.
    private func mask(
        _ darkness: CGImage,
        fitting size: CGSize,
        at scale: CGFloat,
        isSubject: Bool = false
    ) -> CGImage {
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let kept = isSubject
            ? fittedSubject.withLock { $0?.pixels == pixels ? $0?.mask : nil }
            : fitted.withLock { $0?.pixels == pixels ? $0?.mask : nil }

        if let kept { return kept }

        guard
            pixels.width > 0, pixels.height > 0,
            let context = CGContext(
                data: nil,
                width: Int(pixels.width),
                height: Int(pixels.height),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else { return darkness }

        context.interpolationQuality = .high
        context.draw(darkness, in: CGRect(origin: .zero, size: pixels))

        guard let mask = context.makeImage() else { return darkness }

        if isSubject { fittedSubject.withLock { $0 = (pixels, mask) } } else { fitted.withLock { $0 = (pixels, mask) } }
        return mask
    }

    /// Lays `paper` down whole and paints `ink` over it through the picture's own shading, which is what
    /// turns a grey into a mixture of the two rather than one or other.
    private static func paint(
        _ paper: CGColor,
        over ink: CGColor,
        through shading: CGImage,
        in target: CGRect,
        into drawing: CGContext
    ) {
        drawing.saveGState()
        drawing.setFillColor(paper)
        drawing.fill(target)
        drawing.clip(to: target, mask: shading)
        drawing.setFillColor(ink)
        drawing.fill(target)
        drawing.restoreGState()
    }

    /// How far a colour picture is faded on a dark page, so it doesn't glare beside the text.
    public static let dimming: CGFloat = 0.82

    /// How large the picture is drawn in a column of a given measure.
    ///
    /// It takes the whole measure, but is never blown up past a pixel to the point: a small decoration
    /// stays small rather than turning into a blurred plate. A picture too deep for the page it lands on
    /// gives up width until it fits.
    public func size(fitting measure: CGFloat, depth: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0, measure > 0, depth > 0 else { return .zero }

        var width = min(measure, size.width / scale)
        var height = width * size.height / size.width

        if height > depth {
            height = depth
            width = height * size.width / size.height
        }

        return CGSize(width: width, height: height)
    }

    /// Draws the picture into a UIKit context at `scale` pixels to the point, in the page's colours or
    /// its own.
    public func draw(
        in rect: CGRect,
        palette: PagePalette,
        into drawing: CGContext,
        scale: CGFloat = UITraitCollection.current.displayScale
    ) {
        // On whole pixels, so a mask already at the size drawn is copied rather than sampled.
        let rect = CGRect(
            x: (rect.minX * scale).rounded() / scale,
            y: (rect.minY * scale).rounded() / scale,
            width: (rect.width * scale).rounded() / scale,
            height: (rect.height * scale).rounded() / scale
        )

        drawing.saveGState()
        // CoreGraphics counts upwards and a UIKit context downwards, so a picture drawn straight into
        // one stands on its head.
        drawing.translateBy(x: rect.minX, y: rect.maxY)
        drawing.scaleBy(x: 1, y: -1)

        let target = CGRect(origin: .zero, size: rect.size)
        let pixels = decoded()

        if let darkness = pixels?.darkness, pixels?.kind == .monochrome || palette.isMonochrome {
            let shading = mask(darkness, fitting: target.size, at: scale)
            let lighter = palette.lighter.resolvedColor(with: .current).cgColor
            let darker = palette.darker.resolvedColor(with: .current).cgColor

            drawing.interpolationQuality = .none

            // A dark page turns the picture over, so its paper is the page's and its ink the text's,
            // and keeps its subject the way round it was drawn on top. Both stay in the page's two
            // colours. Where the subject couldn't be looked for, or hasn't been yet, the picture is drawn
            // the way a light page draws it.
            switch palette.isDark ? subject.withLock({ $0 }) : nil {
                case let .found(found):
                    Self.paint(darker, over: lighter, through: shading, in: target, into: drawing)
                    drawing.saveGState()
                    drawing.clip(to: target, mask: mask(found, fitting: target.size, at: scale, isSubject: true))
                    Self.paint(lighter, over: darker, through: shading, in: target, into: drawing)
                    drawing.restoreGState()
                case .nothing:
                    Self.paint(darker, over: lighter, through: shading, in: target, into: drawing)
                case .unavailable, nil:
                    Self.paint(lighter, over: darker, through: shading, in: target, into: drawing)
            }
        } else if let colour = pixels?.colour {
            drawing.setAlpha(palette.isDark ? Self.dimming : 1)
            drawing.draw(colour, in: target)
        }

        drawing.restoreGState()
    }
}

/// The pictures a book's chapters draw, read off the device once and kept.
///
/// Deciding what a picture is made of means looking at every pixel of it, so it happens once per
/// picture rather than on every re-pagination. Reading and decoding run away from the main actor and
/// hand back plain bytes; wrapping those in a `CGImage` costs nothing and happens here.
@MainActor
public final class BookImages {
    /// Where a book's pictures are on this device, set once at launch.
    ///
    /// A picture from the service has no file behind it: its bytes arrive with the chapter. This
    /// answers for the ones a book brought with it out of a file, and `nil` for the rest.
    public static var pictures: (any PictureLibrary)?

    public static let shared = BookImages()

    private static let memoir = TracedMemoir(label: "images", memoir: rootMemoir)

    /// The longest edge a picture is drawn at, which is the size one is kept at.
    public nonisolated static let maximumPixelSize = BookPicture.maximumPixelSize

    /// How coarsely a picture is sampled to work out what it is made of.
    private nonisolated static let sampleSize = 64

    /// How much of a picture may carry colour before it counts as colour art.
    private nonisolated static let colourShare: CGFloat = 0.02

    /// How far a pixel's channels may part before it counts as coloured rather than grey.
    private nonisolated static let colourDistance: CGFloat = 0.12

    private let cache = NSCache<NSString, PageImage>()
    /// Sources nothing on this device answers to, so a chapter full of them isn't looked up again on
    /// every re-pagination. A picture from the service is one of these: its bytes are not here.
    private var unresolved: Set<String> = []

    public init() {
        // A picture not yet decoded is its size and nothing more, and a chapter can hold a hundred.
        cache.countLimit = 512
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    /// The pictures behind a chapter's sources, reading whichever aren't in hand yet.
    ///
    /// A source with no picture behind it is simply absent from the answer, and the block that named it
    /// is dropped rather than left as a gap on the page.
    public func prepare(sources: [String]) async -> [String: PageImage] {
        var ready: [String: PageImage] = [:]
        var wanted: [String: URL] = [:]

        for source in Set(sources) {
            if let known = cache.object(forKey: source as NSString) {
                ready[source] = known
            } else if !unresolved.contains(source), let url = Self.pictures?.fileURL(forPicture: source) {
                wanted[source] = url
            } else {
                unresolved.insert(source)
            }
        }

        guard !wanted.isEmpty else { return ready }

        // Only how large each is: a page is set from that, and the pixels wait for a page to show them.
        let sizes = await Task.detached(priority: .userInitiated) { wanted.compactMapValues(Self.size(ofPictureAt:)) }
            .value

        for (source, url) in wanted {
            guard
                let size = sizes[source]
            else {
                Self.memoir.debug("no picture at \(safe: url.lastPathComponent)")
                unresolved.insert(source)
                continue
            }

            let picture = PageImage(
                size: size,
                scale: 1,
                read: { Self.read(url).flatMap(Self.pixels) },
                original: { Self.original(at: url) }
            )

            cache.setObject(picture, forKey: source as NSString, cost: Self.cost(ofPictureSized: size))
            ready[source] = picture
        }

        return ready
    }

    /// A picture already in hand, read the same way as one off the device.
    ///
    /// A cover arrives decoded from ``CoverCache`` rather than as a file, and is small enough that
    /// reading it costs less than handing it to another actor would.
    public func prepare(_ image: UIImage, key: String) -> PageImage? {
        if let known = cache.object(forKey: key as NSString) { return known }

        guard
            let decoded = image.cgImage,
            let ingredients = Self.read(decoded),
            let picture = Self.picture(ingredients)
        else { return nil }

        cache.setObject(picture, forKey: key as NSString, cost: ingredients.cost)
        return picture
    }

    /// Pictures the app draws itself, by the key each is kept under, drawn and read away from the main
    /// actor. One already kept is not drawn again.
    public func prepare(drawings: [String: @Sendable () -> DrawnPicture?]) async -> [String: PageImage] {
        var ready: [String: PageImage] = [:]
        var wanted: [String: @Sendable () -> DrawnPicture?] = [:]

        for (key, drawing) in drawings {
            if let known = cache.object(forKey: key as NSString) {
                ready[key] = known
            } else {
                wanted[key] = drawing
            }
        }

        guard !wanted.isEmpty else { return ready }

        let read = await Task.detached(priority: .userInitiated) {
            wanted.compactMapValues { drawing -> Ingredients? in
                guard let drawn = drawing(), var ingredients = Self.read(drawn.image) else { return nil }

                ingredients.scale = drawn.scale
                return ingredients
            }
        }.value

        for (key, ingredients) in read {
            guard let picture = Self.picture(ingredients) else { continue }

            cache.setObject(picture, forKey: key as NSString, cost: ingredients.cost)
            ready[key] = picture
        }

        return ready
    }

    // MARK: - Reading a picture off the device

    /// One picture pulled apart into what a page needs, in pieces that can cross an actor.
    private struct Ingredients: Sendable {
        var size: CGSize
        var scale: CGFloat = 1
        var width: Int
        var height: Int
        var kind: PageImage.Kind
        /// Premultiplied RGBA. Only colour art keeps it.
        var colour: Data?
        /// One byte a pixel, white where the picture is black.
        var darkness: Data

        var cost: Int { darkness.count + (colour?.count ?? 0) }
    }

    /// How large the picture in a file is, in pixels, read off its header without decoding it.
    private nonisolated static func size(ofPictureAt url: URL) -> CGSize? {
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
            let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
            width > 0,
            height > 0
        else { return nil }

        return CGSize(width: width, height: height)
    }

    /// About what a picture of `size` weighs once decoded and shrunk to what a page uses.
    private nonisolated static func cost(ofPictureSized size: CGSize) -> Int {
        let scale = min(1, CGFloat(maximumPixelSize) / max(1, max(size.width, size.height)))

        return Int(size.width * scale * size.height * scale)
    }

    /// A picture off the device at its own size, however large.
    private nonisolated static func original(at url: URL) -> CGImage? {
        guard
            let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }

        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private nonisolated static func read(_ url: URL) -> Ingredients? {
        guard
            let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }

        return read(decoded)
    }

    private nonisolated static func read(_ image: CGImage) -> Ingredients? {
        guard let raster = raster(of: image) else { return nil }

        let isColour = isColour(raster)

        return Ingredients(
            size: CGSize(width: image.width, height: image.height),
            width: raster.width,
            height: raster.height,
            kind: isColour ? .colour : .monochrome,
            colour: isColour ? raster.pixels : nil,
            darkness: darkness(raster)
        )
    }

    /// A picture as a buffer of pixels, which is what everything below reads.
    private struct Raster {
        var pixels: Data
        var width: Int
        var height: Int

        var count: Int { width * height }
    }

    /// The picture as premultiplied RGBA, shrunk to something a page can use.
    private nonisolated static func raster(of image: CGImage) -> Raster? {
        let longest = CGFloat(max(image.width, image.height))
        let scale = min(1, CGFloat(maximumPixelSize) / max(1, longest))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        var pixels = Data(count: width * height * 4)

        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard
                let context = CGContext(
                    data: raw.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else { return false }

            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        return drawn ? Raster(pixels: pixels, width: width, height: height) : nil
    }

    /// One pixel read back, with the alpha divided out of it.
    ///
    /// The buffer is premultiplied, so a half-transparent black and a half-transparent white hold the
    /// same bytes until that is undone.
    private struct Tone {
        var luminance: CGFloat
        /// How far the pixel's channels stand apart, which is what makes it coloured rather than grey.
        var spread: CGFloat
        var alpha: CGFloat
    }

    private nonisolated static func tone(_ pixels: UnsafeRawBufferPointer, at index: Int) -> Tone {
        let alpha = CGFloat(pixels[index + 3]) / 255

        guard alpha > 0 else { return Tone(luminance: 0, spread: 0, alpha: 0) }

        let reds = CGFloat(pixels[index]) / 255 / alpha
        let greens = CGFloat(pixels[index + 1]) / 255 / alpha
        let blues = CGFloat(pixels[index + 2]) / 255 / alpha

        return Tone(
            luminance: min(1, 0.299 * reds + 0.587 * greens + 0.114 * blues),
            spread: max(reds, greens, blues) - min(reds, greens, blues),
            alpha: alpha
        )
    }

    // MARK: - What the picture is made of

    /// True where enough of the picture carries colour that redrawing it would throw something away.
    ///
    /// Sampled coarsely: a picture is one thing or the other all over, and a full pass over every pixel
    /// answers the same question at the cost of reading the whole book's art twice.
    private nonisolated static func isColour(_ raster: Raster) -> Bool {
        let width = raster.width
        let height = raster.height
        let step = max(1, max(width, height) / sampleSize)
        var opaque = 0
        var coloured = 0

        raster.pixels.withUnsafeBytes { pixels in
            for y in stride(from: 0, to: height, by: step) {
                for x in stride(from: 0, to: width, by: step) {
                    let tone = tone(pixels, at: (y * width + x) * 4)

                    guard tone.alpha > 0.5 else { continue }

                    opaque += 1

                    if tone.spread > colourDistance { coloured += 1 }
                }
            }
        }

        guard opaque > 0 else { return false }

        return CGFloat(coloured) / CGFloat(opaque) > colourShare
    }

    /// How dark each pixel is, as a grey picture the page paints its deeper colour through.
    ///
    /// The picture's own light and dark are kept: black is all the way dark and white is none of it, so
    /// an illustration reads the same way round whatever the page is set in. What is transparent counts
    /// as light, since the paper it was drawn on is what shows through there.
    private nonisolated static func darkness(_ raster: Raster) -> Data {
        var shading = Data(count: raster.count)

        shading.withUnsafeMutableBytes { output in
            raster.pixels.withUnsafeBytes { pixels in
                for index in 0 ..< raster.count {
                    let tone = tone(pixels, at: index * 4)

                    output[index] = UInt8(min(255, max(0, (1 - tone.luminance) * tone.alpha * 255)))
                }
            }
        }

        return shading
    }

    // MARK: - Bytes back into a picture

    private nonisolated static func picture(_ ingredients: Ingredients) -> PageImage? {
        pixels(ingredients).map { PageImage(size: ingredients.size, scale: ingredients.scale, pixels: $0) }
    }

    private nonisolated static func pixels(_ ingredients: Ingredients) -> PageImage.Pixels? {
        let darkness = image(ingredients.darkness, width: ingredients.width, height: ingredients.height, components: 1)
        let colour = ingredients.colour.flatMap {
            image($0, width: ingredients.width, height: ingredients.height, components: 4)
        }

        guard darkness != nil || colour != nil else { return nil }

        return PageImage.Pixels(kind: ingredients.kind, colour: colour, darkness: darkness)
    }

    /// Wraps a buffer as a picture. No decoding happens here: the bytes are already pixels.
    private nonisolated static func image(_ bytes: Data, width: Int, height: Int, components: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }

        let isGrey = components == 1

        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: components * 8,
            bytesPerRow: width * components,
            space: isGrey ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: isGrey ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
