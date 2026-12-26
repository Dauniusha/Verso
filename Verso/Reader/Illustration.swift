import SwiftUI

struct Illustration: View, Identifiable {
    let file: URL
    var id: URL { file }
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            Group {
                if let image {
                    ZoomView(image: image)
                } else if failed {
                    Text("Не удалось открыть иллюстрацию")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.title3).frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(14).accessibilityLabel("Закрыть иллюстрацию")
            .accessibilityIdentifier("closePicture")
        }
        .preferredColorScheme(.dark)
        .task {
            let url = file
            image = await Task.detached {
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil as UIImage? }
                return LibraryFiles.thumbnail(data, pixels: 3600)
            }.value
            failed = image == nil
        }
    }
}

private struct ZoomView: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> PictureScroll {
        PictureScroll(image: image)
    }
    func updateUIView(_ uiView: PictureScroll, context: Context) {}
}

private final class PictureScroll: UIScrollView, UIScrollViewDelegate {
    private let picture: UIImageView
    private var measured = CGSize.zero

    init(image: UIImage) {
        picture = UIImageView(image: image)
        super.init(frame: .zero)
        picture.backgroundColor = .white
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = "Иллюстрация"
        picture.accessibilityIdentifier = "picture"
        addSubview(picture)
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let size = picture.image?.size else { return }
        if measured != bounds.size {
            measured = bounds.size
            minimumZoomScale = 1
            maximumZoomScale = 6
            zoomScale = 1
            let factor = min(bounds.width / size.width, bounds.height / size.height)
            picture.frame = CGRect(x: 0, y: 0, width: size.width * factor, height: size.height * factor)
            contentSize = picture.frame.size
        }
        picture.center = CGPoint(
            x: max(contentSize.width, bounds.width) / 2, y: max(contentSize.height, bounds.height) / 2)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        if zoomScale > 1 { setZoomScale(1, animated: true); return }
        let p = tap.location(in: picture)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(
            to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height),
            animated: true)
    }
}
