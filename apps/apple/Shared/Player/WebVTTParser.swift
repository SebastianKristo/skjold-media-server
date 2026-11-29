import Foundation

struct SubtitleCue: Hashable, Sendable {
    let start: Double
    let end: Double
    let text: String
}

/// Lightweight WebVTT (and SRT) parser. Ignores styling, regions and positioning; strips tags.
enum WebVTTParser {
    static func parse(_ content: String) -> [SubtitleCue] {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")

        var cues: [SubtitleCue] = []
        var block: [String] = []

        func flush() {
            defer { block.removeAll(keepingCapacity: true) }
            guard let timingIndex = block.firstIndex(where: { $0.contains("-->") }) else { return }
            let timing = block[timingIndex].components(separatedBy: "-->")
            guard timing.count == 2,
                  let start = parseTimestamp(timing[0]),
                  let endToken = timing[1].split(whereSeparator: { $0 == " " || $0 == "\t" }).first,
                  let end = parseTimestamp(String(endToken)),
                  end > start else { return }
            let lines = block[(timingIndex + 1)...]
            let text = clean(lines.joined(separator: "\n"))
            guard !text.isEmpty else { return }
            cues.append(SubtitleCue(start: start, end: end, text: text))
        }

        for rawLine in normalized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else {
                block.append(line)
            }
        }
        flush()
        return cues.sorted { $0.start < $1.start }
    }

    /// "01:02:03.456", "02:03.456" or SRT "01:02:03,456".
    static func parseTimestamp(_ raw: String) -> Double? {
        let text = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = text.split(separator: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    static func clean(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "\\{\\\\[^}]*\\}", with: "", options: .regularExpression) // ASS overrides
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&quot;": "\"", "&#39;": "'", "&lrm;": "", "&rlm;": ""]
        for (entity, value) in entities {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Text of all cues active at `time` (cues are sorted by start).
    static func text(at time: Double, in cues: [SubtitleCue]) -> String? {
        guard !cues.isEmpty else { return nil }
        // Binary search for the last cue starting at or before `time`.
        var low = 0, high = cues.count - 1, last = -1
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].start <= time {
                last = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard last >= 0 else { return nil }
        var active: [String] = []
        // Walk back over overlapping cues (rarely more than a couple).
        var index = last
        while index >= 0, last - index < 12 {
            let cue = cues[index]
            if cue.start <= time && time < cue.end { active.insert(cue.text, at: 0) }
            index -= 1
        }
        return active.isEmpty ? nil : active.joined(separator: "\n")
    }
}
