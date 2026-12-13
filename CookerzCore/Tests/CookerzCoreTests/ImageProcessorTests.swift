import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import CookerzCore

@Suite("ImageProcessor")
struct ImageProcessorTests {

    /// A solid-colour test bitmap.
    static func makeImage(width: Int, height: Int) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.9, green: 0.3, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    /// Encodes as JPEG, optionally with an EXIF orientation tag.
    static func jpegData(width: Int, height: Int, orientation: Int? = nil) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil
        ))
        var properties: [CFString: Any] = [:]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, try makeImage(width: width, height: height), properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// Type and pixel size of encoded data.
    static func inspect(_ data: Data) throws -> (type: String, width: Int, height: Int) {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return (
            CGImageSourceGetType(source) as String? ?? "",
            properties[kCGImagePropertyPixelWidth] as? Int ?? 0,
            properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        )
    }

    @Test func downsamplesLargePhotoToHEIC() throws {
        let images = try ImageProcessor.makeImages(from: Self.jpegData(width: 4000, height: 3000))

        let photo = try Self.inspect(images.photo)
        #expect(photo.type == UTType.heic.identifier)
        #expect(photo.width == 1024 && photo.height == 768)

        let thumbnail = try Self.inspect(images.thumbnail)
        #expect(thumbnail.type == UTType.heic.identifier)
        #expect(thumbnail.width == 256 && thumbnail.height == 192)

        #expect(images.thumbnail.count < images.photo.count)
    }

    @Test func appliesEXIFOrientation() throws {
        // Stored landscape, tagged "rotate 90°" → upright portrait.
        let images = try ImageProcessor.makeImages(from: Self.jpegData(width: 4000, height: 3000, orientation: 6))
        let photo = try Self.inspect(images.photo)
        #expect(photo.width == 768 && photo.height == 1024)
    }

    @Test func smallImagesAreNotUpscaled() throws {
        let images = try ImageProcessor.makeImages(from: Self.jpegData(width: 200, height: 100))
        let photo = try Self.inspect(images.photo)
        #expect(photo.width == 200 && photo.height == 100)
    }

    @Test func fromDecodedBitmap() throws {
        let images = try ImageProcessor.makeImages(from: Self.makeImage(width: 3000, height: 1500))
        let photo = try Self.inspect(images.photo)
        let thumbnail = try Self.inspect(images.thumbnail)
        #expect(photo.width == 1024 && photo.height == 512)
        #expect(thumbnail.width == 256 && thumbnail.height == 128)
        #expect(thumbnail.type == UTType.heic.identifier)
    }

    @Test func rejectsGarbage() {
        #expect(throws: ImageProcessorError.unreadableImage) {
            try ImageProcessor.makeImages(from: Data("not an image".utf8))
        }
    }

    @Test func loadImageForDisplay() async throws {
        let temp = try TemporaryDirectory()
        let url = temp.appending("thumb.heic")
        try ImageProcessor.makeImages(from: Self.jpegData(width: 1600, height: 1200)).photo.write(to: url)

        let image = try #require(await ImageProcessor.loadImage(at: url, maxPixelSize: 300))
        #expect(max(image.width, image.height) == 300)
        #expect(ImageProcessor.memoryCost(of: image) >= image.width * image.height * 4)
        #expect(await ImageProcessor.loadImage(at: temp.appending("missing.heic"), maxPixelSize: 300) == nil)
    }
}
