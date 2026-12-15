import Foundation

// Keep each published scoring contract separate; a retained three-task file is not a four-task fallback.
enum CodexRadarPublicDocument: Codable {
    case four(CodexRadarFourTaskDocument)
    case five(CodexRadarFiveTaskDocument)

    static func snapshots(data: Data, fetchedAt: Date) throws -> [CodexRadarTask: CodexRadarSnapshot] {
        if let document = try? JSONDecoder().decode(Self.self, from: data) {
            switch document {
            case .five(let document): return try document.snapshots(fetchedAt: fetchedAt)
            case .four(let document): return try document.snapshots(fetchedAt: fetchedAt)
            }
        }
        return try CodexRadarThreeTaskDocument.decode(data).snapshots(fetchedAt: fetchedAt)
    }
}

struct CodexRadarFourTaskDocument: Codable, Sendable {
    let payload: Payload
    let totals: [CodexRadarThreeTaskDocument.Total]
    static let components: [CodexRadarTask] = [.combined, .pompeii, .pelican, .candy]

    struct Payload: Codable, Sendable {
        let schema: String
        let `protocol`: String
        let roundId: String
        let verifiedAt: String
        let scoreSnapshotAt: String?
        let expected: Int
        let graded: Int
        let configurations: Int
        let models: [String]
        let modelEfforts: [String: [String]]
        let modelNames: [String: String]
        let efforts: [String]
        let taskWeights: [String: Double]
        let scoreMax: Double
        let rows: [Row]
    }

    struct Row: Codable, Sendable {
        let model: String
        let effort: String
        let combined: Result?
        let pompeii: Result?
        let pelican: Result?
        let candy: Result?
        var id: String { "\(model)|\(effort)" }

        func result(for task: CodexRadarTask) -> Result? {
            switch task {
            case .total, .nailong: nil
            case .combined: combined
            case .pompeii: pompeii
            case .pelican: pelican
            case .candy: candy
            }
        }
    }

    struct Result: Codable, Sendable {
        let selector: String
        let executionId: String?
        let score100: Double?
        let score: Double?
        let correct: Bool?
        let rubric: String?
        let completionCap: Double?
        let costUsd: Double?
        let costKind: String?
        let modelElapsedSeconds: Double?
        let modelStartedAt: String?
        let modelCompletedAt: String?

        func grade(for task: CodexRadarTask) -> Double? {
            switch task {
            case .total, .nailong: nil
            case .combined, .pelican: score
            case .pompeii: score100
            case .candy: correct.map { $0 ? 100 : 0 }
            }
        }

        func rubricLabel(for task: CodexRadarTask) -> String? {
            switch (task, rubric) {
            case (.combined, "pelican-candy-static-standalone-v1-20261027"),
                 (.pelican, "pelican-animation-standalone-v1-20261027"): "独立v1"
            case (.combined, "pelican-candy-static-standalone-v2-aircraft-wing-20261119"): "机翼v2"
            case (.pelican, "pelican-animation-standalone-v2-visible-evidence-20261027"): "可见v2"
            case (.combined, "combined-speech-evidence-20261212"): "言语证据"
            case (.pelican, "pelican-motion-evidence-20261212-r2"): "运动证据"
            default: nil
            }
        }

        var cost: Double? { costKind == "api_equivalent_estimate" ? costUsd : nil }

        // Four-task data has no time_scope field. Verify the stated native duration against its timestamps.
        var duration: Double? {
            guard let seconds = modelElapsedSeconds,
                  let start = modelStartedAt.flatMap(CodexRadarDateParser.parse),
                  let end = modelCompletedAt.flatMap(CodexRadarDateParser.parse),
                  end >= start, abs(end.timeIntervalSince(start) - seconds) <= 0.1 else { return nil }
            return seconds
        }

        func validate(for task: CodexRadarTask) throws {
            let selectors: [CodexRadarTask: String] = [
                .combined: "visual-reasoning:pelican-candy-svg-20261027",
                .pompeii: "pompeii:pompeii-adjacency-rp-040",
                .pelican: "visual:pelican-bicycle",
                .candy: "local-reasoning:candy-cross-shape"
            ]
            guard selector == selectors[task],
                  [score100, score, completionCap].compactMap({ $0 }).allSatisfy({ $0.isFinite && (0...100).contains($0) }),
                  [costUsd, modelElapsedSeconds].compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 >= 0 }),
                  grade(for: task) == nil || executionId?.isEmpty == false else {
                throw CodexRadarClientError.invalidResponse
            }
            if let score = grade(for: task), task == .combined || task == .pelican {
                guard rubricLabel(for: task) != nil else { throw CodexRadarClientError.unsupportedFormat }
                if let completionCap, score > completionCap { throw CodexRadarClientError.invalidResponse }
            }
        }
    }

    static func assemble(homepage: Data, source: Data) throws -> Self {
        guard homepage.count <= 8_000_000, source.count <= 8_000_000,
              let html = String(data: homepage, encoding: .utf8) else { throw CodexRadarClientError.invalidResponse }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let payload = try decoder.decode(Payload.self, from: source)
        let document = Self(payload: payload, totals: try publishedTotals(in: html))
        _ = try document.snapshots(fetchedAt: Date())
        return document
    }

    static func publishedTotals(in html: String) throws -> [CodexRadarThreeTaskDocument.Total] {
        let pattern = #"(?is)<(?:div|section)\b[^>]*\bdata-cir-panel\s*=\s*["']total["'][^>]*>(.*?)</table\s*>"#
        let regex = try NSRegularExpression(pattern: pattern)
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        guard matches.count == 1, let range = Range(matches[0].range(at: 1), in: html) else {
            throw CodexRadarClientError.unsupportedFormat
        }
        return try CodexRadarThreeTaskDocument.publishedTotals(in: String(html[range]))
    }

    func encode() throws -> Data { try JSONEncoder().encode(CodexRadarPublicDocument.four(self)) }

    func snapshots(fetchedAt: Date) throws -> [CodexRadarTask: CodexRadarSnapshot] {
        let (rows, updatedAt) = try payload.validatedRows(for: totals)
        var snapshots: [CodexRadarTask: CodexRadarSnapshot] = [:]
        for task in [.total] + Self.components {
            let cards = try totals.map { total -> CodexRadarModelScore in
                let row = rows[total.id]!
                let label = payload.label(for: row)
                if task != .total { return row.card(for: task, label: label) }
                if let score = total.score {
                    let parts = Self.components.compactMap { part -> Double? in
                        row.result(for: part)?.grade(for: part).map { $0 * payload.taskWeights[part.rawValue]! / 100 }
                    }
                    guard parts.count == 4, score.isFinite, (0...150).contains(score),
                          abs(score - parts.reduce(0, +)) <= 0.0051 else { throw CodexRadarClientError.inconsistentSources }
                }
                return row.totalCard(score: total.score, label: label, metrics: row.metrics)
            }
            snapshots[task] = .taskScores(task, cards: cards, source: .publicFourTask, updatedAt: updatedAt, fetchedAt: fetchedAt)
        }
        return snapshots
    }
}

extension CodexRadarFourTaskDocument.Payload {
    func label(for row: CodexRadarFourTaskDocument.Row) -> String {
        "\(modelNames[row.model] ?? row.model) \(row.effort)"
    }

    func validatedRows(for totals: [CodexRadarThreeTaskDocument.Total]) throws -> ([String: CodexRadarFourTaskDocument.Row], Date) {
        guard schema == "codex-four-task-results/1", self.protocol == "codex-four-weighted-150-v2",
              scoreMax == 150,
              taskWeights == ["combined": 60, "pompeii": 45, "pelican": 22.5, "candy": 22.5] else {
            throw CodexRadarClientError.unsupportedFormat
        }
        let supportedIDs = modelEfforts.flatMap { model, efforts in efforts.map { "\(model)|\($0)" } }
        guard !roundId.isEmpty, (1...1000).contains(configurations),
              rows.count == configurations, expected == configurations * 4,
              (0...expected).contains(graded),
              Set(models).count == models.count, !models.isEmpty,
              Set(modelEfforts.keys) == Set(models),
              !efforts.isEmpty, Set(efforts).count == efforts.count,
              modelEfforts.values.allSatisfy({ !$0.isEmpty && Set($0).isSubset(of: Set(efforts)) }),
              Set(supportedIDs).count == supportedIDs.count,
              Set(rows.map(\.id)) == Set(supportedIDs), Set(rows.map(\.id)).count == rows.count,
              Set(totals.map(\.id)) == Set(supportedIDs), totals.count == rows.count,
              let verifiedAt = CodexRadarDateParser.parse(verifiedAt),
              let updatedAt = scoreSnapshotAt.map(CodexRadarDateParser.parse) ?? verifiedAt else {
            throw CodexRadarClientError.invalidResponse
        }
        var gradeCount = 0
        for row in rows {
            for task in CodexRadarFourTaskDocument.components {
                if let result = row.result(for: task) {
                    try result.validate(for: task)
                    if result.grade(for: task) != nil { gradeCount += 1 }
                }
            }
        }
        guard gradeCount == graded else { throw CodexRadarClientError.invalidResponse }
        return (Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) }), updatedAt)
    }
}

struct CodexRadarTaskMetrics: Codable, Sendable {
    let costUsd: Double?
    let elapsedSeconds: Double?

    var wallTime: String? {
        elapsedSeconds.map { String(format: "耗时 %.2f 分钟", $0 / 60) }
    }
}

extension CodexRadarFourTaskDocument.Row {
    func card(for task: CodexRadarTask, label: String) -> CodexRadarModelScore {
        let result = result(for: task)
        let grade = result?.grade(for: task)
        let correct = task == .candy ? result?.correct : nil
        return CodexRadarModelScore(id: id, label: label, score: task == .candy ? nil : grade,
            status: grade == nil ? "待测" : result?.rubricLabel(for: task), passed: nil, tasks: nil,
            costUSD: result?.cost, wallTime: result?.duration.map { String(format: "耗时 %.2f 分钟", $0 / 60) },
            sampleLabel: task == .candy ? nil : "/100", scoreText: correct.map { $0 ? "正确" : "错误" },
            scoreIsCorrect: correct, costIsEstimate: true)
    }

    var metrics: CodexRadarTaskMetrics {
        let results = CodexRadarFourTaskDocument.components.compactMap { result(for: $0) }
        let costs = results.compactMap(\.cost)
        let durations = results.compactMap(\.duration)
        return CodexRadarTaskMetrics(costUsd: costs.count == 4 ? costs.reduce(0, +) : nil,
                                     elapsedSeconds: durations.count == 4 ? durations.reduce(0, +) : nil)
    }

    func totalCard(score: Double?, label: String, metrics: CodexRadarTaskMetrics) -> CodexRadarModelScore {
        CodexRadarModelScore(id: id, label: label, score: score, status: score == nil ? "待测" : nil,
            passed: nil, tasks: nil, costUSD: metrics.costUsd, wallTime: metrics.wallTime,
            sampleLabel: "/150", scoreText: score.map { String(format: "%.2f", $0) }, costIsEstimate: true)
    }
}

extension CodexRadarSnapshot {
    static func taskScores(_ task: CodexRadarTask, cards: [CodexRadarModelScore], source: CodexRadarDataSource,
                           updatedAt: Date, fetchedAt: Date) -> Self {
        let completed = cards.filter { $0.score != nil || $0.scoreIsCorrect != nil }.count
        var snapshot = Self.loading
        snapshot.state = completed == cards.count ? .ready : .stale
        snapshot.models = cards
        snapshot.monitoredAt = updatedAt
        snapshot.fetchedAt = fetchedAt
        snapshot.status = "\(task.title) · \(completed)/\(cards.count) 档"
        snapshot.dataSource = source
        snapshot.siteURL = URL(string: "https://codexradar.com/#iq")!
        snapshot.message = completed == cards.count ? nil : "官网\(task.title)已公布 \(completed)/\(cards.count) 档，缺项保持未知，5分钟后重试"
        return snapshot
    }
}
