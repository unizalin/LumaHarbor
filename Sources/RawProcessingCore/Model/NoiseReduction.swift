import Foundation

/// Luminance and colour noise reduction (spec §3.5).
public struct NoiseReduction: Codable, Equatable, Hashable, Sendable {
    public var luminanceAmount: Double {
        didSet {
            luminanceAmount = Self.clamp(luminanceAmount)
            if luminanceAmount != oldValue { algorithmVersion = Self.currentAlgorithmVersion }
        }
    }
    public var luminanceDetail: Double {
        didSet {
            luminanceDetail = Self.clamp(luminanceDetail)
            if luminanceDetail != oldValue { algorithmVersion = Self.currentAlgorithmVersion }
        }
    }
    public var colorAmount: Double {
        didSet {
            colorAmount = Self.clamp(colorAmount)
            if colorAmount != oldValue { algorithmVersion = Self.currentAlgorithmVersion }
        }
    }
    public var colorDetail: Double {
        didSet {
            colorDetail = Self.clamp(colorDetail)
            if colorDetail != oldValue { algorithmVersion = Self.currentAlgorithmVersion }
        }
    }

    /// The algorithm these values were set with.
    ///
    /// `legacyAlgorithmVersion` averages both amounts into one filter level.
    /// Edits saved before the split have no version key and decode as legacy,
    /// so they keep their look. Changing any value moves the edit to
    /// `currentAlgorithmVersion`.
    public var algorithmVersion: Int

    public static let legacyAlgorithmVersion = 1
    /// Luminance and colour act separately, and more is always smoother.
    public static let separateAlgorithmVersion = 2
    public static let currentAlgorithmVersion = separateAlgorithmVersion

    public init(
        luminanceAmount: Double = 0, luminanceDetail: Double = 50,
        colorAmount: Double = 0, colorDetail: Double = 50,
        algorithmVersion: Int = NoiseReduction.currentAlgorithmVersion
    ) {
        self.algorithmVersion = algorithmVersion
        self.luminanceAmount = Self.clamp(luminanceAmount)
        self.luminanceDetail = Self.clamp(luminanceDetail)
        self.colorAmount = Self.clamp(colorAmount)
        self.colorDetail = Self.clamp(colorDetail)
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return Swift.min(Swift.max(value, 0), 100)
    }

    public static let neutral = NoiseReduction()

    public var isIdentity: Bool { luminanceAmount == 0 && colorAmount == 0 }

    /// Compares the four values and ignores the algorithm.
    public func hasSameValues(as other: NoiseReduction) -> Bool {
        var copy = other
        copy.algorithmVersion = algorithmVersion
        return copy == self
    }

    private enum CodingKeys: String, CodingKey {
        case luminanceAmount, luminanceDetail, colorAmount, colorDetail, algorithmVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.luminanceAmount = Self.clamp(try container.decodeIfPresent(Double.self, forKey: .luminanceAmount) ?? 0)
        self.luminanceDetail = Self.clamp(try container.decodeIfPresent(Double.self, forKey: .luminanceDetail) ?? 50)
        self.colorAmount = Self.clamp(try container.decodeIfPresent(Double.self, forKey: .colorAmount) ?? 0)
        self.colorDetail = Self.clamp(try container.decodeIfPresent(Double.self, forKey: .colorDetail) ?? 50)
        // Edits without noise reduction have no look to keep.
        let unversioned = luminanceAmount == 0 && colorAmount == 0
            ? Self.currentAlgorithmVersion : Self.legacyAlgorithmVersion
        self.algorithmVersion = try container.decodeIfPresent(Int.self, forKey: .algorithmVersion) ?? unversioned
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(luminanceAmount, forKey: .luminanceAmount)
        try container.encode(luminanceDetail, forKey: .luminanceDetail)
        try container.encode(colorAmount, forKey: .colorAmount)
        try container.encode(colorDetail, forKey: .colorDetail)
        if !isIdentity || algorithmVersion != Self.currentAlgorithmVersion {
            try container.encode(algorithmVersion, forKey: .algorithmVersion)
        }
    }
}
