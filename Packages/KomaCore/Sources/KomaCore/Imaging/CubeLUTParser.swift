import Foundation

public struct CubeLUT: Sendable {
    public let title: String?
    public let dimension: Int
    public let cubeData: Data
}

public enum CubeLUTError: Error, LocalizedError, Sendable {
    case invalidSize
    case invalidCount(expected: Int, actual: Int)
    case invalidHeader(line: Int)
    case invalidDomain
    case invalidEntry(line: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidSize: "Expected LUT_3D_SIZE between 2 and 65."
        case let .invalidCount(expected, actual): "Expected \(expected) RGB entries, found \(actual)."
        case let .invalidHeader(line): "Invalid cube header on line \(line)."
        case .invalidDomain: "Each DOMAIN_MAX component must exceed DOMAIN_MIN."
        case let .invalidEntry(line): "Expected three finite RGB values on line \(line)."
        }
    }
}

public enum CubeLUTParser {
    public static func parse(url: URL) throws -> CubeLUT {
        let data = try Data(contentsOf: url)
        if let utf8 = String(data: data, encoding: .utf8) {
            return try parse(utf8)
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return try parse(latin1)
        }
        throw CubeLUTError.invalidHeader(line: 1)
    }

    public static func parse(_ text: String) throws -> CubeLUT {
        let normalizedText: Substring = text.first == "\u{FEFF}" ? text.dropFirst() : text[...]
        var title: String?
        var dimension = 0
        var minimum = SIMD3<Float>.zero
        var maximum = SIMD3<Float>(repeating: 1)
        var headers = Set<Substring>()
        var entries = [SIMD4<Float>]()
        var count = 0
        var validatedDomain = false
        var range = SIMD3<Float>(repeating: 1)

        for (offset, raw) in normalizedText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = offset + 1
            let content = raw.drop(while: \.isWhitespace)
            let fields = content.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            guard let key = fields.first else { continue }
            if key.first?.isLetter == true {
                guard count == 0, headers.insert(key).inserted else {
                    throw CubeLUTError.invalidHeader(line: line)
                }
                switch key {
                case "TITLE":
                    let value = content.dropFirst(key.count).drop(while: \.isWhitespace)
                    guard value.first == "\"", let end = value.dropFirst().firstIndex(of: "\"") else {
                        throw CubeLUTError.invalidHeader(line: line)
                    }
                    let rest = value[value.index(after: end)...].drop(while: \.isWhitespace)
                    guard rest.isEmpty || rest.first == "#" else { throw CubeLUTError.invalidHeader(line: line) }
                    title = String(value.dropFirst()[..<end])
                case "LUT_3D_SIZE":
                    guard fields.count == 2, let size = Int(fields[1]), (2...65).contains(size) else {
                        throw CubeLUTError.invalidSize
                    }
                    dimension = size
                    entries.reserveCapacity(size * size * size)
                case "DOMAIN_MIN":
                    minimum = try triplet(fields.dropFirst(), line: line)
                case "DOMAIN_MAX":
                    maximum = try triplet(fields.dropFirst(), line: line)
                default:
                    throw CubeLUTError.invalidHeader(line: line)
                }
                continue
            }

            guard dimension != 0 else { throw CubeLUTError.invalidSize }
            if !validatedDomain {
                range = maximum - minimum
                guard range.min() > 0, range.max().isFinite else { throw CubeLUTError.invalidDomain }
                validatedDomain = true
            }
            let rgb = (try triplet(fields[...], line: line) - minimum) / range
            guard rgb.min().isFinite, rgb.max().isFinite else { throw CubeLUTError.invalidEntry(line: line) }
            count += 1
            // Both .cube and CIColorCube vary red fastest, then green, then blue.
            if count <= dimension * dimension * dimension {
                entries.append(SIMD4(rgb, 1))
            }
        }
        guard dimension != 0 else { throw CubeLUTError.invalidSize }
        if !validatedDomain {
            range = maximum - minimum
            guard range.min() > 0, range.max().isFinite else { throw CubeLUTError.invalidDomain }
        }
        let expected = dimension * dimension * dimension
        guard count == expected else { throw CubeLUTError.invalidCount(expected: expected, actual: count) }
        return CubeLUT(title: title, dimension: dimension, cubeData: entries.withUnsafeBytes { Data($0) })
    }

    private static func triplet(_ fields: ArraySlice<Substring>, line: Int) throws -> SIMD3<Float> {
        guard fields.count == 3, let r = Float(fields[fields.startIndex]),
              let g = Float(fields[fields.startIndex + 1]), let b = Float(fields[fields.startIndex + 2]),
              r.isFinite, g.isFinite, b.isFinite else { throw CubeLUTError.invalidEntry(line: line) }
        return SIMD3(r, g, b)
    }
}
