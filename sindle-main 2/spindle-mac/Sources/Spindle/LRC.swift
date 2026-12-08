import Foundation

struct LyricLine: Equatable {
    let time: Double
    let text: String
}

enum LRC {
    static func parse(_ file: String) -> [LyricLine] {
        let pattern = try! NSRegularExpression(pattern: #"\[(\d+):(\d{2}(?:[\.,]\d{1,3})?)\]"#)
        var results: [LyricLine] = []
        for raw in file.split(whereSeparator: \.isNewline) {
            let line = String(raw) as NSString
            let matches = pattern.matches(in: line as String, range: NSRange(location: 0, length: line.length))
            guard let last = matches.last else { continue }
            let text = line.substring(from: NSMaxRange(last.range)).trimmingCharacters(in: .whitespaces)
            for match in matches {
                guard let mins = Double(line.substring(with: match.range(at: 1))),
                      let secs = Double(line.substring(with: match.range(at: 2)).replacingOccurrences(of: ",", with: ".")), secs < 60 else { continue }
                results.append(LyricLine(time: mins * 60 + secs, text: text))
            }
        }
        return results.enumerated().sorted { a, b in a.element.time == b.element.time ? a.offset < b.offset : a.element.time < b.element.time }.map(\.element)
    }
}

