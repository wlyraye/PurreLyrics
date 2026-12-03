import Foundation

/// Parses Apple Music Timed Text Markup Language (TTML) lyrics—both line-synced (`/lyrics`)
/// and word/syllable-synced (`/syllable-lyrics`)—into a `LyricsDocument`.
/// Opening credit lines are preserved verbatim without stripping.
public enum TTMLParser {
    public static func parse(_ ttml: String) -> LyricsDocument {
        guard let data = ttml.data(using: .utf8), !data.isEmpty else {
            return LyricsDocument(lines: [])
        }
        let delegate = TTMLXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        guard parser.parse() else {
            return LyricsDocument(lines: [])
        }
        return LyricsDocument(lines: delegate.lines)
    }

    /// Parses TTML clock expressions such as `01:02:03.450`, `02:15.34`, `12.345`, `12.345s`, or `12345ms`.
    public static func parseTimestamp(_ raw: String) -> TimeInterval? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasSuffix("ms") {
            let num = trimmed.dropLast(2)
            guard let ms = Double(num), ms.isFinite, ms >= 0 else { return nil }
            return ms / 1000.0
        }

        if trimmed.hasSuffix("s") {
            let num = trimmed.dropLast(1)
            guard let sec = Double(num), sec.isFinite, sec >= 0 else { return nil }
            return sec
        }

        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            guard let sec = Double(parts[0]), sec.isFinite, sec >= 0 else { return nil }
            return sec
        case 2:
            guard let min = Double(parts[0]),
                  let sec = Double(parts[1]),
                  min.isFinite, sec.isFinite, min >= 0, sec >= 0 else { return nil }
            return min * 60.0 + sec
        case 3:
            guard let hr = Double(parts[0]),
                  let min = Double(parts[1]),
                  let sec = Double(parts[2]),
                  hr.isFinite, min.isFinite, sec.isFinite, hr >= 0, min >= 0, sec >= 0 else { return nil }
            return hr * 3600.0 + min * 60.0 + sec
        default:
            return nil
        }
    }
}

private final class TTMLXMLDelegate: NSObject, XMLParserDelegate {
    private(set) var lines: [LyricLine] = []

    private var insideBody = false
    private var insideParagraph = false
    private var ignoredSpanDepth = 0

    private var currentBegin: TimeInterval?
    private var currentEnd: TimeInterval?
    private var earliestSpanBegin: TimeInterval?
    private var latestSpanEnd: TimeInterval?
    private var currentText = ""

    private static let ignoredRoles: Set<String> = [
        "x-translation",
        "x-roman",
    ]

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = localName(of: elementName)

        if local == "body" {
            insideBody = true
            return
        }
        guard insideBody else { return }

        if local == "p" {
            insideParagraph = true
            ignoredSpanDepth = 0
            currentText = ""
            currentBegin = attributeDict["begin"].flatMap(TTMLParser.parseTimestamp)
            currentEnd = attributeDict["end"].flatMap(TTMLParser.parseTimestamp)
            earliestSpanBegin = nil
            latestSpanEnd = nil
            return
        }

        guard insideParagraph else { return }

        if local == "span" {
            if ignoredSpanDepth > 0 {
                ignoredSpanDepth += 1
                return
            }
            let role = attributeDict["ttm:role"] ?? attributeDict["role"]
            if let role, Self.ignoredRoles.contains(role.lowercased()) {
                ignoredSpanDepth = 1
                return
            }
            if let spanBegin = attributeDict["begin"].flatMap(TTMLParser.parseTimestamp) {
                if let existing = earliestSpanBegin {
                    earliestSpanBegin = min(existing, spanBegin)
                } else {
                    earliestSpanBegin = spanBegin
                }
            }
            if let spanEnd = attributeDict["end"].flatMap(TTMLParser.parseTimestamp) {
                if let existing = latestSpanEnd {
                    latestSpanEnd = max(existing, spanEnd)
                } else {
                    latestSpanEnd = spanEnd
                }
            }
        } else if local == "br", ignoredSpanDepth == 0 {
            currentText.append(" ")
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideBody, insideParagraph, ignoredSpanDepth == 0 else { return }
        currentText.append(string)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = localName(of: elementName)

        if local == "body" {
            insideBody = false
            return
        }

        if local == "span", insideParagraph, ignoredSpanDepth > 0 {
            ignoredSpanDepth -= 1
            return
        }

        if local == "p", insideParagraph {
            insideParagraph = false
            ignoredSpanDepth = 0

            let normalizedText = normalizeWhitespace(currentText)
            let begin = currentBegin ?? earliestSpanBegin
            let end = currentEnd ?? latestSpanEnd

            if let begin, !normalizedText.isEmpty {
                let validEnd = end.flatMap { $0 > begin ? $0 : nil }
                lines.append(LyricLine(startTime: begin, endTime: validEnd, text: normalizedText))
            }
            currentText = ""
            currentBegin = nil
            currentEnd = nil
            earliestSpanBegin = nil
            latestSpanEnd = nil
        }
    }

    private func localName(of elementName: String) -> String {
        if let colon = elementName.lastIndex(of: ":") {
            return String(elementName[elementName.index(after: colon)...]).lowercased()
        }
        return elementName.lowercased()
    }

    private func normalizeWhitespace(_ raw: String) -> String {
        let components = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return components.joined(separator: " ")
    }
}
