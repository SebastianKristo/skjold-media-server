#if os(iOS) || os(macOS)
import SwiftUI

/// One trickplay thumbnail cropped out of its sheet (iPhone / iPad and Mac timelines).
struct TrickplayThumbnail: View {
    @Environment(AppModel.self) private var model
    let trickplay: Trickplay
    let time: Double
    let width: CGFloat

    @State private var sheet: PlatformImage?
    @State private var loadedPath: String?

    var body: some View {
        let pos = trickplay.position(at: time)
        let path = trickplay.sheetPath(pos.sheet)
        let height = width * CGFloat(trickplay.height / max(trickplay.width, 1))
        // Arket ligger som regel klart i minnet (PlayerController varmer dem når filmen starter) – vis det i samme
        // bilde i stedet for svart til `.task` har kjørt.
        let shown = (loadedPath == path ? sheet : nil)
            ?? model.api.url(path).flatMap { ImagePipeline.shared.cachedImage(for: $0) }
        ZStack(alignment: .topLeading) {
            Color.black
            if let sheet = shown {
                // Scaled from the sheet's real pixel size (thumbnail width → `width`): a last sheet may hold fewer
                // rows / columns than `columns × rows`, and stretching it to the full grid would pick wrong tiles.
                let scale = width / CGFloat(max(trickplay.width, 1))
                let pixels = Self.pixelSize(of: sheet)
                Image(platformImage: sheet)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: pixels.width * scale, height: pixels.height * scale)
                    .offset(x: -width * CGFloat(pos.column), y: -height * CGFloat(pos.row))
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: path) {
            guard loadedPath != path, let url = model.api.url(path) else { return }
            if let image = await ImagePipeline.shared.image(for: url) {
                sheet = image
                loadedPath = path
            }
        }
    }

    /// Size of the sheet in pixels (NSImage has no `scale`; its first bitmap representation knows the pixels).
    private static func pixelSize(of image: PlatformImage) -> CGSize {
        #if os(macOS)
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
        #else
        return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        #endif
    }
}
#endif
