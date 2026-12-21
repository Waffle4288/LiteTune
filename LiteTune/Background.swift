import SwiftUI
import UIKit

/// Stores the custom background picture plus dim/blur settings.
@MainActor
final class BackgroundStore: ObservableObject {
    @Published private(set) var image: UIImage? = nil
    @Published var dim: Double { didSet { UserDefaults.standard.set(dim, forKey: "bgDim") } }
    @Published var blur: Double { didSet { UserDefaults.standard.set(blur, forKey: "bgBlur") } }

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("background.jpg")
    }

    init() {
        dim = UserDefaults.standard.object(forKey: "bgDim") as? Double ?? 0.45
        blur = UserDefaults.standard.object(forKey: "bgBlur") as? Double ?? 0
        image = UIImage(contentsOfFile: Self.fileURL.path)
    }

    func setImage(_ data: Data) {
        guard let original = UIImage(data: data) else { return }
        // Downscale so the background never costs much memory.
        let maxSide: CGFloat = 1600
        let scale = min(1, maxSide / max(original.size.width, original.size.height))
        let size = CGSize(width: original.size.width * scale, height: original.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            original.draw(in: CGRect(origin: .zero, size: size))
        }
        try? resized.jpegData(compressionQuality: 0.85)?.write(to: Self.fileURL, options: .atomic)
        image = resized
    }

    func clear() {
        try? FileManager.default.removeItem(at: Self.fileURL)
        image = nil
    }
}

struct BackgroundView: View {
    @EnvironmentObject var background: BackgroundStore

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image = background.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: background.blur, opaque: true)
                } else {
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.10, blue: 0.28), Color(red: 0.04, green: 0.04, blue: 0.08)],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                Color.black.opacity(background.dim)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    func liteBackground() -> some View {
        background(BackgroundView())
    }
}

struct Artwork: View {
    let url: String?
    var corner: CGFloat = 6

    var body: some View {
        Color.clear
            .overlay {
                AsyncImage(url: url.flatMap(URL.init(string:))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color.white.opacity(0.08)
                            Image(systemName: "music.note").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

func formatTime(_ ms: Double) -> String {
    let total = max(0, Int(ms / 1000))
    return String(format: "%d:%02d", total / 60, total % 60)
}
