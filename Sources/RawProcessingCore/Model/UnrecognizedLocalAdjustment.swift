import Foundation

/// A JSON value kept exactly as decoded, so data this build cannot interpret
/// is written back unchanged.
public enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case unsignedInteger(UInt64)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        if var array = try? decoder.unkeyedContainer() {
            var values: [JSONValue] = []
            while !array.isAtEnd { values.append(try array.decode(JSONValue.self)) }
            self = .array(values)
            return
        }
        if let object = try? decoder.container(keyedBy: AnyCodingKey.self) {
            var values: [String: JSONValue] = [:]
            for key in object.allKeys {
                values[key.stringValue] = try object.decode(JSONValue.self, forKey: key)
            }
            self = .object(values)
            return
        }
        let single = try decoder.singleValueContainer()
        if single.decodeNil() {
            self = .null
        } else if let value = try? single.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? single.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? single.decode(UInt64.self) {
            self = .unsignedInteger(value)
        } else if let value = try? single.decode(Double.self) {
            self = .number(value)
        } else {
            self = .string(try single.decode(String.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .null:
            var single = encoder.singleValueContainer()
            try single.encodeNil()
        case .bool(let value):
            var single = encoder.singleValueContainer()
            try single.encode(value)
        case .integer(let value):
            var single = encoder.singleValueContainer()
            try single.encode(value)
        case .unsignedInteger(let value):
            var single = encoder.singleValueContainer()
            try single.encode(value)
        case .number(let value):
            var single = encoder.singleValueContainer()
            try single.encode(value)
        case .string(let value):
            var single = encoder.singleValueContainer()
            try single.encode(value)
        case .array(let values):
            var array = encoder.unkeyedContainer()
            for value in values { try array.encode(value) }
        case .object(let values):
            var object = encoder.container(keyedBy: AnyCodingKey.self)
            for (key, value) in values { try object.encode(value, forKey: AnyCodingKey(key)) }
        }
    }
}

struct AnyCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(_ string: String) {
        stringValue = string
        intValue = nil
    }

    init?(stringValue: String) { self.init(stringValue) }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}

/// A local adjustment with a mask kind or operation this build does not know, for example
/// one written by a newer version. It is not rendered or shown, but it is
/// written back unchanged at its original position, so opening and saving a
/// sidecar never drops it.
public struct UnrecognizedLocalAdjustment: Codable, Hashable, Sendable {
    /// Index in the saved `localAdjustments` array.
    public let position: Int
    /// The entry's `kind` value, if it had one.
    public let kind: String?
    public let payload: JSONValue

    public init(position: Int, kind: String?, payload: JSONValue) {
        self.position = position
        self.kind = kind
        self.payload = payload
    }
}

/// Decodes one `localAdjustments` element. An entry with an unknown mask kind
/// or component operation is kept as raw JSON. Other decoding errors still fail.
enum LocalAdjustmentElement: Decodable {
    case known(LocalAdjustment)
    case unrecognized(kind: String?, payload: JSONValue)

    private struct KindProbe: Decodable {
        struct Component: Decodable {
            let kind: String?
            let operation: String?

            private enum CodingKeys: String, CodingKey { case kind, operation }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                kind = try? container.decodeIfPresent(String.self, forKey: .kind)
                operation = try? container.decodeIfPresent(String.self, forKey: .operation)
            }
        }
        let kind: String?
        let components: [Component]?

        private enum CodingKeys: String, CodingKey { case kind, components }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            kind = try? container.decodeIfPresent(String.self, forKey: .kind)
            components = try? container.decodeIfPresent([Component].self, forKey: .components)
        }
    }

    init(from decoder: Decoder) throws {
        let probe = try KindProbe(from: decoder)
        let unknownBase = probe.kind.map { LocalAdjustmentKind(rawValue: $0) == nil } ?? false
        let unknown = unknownBase || (probe.components ?? []).contains { component in
            let unknownKind = component.kind.map { !LocalMaskKind.knownRawValues.contains($0) } ?? false
            let unknownOperation = component.operation.map { LocalMaskOperation(rawValue: $0) == nil } ?? false
            return unknownKind || unknownOperation
        }
        if unknown {
            self = .unrecognized(kind: probe.kind, payload: try JSONValue(from: decoder))
        } else {
            self = .known(try LocalAdjustment(from: decoder))
        }
    }
}

extension PhotoAdjustments {
    /// Splits a decoded `localAdjustments` array into the entries this build
    /// knows and the ones it keeps as raw JSON.
    static func decodeLocalAdjustments(
        _ elements: [LocalAdjustmentElement]
    ) -> (known: [LocalAdjustment], unrecognized: [UnrecognizedLocalAdjustment]) {
        var known: [LocalAdjustment] = []
        var unrecognized: [UnrecognizedLocalAdjustment] = []
        for (position, element) in elements.enumerated() {
            switch element {
            case .known(let adjustment):
                known.append(adjustment)
            case .unrecognized(let kind, let payload):
                unrecognized.append(UnrecognizedLocalAdjustment(position: position, kind: kind, payload: payload))
            }
        }
        return (known, unrecognized)
    }

    /// Re-inserts the unrecognized entries at their saved positions. A
    /// position past the end, after the user removed entries, is clamped.
    static func encodedLocalAdjustments(
        _ known: [LocalAdjustment], unrecognized: [UnrecognizedLocalAdjustment]
    ) -> [LocalAdjustmentEncodingElement] {
        var result = known.map(LocalAdjustmentEncodingElement.known)
        for entry in unrecognized.sorted(by: { $0.position < $1.position }) {
            result.insert(.unrecognized(entry.payload), at: Swift.min(Swift.max(entry.position, 0), result.count))
        }
        return result
    }
}

enum LocalAdjustmentEncodingElement: Encodable {
    case known(LocalAdjustment)
    case unrecognized(JSONValue)

    func encode(to encoder: Encoder) throws {
        switch self {
        case .known(let adjustment): try adjustment.encode(to: encoder)
        case .unrecognized(let payload): try payload.encode(to: encoder)
        }
    }
}
