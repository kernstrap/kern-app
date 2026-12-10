import SwiftUI
import UIKit

// LOCAL PATCH (Kern 1.1.4, app size): the food and diet pictures are plain HEIC files in the bundle
// (StrandiOS/Resources/FoodPictures), not in the asset catalog. The catalog kept a second, uncompressed copy of
// every photo for phones that cannot read HEIF; every phone Kern runs on can, and that copy was most of the
// catalog's size. Kern is dark only, so only each picture's dark version is shipped.
enum KernPicture {
    private static let cache = NSCache<NSString, UIImage>()

    /// The bundled picture `name` (without extension), or nil when there is none.
    static func uiImage(_ name: String) -> UIImage? {
        if let hit = cache.object(forKey: name as NSString) { return hit }
        guard let path = Bundle.main.path(forResource: name, ofType: "heic"),
              let image = UIImage(contentsOfFile: path) ?? UIImage(named: name) else { return UIImage(named: name) }
        cache.setObject(image, forKey: name as NSString)
        return image
    }

    static func exists(_ name: String) -> Bool { uiImage(name) != nil }

    /// The picture as a SwiftUI image; an empty one when it is missing, as `Image(name)` drew nothing.
    static func image(_ name: String) -> Image {
        uiImage(name).map { Image(uiImage: $0) } ?? Image(uiImage: UIImage())
    }
}
