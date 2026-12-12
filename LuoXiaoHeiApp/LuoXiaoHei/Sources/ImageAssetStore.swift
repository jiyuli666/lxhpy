import UIKit

// MARK: - 图片资源管理
public final class ImageAssetStore {
    public static let shared = ImageAssetStore()

    // 标题 -> 图片文件名数组
    public private(set) var imagesByTitle: [String: [String]] = [:]

    private init() {
        loadMapping()
    }

    private func loadMapping() {
        // 各语言的条目标题不同，优先加载当前语言的映射，缺失时回退到中文映射
        let language = ConfigManager.shared.config.language
        for name in ["image_mapping_\(language)", "image_mapping"] {
            var url: URL? = Bundle.main.url(forResource: name, withExtension: "json")
            if url == nil, let p = Bundle.main.path(forResource: name, ofType: "json") {
                url = URL(fileURLWithPath: p)
            }
            guard let finalURL = url,
                  let data = try? Data(contentsOf: finalURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: [String]]
            else { continue }
            imagesByTitle = json
            return
        }
    }

    /// 切换语言后重新加载映射
    public func reload() {
        imagesByTitle = [:]
        loadMapping()
    }

    /// 通过标题查询关联的图片文件名
    public func imageNames(for title: String) -> [String] {
        return imagesByTitle[title] ?? []
    }

    /// 按文件名加载图片（从 Bundle 直接读取）
    public func image(named filename: String) -> UIImage? {
        // 先尝试 UIImage(named:) —— Swift Playground 的 Resources 目录可通过这个方式访问
        if let img = UIImage(named: filename) {
            return img
        }
        // 作为回退：按 path(forResource:ofType:) 读取
        // 扩展名可能是 .jpg / .png 等；尝试多种
        let exts = ["jpg", "jpeg", "png", "gif", "bmp"]
        for ext in exts {
            let base = (filename as NSString).deletingPathExtension
            if let p = Bundle.main.path(forResource: base, ofType: ext),
               let data = try? Data(contentsOf: URL(fileURLWithPath: p)) {
                return UIImage(data: data)
            }
        }
        // 再尝试把 filename 当做完整文件名
        if let p = Bundle.main.path(forResource: filename, ofType: nil),
           let data = try? Data(contentsOf: URL(fileURLWithPath: p)) {
            return UIImage(data: data)
        }
        return nil
    }

    /// 按标题加载所有关联图片
    public func images(for title: String) -> [UIImage] {
        var result: [UIImage] = []
        for name in imageNames(for: title) {
            if let img = image(named: name) {
                result.append(img)
            }
        }
        return result
    }
}

// MARK: - 图片缩略图单元格
public final class ThumbnailCell: UICollectionViewCell {
    public static let reuseID = "ThumbnailCell"

    private let imageView = UIImageView()

    public override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 8
        imageView.backgroundColor = ThemeManager.shared.surface
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    public func configure(with image: UIImage) {
        imageView.image = image
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        imageView.image = nil
    }
}

// MARK: - 图片全屏查看控制器（支持多张图片切换）
public final class ImageViewerViewController: UIViewController, UIScrollViewDelegate {
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let images: [UIImage]
    private var currentIndex: Int
    private var pageControl: UIPageControl?
    private var counterLabel: UILabel?

    public init(images: [UIImage], startIndex: Int = 0, title: String?) {
        self.images = images
        self.currentIndex = max(0, min(startIndex, images.count - 1))
        super.init(nibName: nil, bundle: nil)
        imageView.image = images.isEmpty ? nil : images[self.currentIndex]
        imageView.contentMode = .scaleAspectFit
        self.title = title
    }

    public convenience init(image: UIImage, title: String?) {
        self.init(images: [image], startIndex: 0, title: title)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark

        scrollView.delegate = self
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 4.0
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        imageView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(imageView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scrollView.heightAnchor),
            imageView.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])

        // 双击缩放
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(onDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)

        // 如果有多张图片，添加滑动切换和指示器
        if images.count > 1 {
            setupMultiImageControls()
        }

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .action,
            target: self, action: #selector(onShare)
        )
    }

    private func setupMultiImageControls() {
        // 添加左右滑动手势
        let leftSwipe = UISwipeGestureRecognizer(target: self, action: #selector(onSwipe(_:)))
        leftSwipe.direction = .left
        view.addGestureRecognizer(leftSwipe)

        let rightSwipe = UISwipeGestureRecognizer(target: self, action: #selector(onSwipe(_:)))
        rightSwipe.direction = .right
        view.addGestureRecognizer(rightSwipe)

        // 计数器标签
        let label = UILabel()
        label.textColor = .white
        label.font = UIFont.systemFont(ofSize: 16, weight: .medium)
        label.textAlignment = .center
        label.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        label.layer.cornerRadius = 12
        label.clipsToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        counterLabel = label

        NSLayoutConstraint.activate([
            label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
            label.heightAnchor.constraint(equalToConstant: 32)
        ])

        updateCounter()
    }

    private func updateCounter() {
        counterLabel?.text = "  \(currentIndex + 1) / \(images.count)  "
    }

    @objc private func onSwipe(_ gesture: UISwipeGestureRecognizer) {
        if gesture.direction == .left && currentIndex < images.count - 1 {
            currentIndex += 1
        } else if gesture.direction == .right && currentIndex > 0 {
            currentIndex -= 1
        } else {
            return
        }
        UIView.transition(with: imageView, duration: 0.25, options: .transitionCrossDissolve, animations: {
            self.imageView.image = self.images[self.currentIndex]
        }, completion: nil)
        scrollView.setZoomScale(1.0, animated: true)
        updateCounter()
    }

    public func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        return imageView
    }

    @objc private func onDoubleTap(_ g: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1.0 {
            scrollView.setZoomScale(1.0, animated: true)
        } else {
            let pt = g.location(in: imageView)
            let w = imageView.bounds.width / 2.5
            let h = imageView.bounds.height / 2.5
            scrollView.zoom(to: CGRect(x: pt.x - w/2, y: pt.y - h/2, width: w, height: h), animated: true)
        }
    }

    @objc private func onShare() {
        guard let img = imageView.image else { return }
        let vc = UIActivityViewController(activityItems: [img], applicationActivities: nil)
        vc.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(vc, animated: true)
    }
}
