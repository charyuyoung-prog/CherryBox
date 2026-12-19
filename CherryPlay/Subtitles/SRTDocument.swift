import Foundation

nonisolated struct SubtitleCue: Identifiable, Equatable, Sendable {
    let id: Int
    let start: Double
    let end: Double
    let text: String
}

/// SRT、VTT、逐行 LRC 和 ASS 对话 只在内存中解析；时间区间为 [start, end)。
nonisolated struct SRTDocument: Sendable {
    static let supportedExtensions = ["srt", "vtt", "lrc", "ass"]
    let cues: [SubtitleCue]
    private let latestEnds: [Double]
    private let indicesByID: [Int: Int]

    init(text: String) {
        let normalized = text.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if let ass = Self.assCues(normalized) {
            self.init(parsed: ass)
            return
        }
        var parsed: [SubtitleCue] = []
        var lines: [String] = []
        func appendBlock() {
            guard let index = lines.firstIndex(where: { $0.contains("-->") }) else { return }
            let interval = lines[index].components(separatedBy: "-->")
            guard interval.count == 2, let start = Self.timestamp(interval[0]),
                  let end = Self.timestamp(interval[1]), end > start else { return }
            let caption = lines.dropFirst(index + 1).joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !caption.isEmpty else { return }
            parsed.append(SubtitleCue(id: parsed.count, start: start, end: end, text: caption))
        }
        for line in normalized.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                appendBlock(); lines.removeAll(keepingCapacity: true)
            } else { lines.append(line) }
        }
        appendBlock()
        // LRC 没有箭头时间区间；保留原有 SRT/VTT 解析与重叠区间行为。
        if parsed.isEmpty { parsed = Self.lrcCues(normalized) }
        self.init(parsed: parsed)
    }

    private init(parsed: [SubtitleCue]) {
        cues = parsed.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        indicesByID = Dictionary(uniqueKeysWithValues: cues.enumerated().map { ($0.element.id, $0.offset) })
        var maximum = 0.0
        latestEnds = cues.map { maximum = max(maximum, $0.end); return maximum }
    }

    private init(cues: [SubtitleCue], latestEnds: [Double], indicesByID: [Int: Int]) {
        self.cues = cues
        self.latestEnds = latestEnds
        self.indicesByID = indicesByID
    }

    /// 只替换显示正文，复用原有的时间轴和定位索引。
    func simplifiedChinese() throws -> Self {
        let transform = StringTransform("Hant-Hans")
        let converted = try cues.map { cue in
            try Task.checkCancellation()
            let text = cue.text.applyingTransform(transform, reverse: false) ?? cue.text
            return SubtitleCue(id: cue.id, start: cue.start, end: cue.end, text: text)
        }
        return Self(cues: converted, latestEnds: latestEnds, indicesByID: indicesByID)
    }

    /// 当前句ID查表；字幕空档使用同一有序起点索引，不让每行各自扫描整段字幕。
    func readingIndex(at seconds: Double, currentCueID: Int?) -> Int? {
        if let currentCueID, let index = indicesByID[currentCueID] { return index }
        guard !cues.isEmpty else { return nil }
        return max(0, precedingIndex(at: seconds))
    }

    private func precedingIndex(at seconds: Double) -> Int {
        var low = 0, high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].start <= seconds { low = middle + 1 } else { high = middle }
        }
        return low - 1
    }

    func currentCue(at seconds: Double) -> SubtitleCue? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        var index = precedingIndex(at: seconds)
        // 重叠区间选择开始时间最近的有效句；后一句结束后仍可回到未结束的前一句。
        while index >= 0, latestEnds[index] > seconds {
            if cues[index].end > seconds { return cues[index] }
            index -= 1
        }
        return nil
    }

    static func load(url: URL) throws -> SRTDocument {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 10 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        return try SRTDocument(data: Data(contentsOf: url))
    }

    init(data: Data) throws {
        guard data.count <= 10 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else { text = String(data: data, encoding: .utf8) }
        guard let text else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        self.init(text: text)
    }

    private static func assCues(_ text: String) -> [SubtitleCue]? {
        guard text.range(of: "[Events]", options: .caseInsensitive) != nil else { return nil }
        var isEvents = false, foundEvents = false
        var columns = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        var result: [SubtitleCue] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                isEvents = line.lowercased() == "[events]"
                foundEvents = foundEvents || isEvents
                continue
            }
            guard isEvents, let colon = line.firstIndex(of: ":") else { continue }
            let body = line[line.index(after: colon)...]
            switch line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() {
            case "format":
                columns = body.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            case "dialogue":
                guard columns.last == "text", let startColumn = columns.firstIndex(of: "start"),
                      let endColumn = columns.firstIndex(of: "end") else { continue }
                let values = body.split(separator: ",", maxSplits: columns.count - 1, omittingEmptySubsequences: false)
                guard values.count == columns.count, let start = timestamp(String(values[startColumn])),
                      let end = timestamp(String(values[endColumn])), end > start,
                      let rawText = values.last else { continue }
                let caption = assDialogue(String(rawText))
                guard !caption.isEmpty else { continue }
                result.append(.init(id: result.count, start: start, end: end, text: caption))
            default: continue
            }
        }
        return foundEvents ? result : nil
    }

    private static func assDialogue(_ text: String) -> String {
        // 插入的矢量绘图与样式标签不参与正文显示。
        text.replacingOccurrences(of: #"\{[^}]*\\p[1-9][0-9]*[^}]*\}.*?(?=\{[^}]*\\p0\b|$)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: "\u{00A0}")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// LRC 每句持续到下一时间点；空时间行清屏，最后一句持续到音轨结束。
    /// 同一时间的不同文字合为一段，兼容原文与译文分别占行的文件。
    private static func lrcCues(_ text: String) -> [SubtitleCue] {
        var entries: [(time: Double, text: String, order: Int)] = []
        var offset = 0.0
        for raw in text.components(separatedBy: "\n") {
            if let parsedOffset = lrcOffset(raw) {
                offset = parsedOffset
                continue
            }
            let (tags, body) = lrcLine(raw)
            for tag in tags { entries.append((tag.time, body, entries.count)) }
        }
        // 偏移量作用于整个文件，包括 offset 标签之前的句子；正值提前显示。
        entries = entries.compactMap { entry in
            let time = entry.time - offset
            return time.isFinite ? (time, entry.text, entry.order) : nil
        }.sorted { $0.time == $1.time ? $0.order < $1.order : $0.time < $1.time }
        var groups: [(time: Double, lines: [String])] = []
        for entry in entries {
            if groups.last?.time != entry.time { groups.append((entry.time, [])) }
            if !entry.text.isEmpty, !groups[groups.count - 1].lines.contains(entry.text) {
                groups[groups.count - 1].lines.append(entry.text)
            }
        }
        return groups.enumerated().compactMap { index, group in
            guard !group.lines.isEmpty else { return nil }
            let end = index + 1 < groups.count ? groups[index + 1].time : Double.infinity
            guard end > max(0, group.time) else { return nil }
            return SubtitleCue(id: index, start: max(0, group.time), end: end, text: group.lines.joined(separator: "\n"))
        }
    }

    private static func lrcOffset(_ line: String) -> Double? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("[offset:"), let end = trimmed.firstIndex(of: "]"),
              let milliseconds = Double(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 8)..<end]),
              milliseconds.isFinite else { return nil }
        return milliseconds / 1000
    }

    private static func lrcLine(_ line: String) -> (tags: [(time: Double, range: Range<String.Index>)], body: String) {
        func skippingWhitespace(from start: String.Index) -> String.Index {
            line[start...].firstIndex { !$0.unicodeScalars.allSatisfy(CharacterSet.whitespaces.contains) } ?? line.endIndex
        }

        var tags: [(Double, Range<String.Index>)] = []
        var cursor = skippingWhitespace(from: line.startIndex)
        while cursor < line.endIndex, line[cursor] == "[",
              let end = line[cursor...].firstIndex(of: "]"),
              let time = lrcTimestamp(String(line[line.index(after: cursor)..<end])) {
            let next = line.index(after: end)
            tags.append((time, cursor..<next))
            cursor = skippingWhitespace(from: next)
        }
        return (tags, line[cursor...].trimmingCharacters(in: .whitespaces))
    }

    private static func lrcTimestamp(_ token: String) -> Double? {
        let parts = token.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[0].allSatisfy(\.isNumber),
              let minutes = Double(parts[0]) else { return nil }
        let seconds = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(seconds.count), !seconds[0].isEmpty, seconds[0].allSatisfy(\.isNumber),
              let whole = Double(seconds[0]), whole < 60 else { return nil }
        var fraction = 0.0
        if seconds.count == 2 {
            guard (1...3).contains(seconds[1].count), seconds[1].allSatisfy(\.isNumber),
                  let value = Double("0." + seconds[1]) else { return nil }
            fraction = value
        }
        let time = minutes * 60 + whole + fraction
        return time.isFinite ? time : nil
    }

    private static func timestamp(_ raw: String) -> Double? {
        guard let token = raw.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        var parts = token.replacingOccurrences(of: ".", with: ",").split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2 { parts.insert("0", at: 0) }
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }),
              parts[0].allSatisfy(\.isNumber), parts[1].allSatisfy(\.isNumber),
              let hours = Double(parts[0]), let minutes = Double(parts[1]), minutes < 60 else { return nil }
        let last = parts[2].split(separator: ",", omittingEmptySubsequences: false)
        guard last.count == 2, last[0].allSatisfy(\.isNumber), !last[0].isEmpty,
              (1...3).contains(last[1].count), last[1].allSatisfy(\.isNumber),
              let seconds = Double(last[0]), seconds < 60, let fraction = Double("0." + last[1]) else { return nil }
        let time = hours * 3600 + minutes * 60 + seconds + fraction
        return time.isFinite ? time : nil
    }
}

extension SRTDocument {
    nonisolated enum EditError: LocalizedError {
        case sourceChanged, invalidText, invalidTime, timingConflict, inlineTimingConflict, unsupported

        var errorDescription: String? {
            switch self {
            case .sourceChanged: "字幕文件已变动。请重新打开字幕后再修改。"
            case .invalidText: "请输入字幕正文。可以换行，但中间不能留空行。"
            case .invalidTime: "请输入有效的时间。结束时间需要晚于开始时间。"
            case .timingConflict: "这个时间与其他歌词或清屏时间冲突，或无法用这份 LRC 的时间精度表示。"
            case .inlineTimingConflict: "这句 VTT 的正文含有独立时间标记。起止时间需要把这些标记留在句内。"
            case .unsupported: "这份字幕的格式无法安全地写回。"
            }
        }
    }

    static let editableExtensions: Set<String> = ["srt", "vtt", "lrc"]

    struct CueTiming: Equatable, Sendable {
        let start: Int
        let end: Int?

        static func milliseconds(_ seconds: Double) -> Int? {
            Int(exactly: (seconds * 1000).rounded())
        }

        static func parse(_ input: String) -> Int? {
            let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.allSatisfy({ ($0.isASCII && $0.isNumber) || ":.,".contains($0) }) else { return nil }
            let token = trimmed.contains(".") || trimmed.contains(",") ? trimmed : trimmed + ".000"
            guard let seconds = SRTDocument.timestamp(token) else { return nil }
            return milliseconds(seconds)
        }

        static func seconds(_ milliseconds: Int) -> Double {
            Double(milliseconds / 1000) + Double(milliseconds % 1000) / 1000
        }

        static func label(_ milliseconds: Int, decimal: String = ".", lrc: Bool = false) -> String {
            func padded(_ value: Int, to width: Int) -> String {
                let digits = String(value)
                return String(repeating: "0", count: max(0, width - digits.count)) + digits
            }

            let seconds = milliseconds / 1000
            let minutes = seconds / 60
            let clock = lrc ? padded(minutes, to: 2) : padded(minutes / 60, to: 2) + ":" + padded(minutes % 60, to: 2)
            return clock + ":" + padded(seconds % 60, to: 2) + decimal + padded(milliseconds % 1000, to: 3)
        }
    }

    struct CueInsertion: Sendable {
        let timing: CueTiming
        let text: String
    }

    /// 一次应用正文和时间修改，保留文件编码与未编辑的内容。
    static func applyingEdits(to data: Data, format: String, originalCues: [SubtitleCue],
                              replacements: [Int: String], timings: [Int: CueTiming] = [:],
                              deletions: Set<Int> = [], insertions: [CueInsertion] = []) throws -> (Data, Self) {
        guard editableExtensions.contains(format) else { throw EditError.unsupported }
        let original = try Self(data: data)
        guard original.cues == originalCues else { throw EditError.sourceChanged }
        guard replacements.keys.allSatisfy({ original.indicesByID[$0] != nil }),
              timings.keys.allSatisfy({ original.indicesByID[$0] != nil }),
              deletions.allSatisfy({ original.indicesByID[$0] != nil }) else { throw EditError.sourceChanged }
        let isLRC = format == "lrc"
        for time in Array(timings.values) + insertions.map(\.timing) {
            guard time.start >= 0 else { throw EditError.invalidTime }
            if isLRC {
                guard time.end == nil else { throw EditError.invalidTime }
            } else {
                guard let end = time.end, end > time.start else { throw EditError.invalidTime }
            }
        }
        func lines(for replacement: String) throws -> [String] {
            let lines = replacement.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
            guard lines.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
                  !replacement.contains("\u{FEFF}"), !replacement.contains("\0") else { throw EditError.invalidText }
            return isLRC ? lines.map { $0.trimmingCharacters(in: .whitespaces) } : lines
        }

        let edits = try replacements.mapValues { try lines(for: $0) }
        let additions = try insertions.map { (timing: $0.timing, lines: try lines(for: $0.text)) }

        let encoding: String.Encoding
        let bomLength: Int
        if data.starts(with: [0xFF, 0xFE]) { encoding = .utf16LittleEndian; bomLength = 2 }
        else if data.starts(with: [0xFE, 0xFF]) { encoding = .utf16BigEndian; bomLength = 2 }
        else { encoding = .utf8; bomLength = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0 }
        guard var source = String(data: data.dropFirst(bomLength), encoding: encoding) else { throw EditError.unsupported }
        var expected = original.cues.map { cue in
            let timing = timings[cue.id]
            return SubtitleCue(id: cue.id,
                               start: !isLRC ? timing.map { CueTiming.seconds($0.start) } ?? cue.start : cue.start,
                               end: timing?.end.map(CueTiming.seconds) ?? cue.end,
                               text: edits[cue.id]?.joined(separator: "\n") ?? cue.text)
        }
        if isLRC {
            (source, expected) = try replacingLRCText(in: source, edits: edits, timings: timings,
                                                      deletions: deletions, additions: additions, expected: expected)
        } else {
            let rewritten = try replacingTimedBlocks(in: source, edits: edits, timings: timings,
                                                     deletions: deletions, additions: additions, isWebVTT: format == "vtt")
            source = rewritten.text
            if !deletions.isEmpty || !additions.isEmpty {
                var byID = Dictionary(uniqueKeysWithValues: expected.map { ($0.id, $0) })
                for (index, addition) in additions.enumerated() {
                    guard let end = addition.timing.end else { throw EditError.invalidTime }
                    let id = -index - 1
                    byID[id] = SubtitleCue(id: id, start: CueTiming.seconds(addition.timing.start),
                                           end: CueTiming.seconds(end), text: addition.lines.joined(separator: "\n"))
                }
                expected = rewritten.order.enumerated().compactMap { index, id in
                    byID[id].map { SubtitleCue(id: index, start: $0.start, end: $0.end, text: $0.text) }
                }
            }
            expected = Self(parsed: expected).cues
        }
        guard let encoded = source.data(using: encoding) else { throw EditError.unsupported }
        let result = Data(data.prefix(bomLength)) + encoded
        guard result.count <= 10 * 1024 * 1024 else { throw EditError.invalidText }
        let updated = try Self(data: result)
        guard updated.cues == expected else { throw EditError.unsupported }
        return (result, updated)
    }

    private static func replacingTimedBlocks(in source: String, edits: [Int: [String]],
                                             timings: [Int: CueTiming], deletions: Set<Int>,
                                             additions: [(timing: CueTiming, lines: [String])],
                                             isWebVTT: Bool) throws -> (text: String, order: [Int]) {
        let newlinePattern = #"\r\n|\r(?!\n)|(?<!\r)\n"#
        let separator = try NSRegularExpression(pattern: "(?:\(newlinePattern))[^\\S\\r\\n]*(?=\(newlinePattern))")
        let sourceRange = NSRange(source.startIndex..., in: source)
        let matches = separator.matches(in: source, range: sourceRange)
        let inlineTimes = isWebVTT && !timings.isEmpty
            ? try NSRegularExpression(pattern: #"<(?:[0-9]{2,}:)?[0-9]{2}:[0-9]{2}\.[0-9]{3}>"#) : nil
        var lower = source.startIndex
        var parsedCount = 0
        let changedIDs = Set(edits.keys).union(timings.keys).union(deletions)
        let newline = source.first(where: isFileNewline).map(String.init) ?? "\n"
        let decimal = isWebVTT ? "." : ","
        let sortedAdditions = additions.enumerated().sorted {
            $0.element.timing.start == $1.element.timing.start ? $0.offset < $1.offset
                : $0.element.timing.start < $1.element.timing.start
        }
        let usedNumbers = !isWebVTT && !additions.isEmpty
            ? Set(source.split(whereSeparator: isFileNewline).compactMap {
                Int($0.trimmingCharacters(in: .whitespaces))
            }) : []
        var nextNumber = 1
        var pending = 0
        var order: [Int] = []
        var written = 0
        var cursor = source.startIndex
        var output = ""
        func appendNewCues(before seconds: Double) throws {
            while pending < sortedAdditions.count {
                let (index, addition) = sortedAdditions[pending]
                guard CueTiming.seconds(addition.timing.start) < seconds else { break }
                guard let end = addition.timing.end else { throw EditError.invalidTime }
                if !isWebVTT {
                    while usedNumbers.contains(nextNumber) { nextNumber += 1 }
                    output += String(nextNumber) + newline
                    nextNumber += 1
                }
                output += CueTiming.label(addition.timing.start, decimal: decimal) + " --> "
                    + CueTiming.label(end, decimal: decimal) + newline
                output += addition.lines.joined(separator: newline) + newline + newline
                order.append(-index - 1)
                pending += 1
            }
        }
        // 空行分隔符保留在替换范围之外。
        for offset in 0...matches.count {
            let boundary = offset < matches.count ? Range(matches[offset].range, in: source) : nil
            let block = source[lower..<(boundary?.lowerBound ?? source.endIndex)]
            let blockLines = block.split(omittingEmptySubsequences: false, whereSeparator: Self.isFileNewline)
            if let timing = blockLines.first(where: { $0.contains("-->") }),
               let parsed = Self(text: String(block)).cues.first,
               timing.endIndex < block.endIndex {
                if !deletions.contains(parsedCount) {
                    let actualStart = timings[parsedCount].map { CueTiming.seconds($0.start) } ?? parsed.start
                    if pending < sortedAdditions.count,
                       CueTiming.seconds(sortedAdditions[pending].element.timing.start) < actualStart {
                        output += source[cursor..<block.startIndex]
                        cursor = block.startIndex
                        if !output.isEmpty { output += newline }
                        if isWebVTT, output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            output += "WEBVTT" + newline + newline
                        }
                        try appendNewCues(before: actualStart)
                    }
                    order.append(parsedCount)
                }
                if changedIDs.contains(parsedCount) {
                    if isWebVTT,
                       let firstWord = blockLines.first?.split(whereSeparator: \.isWhitespace).first,
                       ["WEBVTT", "NOTE", "STYLE", "REGION"].contains(firstWord) {
                        throw EditError.unsupported
                    }
                    if deletions.contains(parsedCount) {
                        output += source[cursor..<block.startIndex]
                        cursor = block.endIndex
                    } else if let time = timings[parsedCount] {
                        guard let arrow = timing.range(of: "-->"),
                              let startToken = timing[..<arrow.lowerBound].split(whereSeparator: \.isWhitespace).first,
                              let endToken = timing[arrow.upperBound...].split(whereSeparator: \.isWhitespace).first,
                              let end = time.end else { throw EditError.unsupported }
                        if let inlineTimes {
                            let caption = edits[parsedCount]?.joined(separator: "\n") ?? String(block[timing.endIndex...])
                            let matches = inlineTimes.matches(in: caption, range: NSRange(caption.startIndex..., in: caption))
                            for match in matches {
                                guard let range = Range(match.range, in: caption),
                                      let mark = timestamp(String(caption[range].dropFirst().dropLast())),
                                      CueTiming.seconds(time.start) < mark, mark < CueTiming.seconds(end) else {
                                    throw EditError.inlineTimingConflict
                                }
                            }
                        }
                        let decimal = isWebVTT ? "." : ","
                        output += source[cursor..<startToken.startIndex]
                        output += timestamp(String(startToken)) == CueTiming.seconds(time.start)
                            ? String(startToken) : CueTiming.label(time.start, decimal: decimal)
                        output += source[startToken.endIndex..<endToken.startIndex]
                        output += timestamp(String(endToken)) == CueTiming.seconds(end)
                            ? String(endToken) : CueTiming.label(end, decimal: decimal)
                        cursor = endToken.endIndex
                    }
                    if !deletions.contains(parsedCount), let lines = edits[parsedCount] {
                        let newline = source[timing.endIndex]
                        var end = block.endIndex
                        while end > timing.endIndex, source[source.index(before: end)].isNewline {
                            end = source.index(before: end)
                        }
                        output += source[cursor..<source.index(after: timing.endIndex)]
                        output += lines.joined(separator: String(newline))
                        cursor = end
                    }
                    written += 1
                }
                parsedCount += 1
            }
            if let boundary { lower = boundary.upperBound }
        }
        guard written == changedIDs.count else { throw EditError.unsupported }
        output += source[cursor...]
        if pending < sortedAdditions.count {
            if isWebVTT, output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                output += "WEBVTT" + newline + newline
            } else if !output.isEmpty {
                output += newline + newline
            }
            try appendNewCues(before: .infinity)
        }
        return (output, order)
    }

    private static func replacingLRCText(in source: String, edits: [Int: [String]], timings: [Int: CueTiming],
                                         deletions: Set<Int>, additions: [(timing: CueTiming, lines: [String])],
                                         expected: [SubtitleCue]) throws -> (String, [SubtitleCue]) {
        var rows: [(line: String, newline: String)] = []
        var start = source.startIndex
        for index in source.indices where isFileNewline(source[index]) {
            rows.append((String(source[start..<index]), String(source[index])))
            start = source.index(after: index)
        }
        rows.append((String(source[start...]), ""))
        let tags = rows.map { lrcLine($0.line).tags }
        let offset = rows.compactMap { lrcOffset($0.line) }.last ?? 0
        let times = Set(tags.flatMap { $0.map { $0.time - offset } }.filter(\.isFinite)).sorted()
        var cueByID = Dictionary(uniqueKeysWithValues: expected.map { ($0.id, $0) })
        var byTime: [Double: (lines: [String]?, newTag: String?)] = [:]
        var movedTimes = times
        func lrcTag(at milliseconds: Int) throws -> (label: String, time: Double) {
            let requested = CueTiming.seconds(milliseconds)
            guard let raw = CueTiming.milliseconds(requested + offset), raw >= 0 else {
                throw EditError.timingConflict
            }
            let label = CueTiming.label(raw, lrc: true)
            guard let parsed = lrcTimestamp(label), abs(parsed - offset - requested) < 0.000_000_1 else {
                throw EditError.timingConflict
            }
            return ("[" + label + "]", parsed - offset)
        }
        for id in Set(edits.keys).union(timings.keys).union(deletions) {
            guard times.indices.contains(id), cueByID[id] != nil else { throw EditError.unsupported }
            if deletions.contains(id) {
                byTime[times[id]] = ([], nil)
                continue
            }
            let tag = try timings[id].map { try lrcTag(at: $0.start) }
            if let tag { movedTimes[id] = tag.time }
            byTime[times[id]] = (edits[id], tag?.label)
        }
        var appendedLines: [String] = []
        for addition in additions {
            let tag = try lrcTag(at: addition.timing.start)
            let id = movedTimes.count
            movedTimes.append(tag.time)
            cueByID[id] = SubtitleCue(id: id, start: tag.time, end: .infinity, text: addition.lines.joined(separator: "\n"))
            appendedLines.append(contentsOf: addition.lines.map { tag.label + $0 })
        }
        let remainingIDs = movedTimes.indices.filter { !deletions.contains($0) }
        guard Set(remainingIDs.map { movedTimes[$0] }).count == remainingIDs.count else { throw EditError.timingConflict }
        let sortedIDs = remainingIDs.sorted { movedTimes[$0] < movedTimes[$1] }
        let newCues = sortedIDs.enumerated().compactMap { index, oldID -> SubtitleCue? in
            guard let cue = cueByID[oldID] else { return nil }
            let start = max(0, movedTimes[oldID])
            let end = index + 1 < sortedIDs.count ? movedTimes[sortedIDs[index + 1]] : .infinity
            guard end > start else { return nil }
            return SubtitleCue(id: index, start: start, end: end, text: cue.text)
        }
        let defaultNewline = rows.first { !$0.newline.isEmpty }?.newline ?? "\n"
        var inserted: Set<Double> = []
        var output = ""
        for ((line, newline), rowTags) in zip(rows, tags) {
            var removed = 0
            var cursor = line.startIndex
            var remaining = ""
            var rewritten: [String] = []
            for tag in rowTags {
                let time = tag.time - offset
                guard let edit = byTime[time] else { continue }
                remaining += line[cursor..<tag.range.lowerBound]
                cursor = tag.range.upperBound
                let firstEdit = inserted.insert(time).inserted
                let newTag = edit.newTag ?? String(line[tag.range])
                if let lines = edit.lines {
                    removed += 1
                    if firstEdit {
                        let prefix = String(line[..<rowTags[0].range.lowerBound]) + newTag
                        rewritten.append(contentsOf: lines.map { prefix + $0 })
                    }
                } else {
                    remaining += newTag
                }
            }
            if removed < rowTags.count || rowTags.isEmpty {
                remaining += line[cursor...]
                rewritten.append(remaining)
            }
            if !rewritten.isEmpty {
                output += rewritten.joined(separator: newline.isEmpty ? defaultNewline : newline) + newline
            }
        }
        guard inserted.count == byTime.count else { throw EditError.unsupported }
        if !appendedLines.isEmpty {
            if let last = output.last, !isFileNewline(last) { output += defaultNewline }
            output += appendedLines.joined(separator: defaultNewline) + defaultNewline
        }
        return (output, newCues)
    }

    private static func isFileNewline(_ character: Character) -> Bool {
        character == "\n" || character == "\r" || character == "\r\n"
    }
}

extension SRTDocument {
    private static func validateNewSubtitles(lines: [String], starts: [Int], end: Int) throws {
        guard !lines.isEmpty, lines.count == starts.count, let first = starts.first, first >= 0,
              let last = starts.last, last < end,
              zip(starts, starts.dropFirst()).allSatisfy(<) else { throw EditError.invalidTime }
        for line in lines {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty,
                  !line.contains(where: \.isNewline), !line.contains("\u{FEFF}"), !line.contains("\0") else {
                throw EditError.invalidText
            }
        }
    }

    static func makeSRT(lines: [String], starts: [Int], end: Int) throws -> Data {
        try validateNewSubtitles(lines: lines, starts: starts, end: end)
        let ends = Array(starts.dropFirst()) + [end]
        let blocks = lines.indices.map { index in
            let start = CueTiming.label(starts[index], decimal: ",")
            let end = CueTiming.label(ends[index], decimal: ",")
            return "\(index + 1)\n\(start) --> \(end)\n\(lines[index])\n"
        }
        let data = Data(blocks.joined(separator: "\n").utf8)
        guard try Self(data: data).cues.count == lines.count else { throw EditError.unsupported }
        return data
    }

    static func makeLRC(lines: [String], starts: [Int], end: Int) throws -> Data {
        try validateNewSubtitles(lines: lines, starts: starts, end: end)
        let lyrics = zip(starts, lines).map { time, line in
            "[\(CueTiming.label(time, lrc: true))]\(line)"
        }.joined(separator: "\n")
        let data = Data("\(lyrics)\n[\(CueTiming.label(end, lrc: true))]\n".utf8)
        let cues = try Self(data: data).cues
        guard cues.map(\.text) == lines, cues.last.flatMap({ CueTiming.milliseconds($0.end) }) == end else {
            throw EditError.unsupported
        }
        return data
    }
}
