#if os(iOS)
import SwiftUI
import MapKit
import UIKit
import QuartzCore

/// Holds space in the SwiftUI hierarchy and only mounts `MKMapView` once layout has a
/// non-empty size. Creating MapKit at 0×0 trips Debug Metal validation fatally.
final class TimelineMapHostView: UIView {
    private(set) var mapView: MKMapView?
    var onMapReady: ((MKMapView) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Require a comfortable size — mid-animation frames of a few points still
        // produce invalid Metal drawables under MapKit.
        guard bounds.width >= 32, bounds.height >= 32 else {
            tearDownMap()
            return
        }
        if mapView == nil {
            let map = MKMapView(frame: bounds)
            map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            map.isPitchEnabled = false
            map.isRotateEnabled = false
            map.showsCompass = true
            map.showsScale = false
            map.overrideUserInterfaceStyle = .dark
            TimelineMapChrome.apply(to: map)
            addSubview(map)
            mapView = map
            onMapReady?(map)
            TimelineLog.debug("ios map mounted", ["w": "\(Int(bounds.width))", "h": "\(Int(bounds.height))"])
        }
        mapView?.frame = bounds
        mapView?.isHidden = false
    }

    private func tearDownMap() {
        guard let map = mapView else { return }
        map.delegate = nil
        map.removeFromSuperview()
        mapView = nil
        TimelineLog.debug("ios map torn down (undersized host)")
    }
}

extension TimelineKitMap: UIViewRepresentable {
    /// Clearance below the safe area for the day title / day-step chrome.
    static let topChromeClearance: CGFloat = 56
    private static let scaleTag = 917_001

    func makeUIView(context: Context) -> TimelineMapHostView {
        TimelineMapHostView()
    }

    private static func installScale(on map: MKMapView) {
        guard map.viewWithTag(Self.scaleTag) == nil else { return }
        let scale = MKScaleView(mapView: map)
        scale.tag = Self.scaleTag
        scale.legendAlignment = .leading
        scale.scaleVisibility = .adaptive
        scale.translatesAutoresizingMaskIntoConstraints = false
        map.addSubview(scale)
        NSLayoutConstraint.activate([
            scale.leadingAnchor.constraint(equalTo: map.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            scale.topAnchor.constraint(equalTo: map.safeAreaLayoutGuide.topAnchor, constant: topChromeClearance),
            scale.trailingAnchor.constraint(lessThanOrEqualTo: map.safeAreaLayoutGuide.centerXAnchor),
        ])
    }

    func updateUIView(_ host: TimelineMapHostView, context: Context) {
        let apply: (MKMapView) -> Void = { map in
            if map.delegate !== context.coordinator {
                map.delegate = context.coordinator
                Self.installScale(on: map)
            }
            guard map.bounds.width >= 2, map.bounds.height >= 2 else { return }
            sync(map, with: context.coordinator)
        }
        if let map = host.mapView {
            apply(map)
        } else {
            host.onMapReady = apply
        }
    }
}

final class VisitMarkerView: MKAnnotationView, VisitMarkerTitleUpdating, VisitMarkerLabelPlacing {
    private let hostingController = UIHostingController(rootView: MapVisitPinChrome(title: nil, semantic: nil))
    private var pinTitle: String?
    private var semantic: String?
    var labelPlacement: PinLabelPlacement = .below
    private(set) var labelSize: CGSize?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        displayPriority = .required
        collisionMode = .none
        canShowCallout = false
        clipsToBounds = false
        // Safe-area insets on the hosting view push the pin down inside the
        // annotation bounds, so marks drift south when zoomed out (macOS
        // NSHostingView has no safe area).
        if #available(iOS 16.4, *) {
            hostingController.safeAreaRegions = []
        }
        hostingController.view.backgroundColor = .clear
        hostingController.view.isOpaque = false
        hostingController.view.isUserInteractionEnabled = false
        hostingController.view.insetsLayoutMarginsFromSafeArea = false
        hostingController.view.preservesSuperviewLayoutMargins = false
        hostingController.view.layoutMargins = .zero
        addSubview(hostingController.view)
        bounds.size = CGSize(width: MapVisitPinChrome.pinSpan, height: MapVisitPinChrome.pinSpan)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(_ annotation: VisitAnnotation?) {
        isAccessibilityElement = true
        let title = annotation?.title ?? "Place"
        accessibilityLabel = title
        if let coordinate = annotation?.coordinate {
            accessibilityIdentifier = String(format: "map-marker-%.6f,%.6f", coordinate.latitude, coordinate.longitude)
            accessibilityValue = String(format: "%.6f,%.6f", coordinate.latitude, coordinate.longitude)
        } else {
            accessibilityIdentifier = "map-marker"
            accessibilityValue = nil
        }
        if annotation?.title != pinTitle || labelSize == nil {
            pinTitle = annotation?.title
            labelSize = pinTitle.flatMap { title in
                guard MapVisitPinChrome.showsLabel(title) else { return nil }
                return UIHostingController(rootView: MapVisitPinLabel(title: title))
                    .sizeThatFits(in: CGSize(width: 320, height: 200))
            }
        }
        semantic = annotation?.semantic
        // The pin sits in the middle of the canvas, so the view's centre is the
        // coordinate and there is nothing to offset.
        bounds.size = MapVisitPinChrome.canvasSize(labelSize: labelSize)
        centerOffset = .zero
        layOutForPlacement()
    }

    func layOutForPlacement() {
        hostingController.rootView = MapVisitPinChrome(
            title: pinTitle,
            semantic: semantic,
            placement: labelPlacement,
            labelSize: labelSize
        )
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hostingController.view.frame = bounds
    }

    /// Only the pin and its label take a tap; the rest of the canvas is map.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        let span = MapVisitPinChrome.pinSpan
        if CGRect(x: centre.x - span / 2, y: centre.y - span / 2, width: span, height: span).contains(point) {
            return true
        }
        guard let labelSize else { return false }
        return PinLabelLayout.rect(for: labelPlacement, size: labelSize, at: centre).contains(point)
    }
}
#endif
