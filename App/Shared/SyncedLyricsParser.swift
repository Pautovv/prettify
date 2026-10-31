import Foundation

enum SyncedLyricsParser {
    private static let timestampPattern = #"\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]"#

    static func parse(_ source: String?) -> [LyricLine] {
        guard let source, !source.isEmpty,
              let regex = try? NSRegularExpression(pattern: timestampPattern) else {
            return []
        }

        var result: [LyricLine] = []
        for rawLine in source.components(separatedBy: .newlines) {
            let range = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)
            let matches = regex.matches(in: rawLine, range: range)
            guard !matches.isEmpty else { continue }

            let lyricStart = matches.last?.range.location.advanced(by: matches.last?.range.length ?? 0) ?? 0
            let textIndex = String.Index(utf16Offset: lyricStart, in: rawLine)
            let text = String(rawLine[textIndex...]).trimmingCharacters(in: .whitespaces)

            for match in matches {
                guard let minuteRange = Range(match.range(at: 1), in: rawLine),
                      let secondRange = Range(match.range(at: 2), in: rawLine),
                      let minutes = Double(rawLine[minuteRange]),
                      let seconds = Double(rawLine[secondRange]) else { continue }

                var fraction = 0.0
                if match.range(at: 3).location != NSNotFound,
                   let fractionRange = Range(match.range(at: 3), in: rawLine) {
                    let digits = String(rawLine[fractionRange])
                    fraction = (Double(digits) ?? 0) / pow(10, Double(digits.count))
                }

                guard seconds < 60 else { continue }
                result.append(LyricLine(time: minutes * 60 + seconds + fraction, text: text))
            }
        }

        return result.sorted {
            if $0.time == $1.time { return $0.text < $1.text }
            return $0.time < $1.time
        }
    }

    static func render(_ lines: [LyricLine]) -> String {
        lines.sorted { $0.time < $1.time }.map { line in
            let totalHundredths = max(Int((line.time * 100).rounded()), 0)
            let minutes = totalHundredths / 6_000
            let seconds = (totalHundredths / 100) % 60
            let hundredths = totalHundredths % 100
            return String(format: "[%02d:%02d.%02d]%@", minutes, seconds, hundredths, line.text)
        }.joined(separator: "\n")
    }
}
