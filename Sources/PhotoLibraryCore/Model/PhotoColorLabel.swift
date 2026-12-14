/// Lightroom's default English label names are the on-disk values.
public enum PhotoColorLabel: String, CaseIterable, Codable, Sendable {
    case red = "Red"
    case yellow = "Yellow"
    case green = "Green"
    case blue = "Blue"
    case purple = "Purple"
}

public enum PhotoDocumentColorLabelDestination: Equatable, Sendable {
    case sidecar
    case libraryIndex
}

/// A nil filter matches all labels. Unrecognized XMP text projects as unlabeled.
public enum PhotoColorLabelFilter: Hashable, Sendable {
    case unlabeled
    case color(PhotoColorLabel)
}
