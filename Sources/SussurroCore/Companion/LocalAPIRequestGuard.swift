#if os(macOS)
import Foundation

public struct MultipartFormField: Equatable, Sendable {
    public let name: String
    public let filename: String?
    public let contentType: String?
    public let data: Data

    public init(name: String, filename: String?, contentType: String?, data: Data) {
        self.name = name
        self.filename = filename
        self.contentType = contentType
        self.data = data
    }
}

/// Validates local HTTP headers against DNS rebinding and browser CSRF, and parses bounded `multipart/form-data` uploads.
public enum LocalAPIRequestGuard {
    public static func validateLoopbackHeaders(host: String?, origin: String?, port: UInt16) -> String? {
        if let origin, !origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Cross-origin requests are forbidden."
        }
        guard let rawHost = host?.trimmingCharacters(in: .whitespacesAndNewlines), !rawHost.isEmpty else {
            return "Missing Host header."
        }

        let normalized = rawHost.lowercased()
        let allowedHosts: Set<String> = [
            "127.0.0.1",
            "127.0.0.1:\(port)",
            "localhost",
            "localhost:\(port)",
            "[::1]",
            "[::1]:\(port)",
        ]
        guard allowedHosts.contains(normalized) else {
            return "Host '\(rawHost)' is not an allowed loopback authority."
        }
        return nil
    }

    public static func extractMultipartBoundary(from contentType: String?) -> String? {
        guard let contentType else { return nil }
        for part in contentType.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("boundary=") {
                var boundary = String(trimmed.dropFirst("boundary=".count))
                if boundary.hasPrefix("\""), boundary.hasSuffix("\""), boundary.count >= 2 {
                    boundary = String(boundary.dropFirst().dropLast())
                }
                return boundary.isEmpty ? nil : boundary
            }
        }
        return nil
    }

    public static func parseMultipartFormData(body: Data, boundary: String) -> [MultipartFormField] {
        guard !boundary.isEmpty, !body.isEmpty else { return [] }
        let openingDelimiter = Data("--\(boundary)".utf8)
        let partDelimiter = Data("\r\n--\(boundary)".utf8)
        let crlfcrlf = Data("\r\n\r\n".utf8)
        let crlf = Data("\r\n".utf8)
        let closingMarker = Data("--".utf8)

        guard let firstRange = body.range(of: openingDelimiter, options: [], in: body.startIndex..<body.endIndex) else {
            return []
        }

        var fields: [MultipartFormField] = []
        var cursor = firstRange.upperBound

        while cursor < body.endIndex {
            if body[cursor...].starts(with: closingMarker) {
                break
            }
            guard body[cursor...].starts(with: crlf) else {
                break
            }
            let partStart = body.index(cursor, offsetBy: 2)

            // Scan forward for a valid part boundary (`\r\n--boundary` followed strictly by `\r\n` or `--`),
            // so arbitrary binary PCM bytes matching `--boundary` inside audio payloads cannot truncate uploads.
            var searchFrom = partStart
            var matchedBoundary: (partEnd: Data.Index, nextCursor: Data.Index, isClosing: Bool)?
            while let candidate = body.range(of: partDelimiter, options: [], in: searchFrom..<body.endIndex) {
                let after = candidate.upperBound
                if body[after...].starts(with: crlf) {
                    matchedBoundary = (candidate.lowerBound, after, false)
                    break
                } else if body[after...].starts(with: closingMarker) {
                    matchedBoundary = (candidate.lowerBound, after, true)
                    break
                }
                searchFrom = candidate.upperBound
            }

            guard let match = matchedBoundary else {
                break
            }

            if let headerSplit = body.range(of: crlfcrlf, options: [], in: partStart..<match.partEnd) {
                let headerText = String(decoding: body[partStart..<headerSplit.lowerBound], as: UTF8.self)
                let partData = Data(body[headerSplit.upperBound..<match.partEnd])

                var fieldName: String?
                var filename: String?
                var contentType: String?
                for line in headerText.components(separatedBy: "\r\n") {
                    if line.lowercased().hasPrefix("content-disposition:") {
                        fieldName = extractQuotedParameter("name", in: line)
                        filename = extractQuotedParameter("filename", in: line)
                    } else if line.lowercased().hasPrefix("content-type:") {
                        contentType = line.dropFirst("content-type:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                if let fieldName, !fieldName.isEmpty {
                    fields.append(MultipartFormField(name: fieldName, filename: filename, contentType: contentType, data: partData))
                }
            }

            if match.isClosing {
                break
            }
            cursor = match.nextCursor
        }

        return fields
    }

    private static func extractQuotedParameter(_ key: String, in headerLine: String) -> String? {
        for segment in headerLine.split(separator: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = "\(key)="
            if trimmed.lowercased().hasPrefix(prefix) {
                var val = String(trimmed.dropFirst(prefix.count))
                if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
                return val
            }
        }
        return nil
    }
}
#endif
