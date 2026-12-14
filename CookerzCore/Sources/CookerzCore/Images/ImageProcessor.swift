import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageProcessorError: Error, Equatable {
    case unreadableImage
    case encodingFailed
}

/// Memory-frugal image pipeline built on ImageIO.
///
/// Source photos are never decoded at full size: ImageIO produces the downsampled
/// bitmap directly from the compressed data (applying EXIF orientation), and the
/// results are encoded as HEIC.
public enum ImageProcessor {
    /// Longest side of the list thumbnail, in pixels.
    public static let thumbnailMaxPixelSize = 256
    /// Longest side of the detail image, in pixels.
    public static let photoMaxPixelSize = 1024
    public static let compressionQuality = 0.75

    // MARK: Creating recipe images

    /// From encoded image data (PhotosPicker, files, share sheet…).
    public static func makeImages(from data: Data) throws -> RecipeImages {
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            throw ImageProcessorError.unreadableImage
        }
        return try makeImages(from: source)
    }

    /// From an image file on disk.
    public static func makeImages(contentsOf url: URL) throws -> RecipeImages {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            throw ImageProcessorError.unreadableImage
        }
        return try makeImages(from: source)
    }

    /// From an already-decoded, upright bitmap (e.g. a camera capture). The image is
    /// redrawn at reduced size; pass a reasonably small image to keep memory low.
    public static func makeImages(from image: CGImage) throws -> RecipeImages {
        let photo = resized(image, maxPixelSize: photoMaxPixelSize) ?? image
        let thumbnail = resized(photo, maxPixelSize: thumbnailMaxPixelSize) ?? photo
        return RecipeImages(thumbnail: try encodeHEIC(thumbnail), photo: try encodeHEIC(photo))
    }

    private static func makeImages(from source: CGImageSource) throws -> RecipeImages {
        guard let photo = downsample(source, maxPixelSize: photoMaxPixelSize),
              let thumbnail = downsample(source, maxPixelSize: thumbnailMaxPixelSize)
        else { throw ImageProcessorError.unreadableImage }
        return RecipeImages(thumbnail: try encodeHEIC(thumbnail), photo: try encodeHEIC(photo))
    }

    // MARK: Loading for display

    /// Decodes a stored image for display, downsampled to at most `maxPixelSize`.
    /// Runs off the caller's actor so list scrolling never decodes on the main thread.
    @concurrent
    public static func loadImage(at url: URL, maxPixelSize: Int) async -> CGImage? {
        // Recipes without a photo have no image files; check first so ImageIO doesn't log an error.
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)),
              let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        return downsample(source, maxPixelSize: maxPixelSize)
    }

    /// Size in bytes of the decoded bitmap, for cache cost accounting.
    public static func memoryCost(of image: CGImage) -> Int {
        image.bytesPerRow * image.height
    }

    // MARK: Internals

    /// Don't cache the full decoded source.
    private static var sourceOptions: CFDictionary {
        [kCGImageSourceShouldCache: false] as CFDictionary
    }

    static func downsample(_ source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // apply EXIF orientation
            kCGImageSourceShouldCacheImmediately: true,       // decode now, at the reduced size
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    static func resized(_ image: CGImage, maxPixelSize: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > maxPixelSize else { return image }
        let scale = Double(maxPixelSize) / Double(longest)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func encodeHEIC(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.heic.identifier as CFString, 1, nil
        ) else { throw ImageProcessorError.encodingFailed }
        let options = [kCGImageDestinationLossyCompressionQuality: compressionQuality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { throw ImageProcessorError.encodingFailed }
        return data as Data
    }
}
