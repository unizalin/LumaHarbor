import Foundation
import RawProcessingCore

// gates [corners] [trees] [milkyway] [empty] [trails] [--width n] [--height n] [--frames n] [--bend thousandths] [--skip n] [--out folder]
//   measures the limits of D-076 with a made-up sky
// make folder [--width n] [--height n] [--frames n]
//   writes a made-up series as RAW files
// stack folder --out folder [milkyway | trails] [--whole] [--first n] [--measure]
//   stacks the RAW files of a folder, which is only read, so the results need
//   another one; --measure keeps no result
setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? { arguments.firstIndex(of: "--\(name)").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
func number(_ name: String, _ fallback: Int) -> Int { option(name).flatMap(Int.init) ?? fallback }

switch arguments.first {
case "gates":
    var gates = Gates(
        width: number("width", 7008), height: number("height", 4672), frames: number("frames", 16),
        bend: Double(number("bend", 2)) / 1000, output: option("out").map { URL(fileURLWithPath: $0) },
        skipped: Set(option("skip").flatMap(Int.init).map { [$0] } ?? [])
    )
    let named = Set(arguments).intersection(["milkyway", "trails", "empty", "trees", "corners"])
    gates.run(named.isEmpty ? ["trees", "milkyway", "empty", "trails"] : named)
    exit(gates.failures == 0 ? 0 : 1)
case "make":
    try Commands.make(
        in: URL(fileURLWithPath: arguments[1]), width: number("width", 7008), height: number("height", 4672), frames: number("frames", 16)
    )
case "stack":
    let folder = URL(fileURLWithPath: arguments[1])
    guard let output = option("out").map({ URL(fileURLWithPath: $0) }),
          output.resolvingSymlinksInPath().path != folder.resolvingSymlinksInPath().path else {
        print("Name another folder for the results with --out")
        exit(2)
    }
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let products: [StarStackOptions.Product] = arguments.contains("milkyway") ? [.milkyWay] : arguments.contains("trails") ? [.trails] : [.milkyWay, .trails]
    try await Commands.stack(
        folder, output: output, products: products, keepsGround: !arguments.contains("--whole"),
        first: number("first", .max), measures: arguments.contains("--measure")
    )
default:
    print("Usage: LumaHarborStackTrial gates | make | stack, see main.swift")
    exit(2)
}
