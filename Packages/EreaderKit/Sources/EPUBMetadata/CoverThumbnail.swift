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
    /// With `cutsTallImages`, an image much taller than a 2:3 cover is cut to its top.
    static func make(
        from data: Data,
        maxPixelSize: Int,
        maxSourcePixels: Int,
        quality: Double = 0.8,
        cutsTallImages: Bool = false
    ) -> Data? {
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

        // Kept wide enough that the part left after the cut is a full-size cover. Bounded, because it's decoded whole.
        let cutsImage = cutsTallImages && height > width * 2
        let longEdge = cutsImage ? min(maxPixelSize * 2 / 3 * height / width, 8192) : maxPixelSize

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longEdge, max(width, height)),
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return nil
        }
        if cutsImage {
            let top = CGRect(x: 0, y: 0, width: image.width, height: min(image.height, image.width * 3 / 2))
            guard let cut = image.cropping(to: top) else { return nil }
            image = cut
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
