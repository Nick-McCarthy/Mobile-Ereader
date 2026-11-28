import CoreGraphics
import Foundation
import ImageIO

/// Downscales cover images with ImageIO, which decodes at the reduced size rather than at full resolution.
public enum CoverThumbnail {
    /// A cover the user picked (Photos or Files), downscaled like an EPUB's cover. The image is untrusted, so the
    /// same pixel limit applies. Nil if it isn't a usable image.
    public static func make(fromUserImage data: Data, limits: EPUBLimits = .standard) -> Data? {
        make(from: data, maxPixelSize: limits.thumbnailMaxPixelSize, maxSourcePixels: limits.maxImagePixels)
    }

    /// A JPEG no larger than `maxPixelSize` on its long edge, or nil if `data` isn't a usable image.
    static func make(from data: Data, maxPixelSize: Int, maxSourcePixels: Int, quality: Double = 0.8) -> Data? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
            CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0
        else { return nil }
        let pixels = width.multipliedReportingOverflow(by: height)
        guard !pixels.overflow, pixels.partialValue <= maxSourcePixels else { return nil }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixelSize, max(width, height)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return nil
        }

        let output = NSMutableData()
        let jpeg = "public.jpeg" as CFString
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, jpeg, 1, nil) else {
            return nil
        }
        let destinationOptions = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, destinationOptions)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
