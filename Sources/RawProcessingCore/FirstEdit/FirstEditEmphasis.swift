import CoreGraphics
import CoreImage
import Foundation

/// The sky that the analysis found. Emphasis layers leave the sky out, so the
/// editor needs it for its preview.
public struct FirstEditSky: Sendable {
    public let resolution: SkyMaskResolution
    package let decodeVersion: String

    package init(resolution: SkyMaskResolution, decodeVersion: String) {
        self.resolution = resolution
        self.decodeVersion = decodeVersion
    }
}

public enum FirstEditEmphasisRefusal: String, Equatable, Sendable {
    /// No exact outline, and too small to be worth darkening everything else.
    case tooSmall
    /// Already bright in front of dark surroundings.
    case alreadyClear
}

/// How to make the tapped subjects stand out. It belongs to the photo before
/// its turn and crop; `layers` places it in the shown picture.
public struct FirstEditEmphasis: Hashable, Sendable {
    /// Without an exact outline only the surroundings change. A lighter subject
    /// would show an edge.
    public let hasOutline: Bool
    public let subjects: [FirstEditSubject]
    /// Shares of the full correction. A bright subject needs no more light, and
    /// a dark scene has little left to darken.
    let lift: Double
    let dim: Double
    let frameSize: CGSize
    /// The same edit must always give equal layers.
    private let ids: [UUID]

    public init(
        hasOutline: Bool, subjects: [FirstEditSubject], subjectGrey: Double, aroundGrey: Double, frameSize: CGSize
    ) {
        self.hasOutline = hasOutline
        self.subjects = subjects
        self.frameSize = frameSize
        // Two layers, each with the ovals and up to three more masks.
        ids = (0..<2 * (subjects.count + 4)).map { _ in UUID() }
        lift = min(max((0.62 - subjectGrey) / 0.25, 0.15), 1)
        dim = min(max(aroundGrey / 0.25, 0.45), 1)
    }

    /// A tighter crop makes the subject larger, so the answer depends on it.
    public func refusal(in crop: NormalizedCropRect?) -> FirstEditEmphasisRefusal? {
        if hasOutline { return lift <= 0.15 && dim < 0.6 ? .alreadyClear : nil }
        let crop = crop ?? .full
        return subjects.reduce(0) { $0 + $1.box.area } < 0.01 * crop.width * crop.height ? .tooSmall : nil
    }

    // MARK: - Layers

    /// The surroundings come first, then the subject if its outline is known.
    public func layers(strength: Double, degrees: Double, crop: NormalizedCropRect?) -> [LocalAdjustment] {
        let turn = FirstEditTurn(degrees: degrees, frameSize: frameSize)
        let subjects = subjects.map(turn.turned)
        guard !subjects.isEmpty else { return [] }
        var ids = ids[...]
        func layer(_ masks: [LocalMaskComponent], _ patch: LocalAdjustmentPatch) -> LocalAdjustment {
            LocalAdjustment(
                id: ids.removeFirst(), kind: .radialGradient, name: FirstEditEmphasisLayer.name, opacity: strength,
                adjustments: patch,
                components: masks.map {
                    LocalMaskComponent(
                        id: ids.removeFirst(), kind: $0.kind, geometry: $0.geometry, isInverted: $0.isInverted,
                        operation: $0.operation
                    )
                }
            )
        }
        func ovals(grow: Double, feather: Double) -> [LocalMaskComponent] {
            subjects.map { subject in
                let oval = oval(around: subject, grow: grow).converted(from: nil, to: crop, fullFrameSize: frameSize)
                return LocalMaskComponent(kind: .radialGradient, geometry: oval.geometry(feather: feather))
            }
        }
        func bright(from low: Double, feather: Double) -> LocalMaskComponent {
            LocalMaskComponent(
                kind: .luminanceRange,
                geometry: LocalAdjustmentGeometry(feather: feather, luminanceMin: low, luminanceMax: 1),
                operation: .subtract
            )
        }
        let sky = LocalMaskComponent(kind: .sky, operation: .subtract)

        // White must never turn grey, so bright parts are left out as well.
        var around = ovals(grow: hasOutline ? 2.6 : 3.6, feather: 100)
        around[0].isInverted = true
        for index in around.indices.dropFirst() { around[index].operation = .subtract }
        if hasOutline { around.append(LocalMaskComponent(kind: .subject, operation: .subtract)) }
        around += [sky, bright(from: 0.62, feather: 100)]
        var layers = [layer(around, LocalAdjustmentPatch(exposure: -1.5 * dim, contrast: -8, saturation: -38))]

        if hasOutline {
            var on = ovals(grow: 1.6, feather: 30)
            for index in on.indices.dropFirst() { on[index].operation = .add }
            on += [LocalMaskComponent(kind: .subject, operation: .intersect), sky, bright(from: 0.8, feather: 50)]
            // Skin takes far less contrast than fur, rock or paint.
            let patch = subjects.contains { $0.kind == .person }
                ? LocalAdjustmentPatch(exposure: 0.8 * lift, contrast: 10, highlights: -25, shadows: 35 * lift, saturation: 8)
                : LocalAdjustmentPatch(exposure: 0.9 * lift, contrast: 40, shadows: 20 * lift, saturation: 38, clarity: 45)
            layers.append(layer(on, patch))
        }
        return layers
    }

    private func oval(around subject: FirstEditSubject, grow: Double) -> FirstEditOval {
        let width = Double(frameSize.width), height = Double(frameSize.height), short = min(width, height)
        var box = subject.box
        // The box of a person can be the head only; the outline then decides
        // what belongs to the body.
        if hasOutline, subject.kind == .person, box.height * height < 1.4 * box.width * width {
            box = box.grown(left: 0.6, right: 0.6, top: 0, bottom: 3)
        }
        return FirstEditOval(
            x: box.midX, y: box.midY,
            radiusX: max(box.width * width / 2 / short, 0.05) * grow,
            radiusY: max(box.height * height / 2 / short, 0.05) * grow
        )
    }

    // MARK: - Measurement

    /// `image` is the whole photo before its turn and crop.
    static func measure(_ subjects: [FirstEditSubject], in image: CGImage) -> FirstEditEmphasis {
        let width = 200, height = max(1, 200 * image.height / image.width)
        let grey = greys(of: image, width: width, height: height)
        let picture = CIImage(cgImage: image)
        // The subject mask falls back to an oval in the middle of the frame, so
        // ask whether anything was really found.
        var outline = [Double](repeating: 0, count: grey.count)
        if let mask = VisionSegmentationService.foundForegroundMask(for: picture) {
            let values = FirstEditPixels.sample(
                mask.composited(over: CIImage(color: .black).cropped(to: picture.extent)), width: width, height: height
            )
            outline = (0..<width * height).map { Double(values.values[$0 * 4]) }
        }
        return measure(subjects, grey: grey, outline: outline, width: width, frameSize: CGSize(width: image.width, height: image.height))
    }

    static func measure(
        _ subjects: [FirstEditSubject], grey: [Double], outline: [Double], width: Int, frameSize: CGSize
    ) -> FirstEditEmphasis {
        let height = grey.count / width
        func isInside(_ box: FirstEditBox, _ cell: Int) -> Bool {
            box.contains((Double(cell % width) + 0.5) / Double(width), (Double(cell / width) + 0.5) / Double(height))
        }
        func middle(_ values: [Double]) -> Double { values.isEmpty ? 0.5 : values.sorted()[values.count / 2] }
        let covered = outline.filter { $0 > 0.5 }.count
        let hasOutline = covered > 0 && Double(covered) < 0.75 * Double(outline.count) && subjects.allSatisfy { subject in
            let cells = outline.indices.filter { isInside(subject.box, $0) }
            return Double(cells.filter { outline[$0] > 0.5 }.count) > 0.35 * Double(cells.count)
        }
        var on: [Double] = [], around: [Double] = []
        for cell in grey.indices {
            if subjects.contains(where: { isInside($0.box, cell) }) {
                if outline[cell] > 0.5 { on.append(grey[cell]) }
            } else if grey[cell] < 0.75 {
                around.append(grey[cell])
            }
        }
        return FirstEditEmphasis(
            hasOutline: hasOutline, subjects: subjects, subjectGrey: middle(on), aroundGrey: middle(around),
            frameSize: frameSize
        )
    }

    private static func greys(of image: CGImage, width: Int, height: Int) -> [Double] {
        var bytes = [UInt8](repeating: 0, count: width * height)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes.map { Double($0) / 255 }
    }
}

/// An oval of an emphasis layer. The centre is a share of the frame and the
/// radii are shares of its short edge, like a radial mask. The values may leave
/// 0...1 here; a layer stores the closest ones.
struct FirstEditOval: Hashable, Sendable {
    var x: Double
    var y: Double
    var radiusX: Double
    var radiusY: Double

    /// Only the ratio of `fullFrameSize`, the frame without its crop, matters.
    func converted(from old: NormalizedCropRect?, to new: NormalizedCropRect?, fullFrameSize: CGSize) -> FirstEditOval {
        let old = old ?? .full, new = new ?? .full
        guard old != new, fullFrameSize.width > 0, fullFrameSize.height > 0 else { return self }
        func short(_ crop: NormalizedCropRect) -> Double {
            min(crop.width * Double(fullFrameSize.width), crop.height * Double(fullFrameSize.height))
        }
        let scale = short(old) / short(new)
        return FirstEditOval(
            x: (old.x + x * old.width - new.x) / new.width, y: (old.y + y * old.height - new.y) / new.height,
            radiusX: radiusX * scale, radiusY: radiusY * scale
        )
    }

    /// A small turn hardly changes the shape, so only the centre moves.
    func turned(_ turn: FirstEditTurn) -> FirstEditOval {
        var copy = self
        (copy.x, copy.y) = turn.turned(x: x, y: y)
        return copy
    }

    func geometry(feather: Double) -> LocalAdjustmentGeometry {
        LocalAdjustmentGeometry(x: x, y: y, radius: radiusX, feather: feather, radialRadiusY: radiusY)
    }
}

/// How the one-tap edit marks and moves its own emphasis layers.
public enum FirstEditEmphasisLayer {
    /// Stored in the sidecar as the layer name, like `FirstEditCloudLayer.name`.
    public static let name = "自動主角強調"

    public static func isAutomatic(_ layer: LocalAdjustment) -> Bool {
        layer.name == name && layer.kind == .radialGradient
    }

    public static func contains(_ layers: [LocalAdjustment]) -> Bool { layers.contains(where: isAutomatic) }

    /// The layer that darkens everything but the subject.
    public static func isSurroundings(_ layer: LocalAdjustment) -> Bool { isAutomatic(layer) && layer.isInverted }

    /// The same layer painted in one colour at full strength, to show where it
    /// works: blue gets darker, orange gets lighter.
    public static func marked(_ layer: LocalAdjustment) -> LocalAdjustment {
        var layer = layer
        layer.adjustments = LocalAdjustmentPatch(
            colorOverlay: LocalColorOverlay(hue: isSurroundings(layer) ? 220 : 20, saturation: 1)
        )
        layer.opacity = 100
        return layer
    }

    static func ovals(of layer: LocalAdjustment) -> [FirstEditOval] {
        (layer.components ?? []).filter { $0.kind == .radialGradient }.map { component in
            let geometry = component.geometry
            return FirstEditOval(
                x: geometry.x, y: geometry.y, radiusX: geometry.radius,
                radiusY: geometry.radialRadiusY ?? geometry.radius
            )
        }
    }

    /// Stores the closest ovals that fit.
    static func setting(_ ovals: [FirstEditOval], on layer: LocalAdjustment) -> LocalAdjustment {
        var layer = layer, ovals = ovals[...]
        for index in (layer.components ?? []).indices where layer.components?[index].kind == .radialGradient {
            guard let oval = ovals.popFirst(), let feather = layer.components?[index].geometry.feather else { break }
            layer.components?[index].geometry = oval.geometry(feather: feather)
        }
        return layer
    }
}

/// Every layer that the one-tap edit made and still moves with the photo.
public enum FirstEditLayer {
    public static func isAutomatic(_ layer: LocalAdjustment) -> Bool {
        FirstEditCloudLayer.isAutomatic(layer) || FirstEditEmphasisLayer.isAutomatic(layer)
    }

    public static func contains(_ layers: [LocalAdjustment]) -> Bool { layers.contains(where: isAutomatic) }
}
