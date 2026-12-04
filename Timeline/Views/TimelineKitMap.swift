import SwiftUI
import MapKit
import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The map under the day and place views. What it shows is shared; each
/// platform's file wraps it in its own view.
struct TimelineKitMap {
    var generation: UInt64
    var region: MKCoordinateRegion
    var animated: Bool
    var dayID: Date?
    var placeID: String?
    var hoverID: String?
    var day: DayRecord?
    var place: PlaceRecord?
    var hovered: TimelineVisit?
    var routed: [RoutedHop]
    var routeGeneration: UInt64
    /// Same day, different pins: a reload changed what the day holds.
    var contentGeneration: UInt64
    var visitFocusID: String?
    var placeNameGeneration: UInt64
    var annotationTitles: [String: String]
    var annotationCoordinates: [String: CLLocationCoordinate2D]
    var onSelectVisit: (String) -> Void
    /// Points of map the legend sheet covers at the bottom. Zero on the Mac,
    /// where the legend sits beside the map rather than over it.
    var legendCoverage: CGFloat
    /// What the window's chrome covers of the map: on the Mac the title bar and
    /// the sidebar, which the map runs under so their glass shows it.
    var chromeInsets = EdgeInsets()

    func makeCoordinator() -> TimelineMapCoordinator {
        TimelineMapCoordinator()
    }

    func sync(_ map: MKMapView, with coordinator: TimelineMapCoordinator) {
        coordinator.sync(
            map: map,
            generation: generation,
            region: region,
            animated: animated,
            dayID: dayID,
            placeID: placeID,
            hoverID: hoverID,
            day: day,
            place: place,
            hovered: hovered,
            routed: routed,
            routeGeneration: routeGeneration,
            contentGeneration: contentGeneration,
            visitFocusID: visitFocusID,
            placeNameGeneration: placeNameGeneration,
            annotationTitles: annotationTitles,
            annotationCoordinates: annotationCoordinates,
            onSelectVisit: onSelectVisit,
            legendCoverage: legendCoverage,
            chromeInsets: chromeInsets
        )
    }
}

/// Keeps an `MKMapView` in step with the store, on the Mac and on iOS alike.
final class TimelineMapCoordinator: NSObject, MKMapViewDelegate {
    private var lastDayID: Date?
    private var lastPlaceID: String?
    private var lastGeneration: UInt64 = .max
    private var hoverOverlay: MKCircle?

    private var lastHoverID: String?
    private var lastRouteGeneration: UInt64 = 0
    private var lastContentGeneration: UInt64 = 0
    private var lastVisitFocusID: String?
    private var lastPlaceNameGeneration: UInt64 = .max
    private var lastRegion: MKCoordinateRegion?
    private var lastLegendCoverage: CGFloat = -1
    private var chromeInsets = EdgeInsets()
    private var overlayRenderers: [ObjectIdentifier: MKOverlayRenderer] = [:]
    private var contentTick: UInt64 = 0
    private var pathTick: UInt64 = 0
    private var annotationFadeIn = false
    private var contentInFlight = false
    private var latestDay: DayRecord?
    private var latestPlace: PlaceRecord?
    private var latestRouted: [RoutedHop] = []
    private var latestPlaceCoordinates: [String: CLLocationCoordinate2D] = [:]
    private var latestRouteGeneration: UInt64 = 0
    private var latestVisitFocusID: String?
    private var latestTitles: [String: String] = [:]
    var onSelectVisit: ((String) -> Void)?

    func sync(
        map: MKMapView,
        generation: UInt64,
        region: MKCoordinateRegion,
        animated: Bool,
        dayID: Date?,
        placeID: String?,
        hoverID: String?,
        day: DayRecord?,
        place: PlaceRecord?,
        hovered: TimelineVisit?,
        routed: [RoutedHop],
        routeGeneration: UInt64,
        contentGeneration: UInt64,
        visitFocusID: String?,
        placeNameGeneration: UInt64,
        annotationTitles: [String: String],
        annotationCoordinates: [String: CLLocationCoordinate2D],
        onSelectVisit: @escaping (String) -> Void,
        legendCoverage: CGFloat,
        chromeInsets: EdgeInsets
    ) {
        self.onSelectVisit = onSelectVisit
        latestDay = day
        latestPlace = place
        latestRouted = routed
        latestRouteGeneration = routeGeneration
        latestVisitFocusID = visitFocusID
        latestTitles = annotationTitles
        latestPlaceCoordinates = annotationCoordinates
        if dayID != lastDayID || placeID != lastPlaceID {
            lastDayID = dayID
            lastPlaceID = placeID
            lastContentGeneration = contentGeneration
            lastHoverID = nil
            lastPlaceNameGeneration = placeNameGeneration
            pathTick &+= 1
            contentInFlight = true
            crossfade(map: map) {
                self.contentInFlight = false
                self.rebuild(
                    map: map,
                    day: self.latestDay,
                    place: self.latestPlace,
                    routed: self.latestRouted,
                    titles: self.latestTitles,
                    placeCoordinates: self.latestPlaceCoordinates
                )
                self.lastRouteGeneration = self.latestRouteGeneration
                self.lastVisitFocusID = self.latestVisitFocusID
            }
        } else if contentGeneration != lastContentGeneration {
            // The same day, reloaded with different pins. Redrawn in place:
            // the crossfade is for going somewhere else, and this is not.
            lastContentGeneration = contentGeneration
            lastRouteGeneration = routeGeneration
            lastVisitFocusID = visitFocusID
            if !contentInFlight {
                rebuild(
                    map: map,
                    day: latestDay,
                    place: latestPlace,
                    routed: latestRouted,
                    titles: latestTitles,
                    placeCoordinates: latestPlaceCoordinates
                )
                lastHoverID = nil
            }
        } else if routeGeneration != lastRouteGeneration || visitFocusID != lastVisitFocusID, !contentInFlight {
            // Mid-crossfade, the rebuild draws the newest routes itself.
            lastRouteGeneration = routeGeneration
            lastVisitFocusID = visitFocusID
            crossfadePaths(map: map, day: latestDay, routed: latestRouted)
        }
        if placeNameGeneration != lastPlaceNameGeneration {
            lastPlaceNameGeneration = placeNameGeneration
            if !contentInFlight {
                TimelineMapPlotter.applyTitles(annotationTitles, to: map)
            }
        }
        let chromeMoved = abs(chromeInsets.leading - self.chromeInsets.leading) > 0.5
            || abs(chromeInsets.top - self.chromeInsets.top) > 0.5
        if generation != lastGeneration {
            lastGeneration = generation
            lastRegion = region
            lastLegendCoverage = legendCoverage
            self.chromeInsets = chromeInsets
            applyRegion(map: map, region: region, animated: animated)
        } else if abs(legendCoverage - lastLegendCoverage) > 0.5 || chromeMoved {
            lastLegendCoverage = legendCoverage
            self.chromeInsets = chromeInsets
            // The sheet changing tier, or the sidebar opening or closing, changes
            // the part of the map you can see: refit the focus into it, even after a pan.
            if let region = lastRegion {
                applyRegion(map: map, region: region, animated: true)
            }
        }
        if hoverID != lastHoverID {
            lastHoverID = hoverID
            updateHover(map: map, visit: hovered)
        }
    }

    private func applyRegion(map: MKMapView, region: MKCoordinateRegion, animated: Bool) {
        #if os(iOS)
        guard map.bounds.width >= 2, map.bounds.height >= 2 else { return }
        let apply = { [weak self] in
            guard let self, map.bounds.width >= 2, map.bounds.height >= 2 else { return }
            map.setVisibleMapRect(
                Self.mapRect(for: region),
                edgePadding: self.edgePadding(for: map),
                animated: animated
            )
        }
        #else
        // The map runs under the title bar and the sidebar. Frame the focus in
        // the part beside them.
        let padding = NSEdgeInsets(
            top: chromeInsets.top + 16,
            left: chromeInsets.leading + 24,
            bottom: 24,
            right: 24
        )
        let apply = {
            map.setVisibleMapRect(Self.mapRect(for: region), edgePadding: padding, animated: animated)
        }
        #endif
        if map.bounds.width < 8 {
            DispatchQueue.main.async(execute: apply)
        } else {
            apply()
        }
    }

    private static func mapRect(for region: MKCoordinateRegion) -> MKMapRect {
        let a = MKMapPoint(CLLocationCoordinate2D(
            latitude: region.center.latitude + region.span.latitudeDelta / 2,
            longitude: region.center.longitude - region.span.longitudeDelta / 2
        ))
        let b = MKMapPoint(CLLocationCoordinate2D(
            latitude: region.center.latitude - region.span.latitudeDelta / 2,
            longitude: region.center.longitude + region.span.longitudeDelta / 2
        ))
        return MKMapRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(a.x - b.x),
            height: abs(a.y - b.y)
        )
    }

    #if os(iOS)
    /// Keep the day clear of the top chrome and the legend sheet, so it is
    /// centred in the part of the map you can actually see.
    private func edgePadding(for map: MKMapView) -> UIEdgeInsets {
        let top = map.safeAreaInsets.top + TimelineKitMap.topChromeClearance
        // Leave a usable strip of map above a near-full sheet; don't flatten
        // middle/high into the same 60% cap or tier changes won't rezoom.
        let minVisibleMap: CGFloat = 140
        let maxBottom = max(0, map.bounds.height - top - minVisibleMap)
        let bottom = min(max(lastLegendCoverage, 0), maxBottom)
        return UIEdgeInsets(
            top: top,
            left: 24,
            bottom: max(map.safeAreaInsets.bottom, bottom),
            right: 24
        )
    }

    #endif

    private func crossfade(map: MKMapView, rebuild: @escaping () -> Void) {
        contentTick &+= 1
        let tick = contentTick
        let vacant = map.overlays.isEmpty && map.annotations.isEmpty
        let install = {
            guard tick == self.contentTick else { return }
            self.annotationFadeIn = true
            rebuild()
            for annotation in map.annotations {
                map.view(for: annotation)?.opacity = 1
            }
            for overlay in map.overlays {
                self.overlayRenderers[ObjectIdentifier(overlay)]?.alpha = 0
            }
            self.fadeMap(map, to: 1, duration: 0.32, token: tick)
        }
        if vacant {
            install()
            return
        }
        fadeMap(map, to: 0, duration: 0.18, token: tick, completion: install)
    }

    private func crossfadePaths(map: MKMapView, day: DayRecord?, routed: [RoutedHop]) {
        pathTick &+= 1
        let tick = pathTick
        let stale = map.overlays.filter { $0 is KindPolyline }
        fadeOverlays(stale, to: 0, duration: 0.16, stillCurrent: { tick == self.pathTick }) {
            guard tick == self.pathTick else { return }
            map.removeOverlays(stale)
            stale.forEach { self.overlayRenderers.removeValue(forKey: ObjectIdentifier($0)) }
            guard let day = self.latestDay else { return }
            self.addDayPaths(map: map, day: day, routed: self.latestRouted)
            let fresh = map.overlays.filter { $0 is KindPolyline }
            fresh.forEach { self.overlayRenderers[ObjectIdentifier($0)]?.alpha = 0 }
            self.fadeOverlays(fresh, to: 1, duration: 0.28, stillCurrent: { tick == self.pathTick })
        }
    }

    private func fadeMap(_ map: MKMapView, to alpha: CGFloat, duration: TimeInterval, token: UInt64, completion: (() -> Void)? = nil) {
        fadeOverlays(map.overlays, to: alpha, duration: duration, stillCurrent: { token == self.contentTick }, completion: completion)
    }

    private func fadeOverlays(
        _ overlays: [MKOverlay],
        to alpha: CGFloat,
        duration: TimeInterval,
        stillCurrent: @escaping () -> Bool,
        completion: (() -> Void)? = nil
    ) {
        let renderers = overlays.compactMap { overlayRenderers[ObjectIdentifier($0)] }
        guard !renderers.isEmpty else {
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                guard stillCurrent() else { return }
                completion?()
            }
            return
        }
        let start = renderers.map(\.alpha)
        let begun = CACurrentMediaTime()
        func frame() {
            guard stillCurrent() else { return }
            let u = min(1, (CACurrentMediaTime() - begun) / duration)
            let t = u * u * (3 - 2 * u)
            for (index, renderer) in renderers.enumerated() {
                renderer.alpha = start[index] + (alpha - start[index]) * t
            }
            if u < 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0, execute: frame)
            } else {
                completion?()
            }
        }
        frame()
    }

    private func rebuild(
        map: MKMapView,
        day: DayRecord?,
        place: PlaceRecord?,
        routed: [RoutedHop],
        titles: [String: String],
        placeCoordinates: [String: CLLocationCoordinate2D]
    ) {
        overlayRenderers.removeAll(keepingCapacity: true)
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        hoverOverlay = nil

        if let day {
            TimelineMapPlotter.install(
                on: map,
                day: day,
                place: nil,
                routed: routed,
                titles: titles,
                placeCoordinates: placeCoordinates
            )
        } else if let place {
            TimelineMapPlotter.install(on: map, day: nil, place: place, routed: [], titles: titles)
        }
    }

    private func addDayPaths(map: MKMapView, day _: DayRecord, routed: [RoutedHop]) {
        TimelineMapPlotter.addDayPaths(map: map, routed: routed)
    }

    private func updateHover(map: MKMapView, visit: TimelineVisit?) {
        if let hoverOverlay {
            map.removeOverlay(hoverOverlay)
            self.hoverOverlay = nil
        }
        guard let visit, let coordinate = visit.coordinate else { return }
        let radius = max(60.0, min(220.0, (visit.duration / 60) * 1.5 + 50))
        let circle = MKCircle(center: coordinate, radius: radius)
        hoverOverlay = circle
        map.addOverlay(circle, level: .aboveLabels)
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        let renderer: MKOverlayRenderer
        if let circle = overlay as? MKCircle {
            let circleRenderer = MKCircleRenderer(circle: circle)
            #if os(iOS)
            circleRenderer.fillColor = Palette.ui(Palette.path, alpha: 0.22)
            circleRenderer.strokeColor = Palette.ui(Palette.parchment, alpha: 0.85)
            #else
            circleRenderer.fillColor = Palette.ns(Palette.path, alpha: 0.22)
            circleRenderer.strokeColor = Palette.ns(Palette.parchment, alpha: 0.85)
            #endif
            circleRenderer.lineWidth = 1.5
            renderer = circleRenderer
        } else if let line = overlay as? KindPolyline {
            let polylineRenderer = MKPolylineRenderer(polyline: line)
            TimelineMapPlotter.configure(polylineRenderer, for: line)
            renderer = polylineRenderer
        } else {
            renderer = MKOverlayRenderer(overlay: overlay)
        }
        overlayRenderers[ObjectIdentifier(overlay)] = renderer
        return renderer
    }

    /// Every frame of a zoom or pan: how close two pins look changes with
    /// the scale, and so does whether their names collide.
    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        PinLabelLayout.apply(to: mapView)
    }

    func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
        PinLabelLayout.apply(to: mapView)
        guard annotationFadeIn else { return }
        annotationFadeIn = false
        for view in views { view.opacity = 0 }
        #if os(iOS)
        UIView.animate(withDuration: 0.32, delay: 0, options: .curveEaseInOut) {
            for view in views { view.alpha = 1 }
        }
        #else
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.32
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for view in views { view.animator().alphaValue = 1 }
        }
        #endif
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        if annotation is MKUserLocation { return nil }
        let id = "visit"
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) as? VisitMarkerView
            ?? VisitMarkerView(annotation: annotation, reuseIdentifier: id)
        view.annotation = annotation
        view.opacity = 1
        view.apply(annotation as? VisitAnnotation)
        return view
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        mapView.deselectAnnotation(view.annotation, animated: false)
        if let visitID = (view.annotation as? VisitAnnotation)?.visitID {
            onSelectVisit?(visitID)
            return
        }
        guard let coordinate = view.annotation?.coordinate else { return }
        mapView.setRegion(
            MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.0028, longitudeDelta: 0.0028)
            ),
            animated: true
        )
    }
}

private extension MKAnnotationView {
    /// `alpha` on iOS, `alphaValue` on the Mac.
    var opacity: CGFloat {
        get {
            #if os(iOS)
            return alpha
            #else
            return alphaValue
            #endif
        }
        set {
            #if os(iOS)
            alpha = newValue
            #else
            alphaValue = newValue
            #endif
        }
    }
}
