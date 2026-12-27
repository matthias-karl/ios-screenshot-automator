import CoreGraphics
import Foundation

/// An App Store image that is not a screenshot: the picture above the product page or the one in search results
/// (shown from iOS 27 and iPadOS 27 on). App Store Connect calls both "creative assets"; they are optional.
public struct StoreArtwork: Equatable, Sendable {
    /// Key in `artwork` of `screenshots.json` and name of the file.
    public var id: String
    public var label: String
    /// The only size the tool writes.
    public var canvas: PixelSize
    /// The part that stays visible on every device (top-left origin). Everything outside may be cropped.
    public var safeArea: CGRect

    public static let lastVerified = "2026-12-27"
    public static let source = "https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications"

    public static func artwork(id: String) -> StoreArtwork? {
        all.first { $0.id == id }
    }

    public static let all: [StoreArtwork] = [
        StoreArtwork(id: "header", label: "Product page header", canvas: PixelSize(width: 3840, height: 1646),
                     safeArea: CGRect(x: 1097, y: 493, width: 1646, height: 661)),
        // Apple accepts 1920×1280 to 3840×2560 (3:2); the tool writes the largest.
        StoreArtwork(id: "search", label: "Search results", canvas: PixelSize(width: 3840, height: 2560),
                     safeArea: CGRect(x: 836, y: 765, width: 2168, height: 1030)),
    ]
}
