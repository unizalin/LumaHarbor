import CoreGraphics

/// Platform-specific control sizing (inspector hierarchy/typography spec
/// §5.4's metrics table): macOS pointer targets stay compact so a narrow
/// inspector has room for the full localized label, while iPad keeps the
/// required 44pt minimum touch target.
public enum AdjustmentControlMetrics {
    #if os(macOS)
    public static let resetHitTarget: CGFloat = 30
    public static let resetVisualDiameter: CGFloat = 22
    public static let actionSpacing: CGFloat = 4
    #else
    public static let resetHitTarget: CGFloat = 44
    public static let resetVisualDiameter: CGFloat = 30
    public static let actionSpacing: CGFloat = 6
    #endif
    /// Nudge/reset tappable region. Spec: "28 to 32 pt" on macOS, "At least
    /// 44 pt" on iPad.
    public static var nudgeHitTarget: CGFloat {
        #if os(iOS)
        44
        #else
        30
        #endif
    }

    /// The visible circle inside the nudge/reset hit target -- kept smaller
    /// than the hit target itself on iPad so the control doesn't look
    /// oversized while still being fully tappable.
    public static var nudgeVisualDiameter: CGFloat {
        #if os(iOS)
        30
        #else
        22
        #endif
    }

    /// Baseline numeric field width, including side padding. Larger text can grow it.
    public static var numericFieldWidth: CGFloat {
        #if os(iOS)
        72
        #else
        84
        #endif
    }

    public static var fieldMinimumHeight: CGFloat {
        #if os(iOS)
        44
        #else
        32
        #endif
    }

    /// The visible height of the iPad value field inside its 44pt touch target.
    static let fieldVisualHeight: CGFloat = 32

    /// iPad row: the header and the slider each keep their own touch area, so
    /// a finger on the slider never lands on the buttons above it.
    static let rowHeaderHeight: CGFloat = 48
    static let sliderHeight: CGFloat = 44

    /// Keeps the iPad reset button away from the minus button beside it.
    static let resetSpacing: CGFloat = 16

    static var numericFontSize: CGFloat {
        #if os(iOS)
        17
        #else
        14
        #endif
    }

    /// Row vertical gap. Spec: "6 to 8 pt" on macOS, "8 to 12 pt" on iPad.
    public static var rowVerticalGap: CGFloat {
        #if os(iOS)
        10
        #else
        6
        #endif
    }

    /// Minimum height for labelled action buttons such as section resets.
    /// Keep Mac actions compact, while ensuring every iPad action remains a
    /// comfortable 44pt touch target even when its visual control size is
    /// `.small`.
    public static var actionMinimumHeight: CGFloat {
        #if os(iOS)
        44
        #else
        36
        #endif
    }
}
