import Foundation

/// A grouped logical resolution tier (`width × height`, HiDPI vs standard 1×) with all supported refresh rates.
struct DisplayResolutionGroup: Identifiable, Equatable, Sendable {
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let isHiDPI: Bool
    /// Distinct refresh rates sorted descending (e.g. `[120.0, 60.0, 50.0, 48.0]`).
    let refreshRates: [Double]
    /// Mapping from rounded integer Hz (or `0` for fixed panels) to best `DisplayModeMetrics`.
    let modesByRoundedHz: [Int: DisplayModeMetrics]
    let isNativePanelPixels: Bool

    var id: String {
        "\(width)x\(height)-\(isHiDPI ? "hidpi" : "1x")-\(pixelWidth)x\(pixelHeight)"
    }

    var resolutionLabel: String {
        "\(width) × \(height)"
    }

    var backingLabel: String {
        isHiDPI ? "渲染 \(pixelWidth) × \(pixelHeight)" : "1× 点对点"
    }

    func bestMode(preferredRefreshRate: Double?) -> DisplayModeMetrics? {
        guard !modesByRoundedHz.isEmpty else { return nil }
        if let preferredRefreshRate {
            let targetHz = Int(preferredRefreshRate.rounded())
            if let exact = modesByRoundedHz[targetHz] {
                return exact
            }
            // Pick closest available refresh rate
            if let closestKey = modesByRoundedHz.keys.min(by: { abs($0 - targetHz) < abs($1 - targetHz) }) {
                return modesByRoundedHz[closestKey]
            }
        }
        if let maxKey = modesByRoundedHz.keys.max() {
            return modesByRoundedHz[maxKey]
        }
        return modesByRoundedHz.values.first
    }
}

enum DisplayModeCatalog {
    /// Builds clean, deduplicated resolution groups for any display from raw `DisplayModeMetrics`.
    /// Filters out tiny legacy modes (< 800×500) unless it is the current active mode,
    /// and sorts matching panel aspect-ratio resolutions ahead of stretched aspect ratios.
    static func buildGroups(
        from modes: [DisplayModeMetrics],
        currentWidth: Int,
        currentHeight: Int,
        nativePixelWidth: Int? = nil,
        nativePixelHeight: Int? = nil
    ) -> [DisplayResolutionGroup] {
        guard !modes.isEmpty else { return [] }

        let maxPxW = nativePixelWidth ?? modes.filter { !$0.isHiDPI }.map(\.pixelWidth).max() ?? modes.map(\.pixelWidth).max() ?? currentWidth
        let maxPxH = nativePixelHeight ?? modes.filter { !$0.isHiDPI }.map(\.pixelHeight).max() ?? modes.map(\.pixelHeight).max() ?? currentHeight
        let nativeAspect = Double(max(1, maxPxW)) / Double(max(1, maxPxH))

        struct BucketKey: Hashable {
            let width: Int
            let height: Int
            let isHiDPI: Bool
        }

        // For a given `(width, height, isHiDPI)`, if macOS exposes multiple backing sizes, prefer exact 2× (`width*2 × height*2`).
        var buckets: [BucketKey: [DisplayModeMetrics]] = [:]
        for mode in modes {
            let isCurrent = (mode.width == currentWidth && mode.height == currentHeight)
            guard isCurrent || (mode.width >= 800 && mode.height >= 500) else { continue }
            let key = BucketKey(width: mode.width, height: mode.height, isHiDPI: mode.isHiDPI)
            buckets[key, default: []].append(mode)
        }

        var groups: [DisplayResolutionGroup] = []
        for (key, entries) in buckets {
            let preferredBackingEntries: [DisplayModeMetrics] = {
                if key.isHiDPI {
                    let exact2x = entries.filter { $0.pixelWidth == key.width * 2 && $0.pixelHeight == key.height * 2 }
                    if !exact2x.isEmpty { return exact2x }
                }
                return entries
            }()

            var byHz: [Int: DisplayModeMetrics] = [:]
            for m in preferredBackingEntries {
                let hzKey = Int(m.refreshRate.rounded())
                if let existing = byHz[hzKey] {
                    // Prefer higher actual backing pixels, then higher fractional refreshRate, then deterministic modeID
                    if (m.pixelWidth * m.pixelHeight) > (existing.pixelWidth * existing.pixelHeight)
                        || (m.pixelWidth == existing.pixelWidth && m.refreshRate > existing.refreshRate) {
                        byHz[hzKey] = m
                    }
                } else {
                    byHz[hzKey] = m
                }
            }

            guard let representative = byHz.values.max(by: { $0.refreshRate < $1.refreshRate }) else { continue }
            let sortedRates = byHz.keys.sorted(by: >).map { Double($0) }
            let isNativePixels = !key.isHiDPI && representative.pixelWidth == maxPxW && representative.pixelHeight == maxPxH
                || (key.isHiDPI && key.width * 2 == maxPxW && key.height * 2 == maxPxH)

            groups.append(
                DisplayResolutionGroup(
                    width: key.width,
                    height: key.height,
                    pixelWidth: representative.pixelWidth,
                    pixelHeight: representative.pixelHeight,
                    isHiDPI: key.isHiDPI,
                    refreshRates: sortedRates,
                    modesByRoundedHz: byHz,
                    isNativePanelPixels: isNativePixels
                )
            )
        }

        groups.sort { lhs, rhs in
            let lhsAspectMatch = abs((Double(lhs.width) / Double(max(1, lhs.height))) - nativeAspect) < 0.045
            let rhsAspectMatch = abs((Double(rhs.width) / Double(max(1, rhs.height))) - nativeAspect) < 0.045
            if lhsAspectMatch != rhsAspectMatch {
                return lhsAspectMatch
            }
            if lhs.isHiDPI != rhs.isHiDPI {
                return lhs.isHiDPI
            }
            if (lhs.width * lhs.height) != (rhs.width * rhs.height) {
                return (lhs.width * lhs.height) > (rhs.width * rhs.height)
            }
            return lhs.width > rhs.width
        }

        return groups
    }

    static func formattedHz(_ rate: Double) -> String {
        let rounded = Int(rate.rounded())
        return rounded <= 0 ? "60 Hz (固定)" : "\(rounded) Hz"
    }
}
