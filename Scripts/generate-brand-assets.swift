// Draws every derived brand file from the approved vector files in
// Resources/Brand. Run it through Scripts/generate-app-icons.sh.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let brand = root.appendingPathComponent("Resources/Brand", isDirectory: true)

func svgText(_ path: String) -> String {
    try! String(contentsOf: brand.appendingPathComponent(path), encoding: .utf8)
}

func image(_ svg: String) -> NSImage {
    guard let image = NSImage(data: Data(svg.utf8)), image.isValid else { fatalError("the SVG cannot be read") }
    return image
}

func write(_ data: Data, _ path: String) {
    let url = root.appendingPathComponent(path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
    print(path)
}

/// `crop` counts from the top left corner, like the SVG.
func png(_ artwork: NSImage, crop: CGRect, pixelsPerUnit: CGFloat, opaque: Bool = false) -> Data {
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    let context = CGContext(
        data: nil, width: Int((crop.width * pixelsPerUnit).rounded()), height: Int((crop.height * pixelsPerUnit).rounded()),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue
    )!
    context.scaleBy(x: pixelsPerUnit, y: pixelsPerUnit)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    artwork.draw(in: CGRect(
        x: -crop.minX, y: crop.maxY - artwork.size.height, width: artwork.size.width, height: artwork.size.height
    ))
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

/// Stops when the drawing changed so that the text is not there any more.
func replacing(_ text: String, with new: String, in svg: String) -> String {
    precondition(svg.contains(text), "the drawing has no \(text)")
    return svg.replacingOccurrences(of: text, with: new)
}

let canvas = CGRect(x: 0, y: 0, width: 200, height: 200)

// The layer of the app icon. The system adds the background and the rounded
// corners, so neither is in the file. The layer needs the size of the canvas.
write(
    Data(replacing(
        #"viewBox="0 0 200 200""#, with: #"width="1024" height="1024" viewBox="0 0 200 200""#,
        in: svgText("D-app/symbol-dark-transparent.svg")
    ).utf8),
    "Resources/AppIcon.icon/Assets/symbol.svg"
)

// The App Store rounds the corners itself, so this one is a full square.
let square = image(replacing(#" rx="45""#, with: "", in: svgText("D-app/symbol-dark.svg")))
write(png(square, crop: canvas, pixelsPerUnit: 5.12, opaque: true), "Resources/AppIcon-1024.png")

for pixels in [16, 24, 32] {
    let data = png(image(svgText("D-app/icon-small.svg")), crop: canvas, pixelsPerUnit: CGFloat(pixels) / 200)
    write(data, "Resources/Brand/D-app/icon-small-\(pixels).png")
}

// The artwork inside the app, cropped to what is drawn. Not PDF: it loses the
// transparent end of the glow.
let marks: [(name: String, file: String, crop: CGRect, pixelsPerUnit: CGFloat)] = [
    ("BrandDisplaySymbol", "A-display/symbol", CGRect(x: 26, y: 36, width: 150, height: 130), 4),
    ("BrandDisplayWordmark", "A-display/wordmark", CGRect(x: 121, y: 64, width: 658, height: 92), 1.5),
    ("BrandAppSymbol", "D-app/symbol", CGRect(x: 14, y: 27, width: 171, height: 148), 4),
    ("BrandAppWordmark", "D-app/wordmark", CGRect(x: 121, y: 64, width: 658, height: 92), 1.5),
]
for mark in marks {
    for shade in ["dark", "light"] {
        let artwork = image(svgText("\(mark.file)-\(shade)-transparent.svg"))
        write(png(artwork, crop: mark.crop, pixelsPerUnit: mark.pixelsPerUnit), "Sources/AdjustmentUI/Resources/\(mark.name)-\(shade).png")
    }
}
