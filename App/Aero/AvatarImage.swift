import AeroKit
import SwiftUI
import UIKit

extension EnvironmentValues {
    @Entry var shipProfiles: [Ship: ContactProfile] = [:]
}

extension DocketColor {
    var backgroundColor: Color { Color(red: red, green: green, blue: blue) }
    var contrastingColor: Color { luminance > 0.179 ? .black : .white }
}

struct ShipAvatar: View {
    let author: Author
    let size: CGFloat
    @Environment(\.shipProfiles) private var profiles

    var body: some View {
        let profile = profiles[author.ship]
        AvatarImage(url: author.avatar ?? profile?.avatar) {
            ShipSigil(ship: author.ship, color: profile?.color)
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: min(size * 0.26, GroupsStyle.Radius.avatar)))
        .accessibilityHidden(true)
    }
}

struct AvatarImage<Placeholder: View>: View {
    let url: URL?
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        if let url {
            if let image = loaded?.url == url ? loaded?.image : AvatarCache.images.object(forKey: url as NSURL) {
                Image(uiImage: image).renderingMode(.original).resizable().scaledToFill()
            } else {
                placeholder().task(id: url) {
                    if let image = await AvatarCache.image(for: url), !Task.isCancelled {
                        loaded = (url, image)
                    }
                }
            }
        } else {
            placeholder()
        }
    }
}

@MainActor
private enum AvatarCache {
    static let images: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 96
        return cache
    }()
    private static let session = URLSession(configuration: .ephemeral)
    private static var pending: [URL: Task<UIImage?, Never>] = [:]

    static func image(for url: URL) async -> UIImage? {
        if let cached = images.object(forKey: url as NSURL) { return cached }
        if let task = pending[url] { return await task.value }
        let task = Task<UIImage?, Never> {
            guard let (data, response) = try? await session.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = UIImage(data: data) else { return nil }
            let side = GroupsStyle.maximumAvatarSize * 3
            return await image.byPreparingThumbnail(ofSize: CGSize(width: side, height: side))
        }
        pending[url] = task
        let result = await task.value
        pending[url] = nil
        if let result { images.setObject(result, forKey: url as NSURL) }
        return result
    }
}
