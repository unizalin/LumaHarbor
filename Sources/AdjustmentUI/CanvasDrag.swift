import SwiftUI

/// The drag of one canvas handle. It keeps the value from the start of the
/// drag, because `DragGesture` reports the translation from there. A press
/// without movement selects the handle but edits nothing.
public struct CanvasDrag<Base>: ViewModifier {
    private let startsOnPress: Bool
    private let onPress: () -> Void
    private let base: () -> Base
    private let update: (_ base: Base, _ value: DragGesture.Value, _ isFirstTick: Bool) -> Void

    @State private var dragBase: Base?
    /// SwiftUI resets this when it cancels a drag without calling `onEnded`.
    @GestureState private var isDragging = false

    /// Pass `startsOnPress` when a click alone is an edit, as for a brush.
    public init(
        startsOnPress: Bool = false,
        onPress: @escaping () -> Void = {},
        base: @escaping () -> Base,
        update: @escaping (_ base: Base, _ value: DragGesture.Value, _ isFirstTick: Bool) -> Void
    ) {
        self.startsOnPress = startsOnPress
        self.onPress = onPress
        self.base = base
        self.update = update
    }

    public func body(content: Content) -> some View {
        content
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDragging) { _, state, _ in state = true }
                    .onChanged { value in
                        onPress()
                        let isFirstTick = dragBase == nil
                        guard !isFirstTick || startsOnPress || value.translation != .zero else { return }
                        let start = dragBase ?? base()
                        dragBase = start
                        update(start, value, isFirstTick)
                    }
                    .onEnded { _ in dragBase = nil }
            )
            .onChange(of: isDragging) { _, isDragging in
                if !isDragging { dragBase = nil }
            }
    }
}
