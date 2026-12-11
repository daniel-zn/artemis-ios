//
//  FloatingBarLayout.swift
//  Artemis
//
//  Pure geometry and state for the floating glass control bar in landscape:
//  only a user drag changes its saved position, and clamping keeps it inside
//  the screen margins and clear of the camera housing.
//

import CoreGraphics

/// Which side of the landscape screen holds the camera housing (notch or Dynamic Island).
enum BarHousingEdge: Equatable, CaseIterable {
    case minX
    case maxX
}

/// The floating control bar's position state and edge-clamping geometry.
struct FloatingBarLayout {
    /// The floating bar's margin from the screen's edges (landscape): a capsule or the round
    /// folded bar this far in stays clear of the screen's rounded corners.
    static let edgeMargin: CGFloat = 12

    /// Half the height beside the camera (the Dynamic Island or the notch) that the bar keeps
    /// out of, from the middle of that side.
    static let housingHalfHeight: CGFloat = 124

    /// The bar's saved centre as a fraction of the screen, or nil until the user drags it.
    private(set) var center: CGPoint?
    private var dragStart: CGPoint?

    init(center: CGPoint? = nil) {
        self.center = center
    }

    /// The normalised centre to lay out at: where the user put it, or the default until moved.
    /// Non-drag UI changes (controller, keyboard, mode, fold) never alter `center`.
    func wantedCenter(defaultCenter: () -> CGPoint) -> CGPoint {
        center ?? defaultCenter()
    }

    /// Updates the bar's normalised centre during a user drag.
    mutating func move(translation: CGSize, currentMid: CGPoint, bounds: CGSize) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let start = dragStart ?? CGPoint(x: currentMid.x / bounds.width, y: currentMid.y / bounds.height)
        dragStart = start
        center = CGPoint(x: start.x + translation.width / bounds.width,
                         y: start.y + translation.height / bounds.height)
    }

    /// Finishes a drag, storing the clamped on-screen centre as the new saved fraction.
    @discardableResult
    mutating func endMove(clampedMid: CGPoint, bounds: CGSize) -> CGPoint {
        dragStart = nil
        guard bounds.width > 0, bounds.height > 0 else { return center ?? .zero }
        let saved = CGPoint(x: clampedMid.x / bounds.width, y: clampedMid.y / bounds.height)
        center = saved
        return saved
    }

    /// Where the floating bar's centre goes for a wanted one: anywhere on the screen up to its
    /// edges (less `edgeMargin`), except beside the camera (`housing`: the side it's on in
    /// landscape), where the bar stays inside the safe area.
    static func clampedCenter(_ wanted: CGPoint,
                              barSize: CGSize,
                              bounds: CGSize,
                              leftInset: CGFloat,
                              rightInset: CGFloat,
                              housing: BarHousingEdge?) -> CGPoint {
        let half = CGSize(width: barSize.width / 2, height: barSize.height / 2)
        let minY = edgeMargin + half.height
        let maxY = bounds.height - edgeMargin - half.height
        let y = min(max(wanted.y, minY), max(minY, maxY))
        let besideHousing = abs(y - bounds.height / 2) < half.height + housingHalfHeight
        let left = housing == .minX && besideHousing ? max(leftInset, edgeMargin) : edgeMargin
        let right = housing == .maxX && besideHousing ? max(rightInset, edgeMargin) : edgeMargin
        let minX = left + half.width
        let maxX = bounds.width - right - half.width
        // Too wide to fit (never in practice): centred between the limits
        let x = minX <= maxX ? min(max(wanted.x, minX), maxX) : (minX + maxX) / 2
        return CGPoint(x: x, y: y)
    }
}
