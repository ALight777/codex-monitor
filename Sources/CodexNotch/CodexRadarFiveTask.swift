import CryptoKit
import Foundation

// The five-task leaderboard links a dated final result to a rolling four-task detail file.
// Keep the two together so a refresh or a cache restore cannot mix different rounds.
struct CodexRadarFiveTaskDocument: Codable, Sendable {
    let manifest: Manifest
    let results: Results
    let parent: CodexRadarFourTaskDocument.Payload
    let totals: [CodexRadarThreeTaskDocument.Total]

    struct Manifest: Codable, Sendable {
        struct Source: Codable, Sendable {
            let url: String
            let sha256: String
        }

        let roundId: String
        let `protocol`: String
        let weights: [String: Double]
        let source: Source

        static func extract(from html: String) throws -> Self? {
            let pattern = #"(?is)<script\b(?=[^>]*\stype\s*=\s*["']application/json["'])(?=[^>]*\sid\s*=\s*["']codex-five-task-trend["'])[^>]*>(.*?)</script\s*>"#
            let regex = try NSRegularExpression(pattern: pattern)
            let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
            if matches.isEmpty {
                guard !html.contains("codex-five-task-trend"), !html.contains("data-nailong-payload"),
                      !html.contains("/data/codex-nailong-") else { throw CodexRadarClientError.unsupportedFormat }
                return nil
            }
            guard matches.count == 1, let range = Range(matches[0].range(at: 1), in: html) else {
                throw CodexRadarClientError.unsupportedFormat
            }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let manifest = try decoder.decode(Self.self, from: Data(html[range].utf8))
            try manifest.validate()
            return manifest
        }

        func validate() throws {
            guard self.protocol == "five-nailong-weighted-150-20261212",
                  weights == ["nailong": 90, "combined": 24, "pompeii": 18, "pelican": 9, "candy": 9],
                  !roundId.isEmpty else { throw CodexRadarClientError.unsupportedFormat }
        }
    }

    struct Results: Codable, Sendable {
        let schema: Int
        let roundId: String
        let parent: String
        let verifiedAt: String
        let rows: [Row]
    }

    struct Row: Codable, Sendable {
        let model: String
        let effort: String
        let grades: [String: Double?]
        let score150: Double?
        let metrics: CodexRadarTaskMetrics?
        let totalMetrics: CodexRadarTaskMetrics?

        var id: String { "\(model)|\(effort)" }
        var nailong: Double? { grades["nailong"] ?? nil }

        func validate(parent: CodexRadarFourTaskDocument.Row, published: Double?, weights: [String: Double]) throws {
            guard Set(grades.keys).isSubset(of: Set(weights.keys)),
                  nailong.map({ (0...100).contains($0) }) ?? true,
                  [metrics?.costUsd, metrics?.elapsedSeconds, totalMetrics?.costUsd, totalMetrics?.elapsedSeconds]
                    .compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw CodexRadarClientError.invalidResponse
            }
            var weighted = (nailong ?? 0) * weights["nailong"]! / 100
            var complete = nailong != nil
            for task in CodexRadarFourTaskDocument.components {
                // Pompeii and Candy are fractions in the final file, percentages in the parent.
                let scale: Double = task == .pompeii || task == .candy ? 100 : 1
                let grade = (grades[task.rawValue] ?? nil).map { $0 * scale }
                let original = parent.result(for: task)?.grade(for: task)
                guard let grade, let original else {
                    guard grade == nil && original == nil else { throw CodexRadarClientError.inconsistentSources }
                    complete = false
                    continue
                }
                guard abs(grade - original) <= 0.000001 else { throw CodexRadarClientError.inconsistentSources }
                weighted += grade * weights[task.rawValue]! / 100
            }
            if let score150, let published {
                guard complete, (0...150).contains(score150), (0...150).contains(published),
                      abs(score150 - weighted) <= 0.000001, abs(published - score150) <= 0.0051 else {
                    throw CodexRadarClientError.inconsistentSources
                }
            } else if score150 != nil || published != nil {
                throw CodexRadarClientError.inconsistentSources
            }
        }

        func checkedMetrics(addingTo base: CodexRadarTaskMetrics) -> CodexRadarTaskMetrics {
            func checked(_ total: Double?, _ firstFour: Double?, _ fifth: Double?, tolerance: Double) -> Double? {
                guard let total, let firstFour, let fifth, abs(total - firstFour - fifth) <= tolerance else { return nil }
                return total
            }
            return CodexRadarTaskMetrics(
                costUsd: checked(totalMetrics?.costUsd, base.costUsd, metrics?.costUsd, tolerance: 0.000001),
                elapsedSeconds: checked(totalMetrics?.elapsedSeconds, base.elapsedSeconds, metrics?.elapsedSeconds, tolerance: 0.1)
            )
        }
    }

    static func assemble(homepage: String, manifest: Manifest, final: Data, details: Data) throws -> Self {
        guard final.count <= 8_000_000, details.count <= 8_000_000 else { throw CodexRadarClientError.invalidResponse }
        let hash = SHA256.hash(data: final).map { String(format: "%02x", $0) }.joined()
        guard hash == manifest.source.sha256 else { throw CodexRadarClientError.inconsistentSources }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let document = Self(manifest: manifest, results: try decoder.decode(Results.self, from: final),
                            parent: try decoder.decode(CodexRadarFourTaskDocument.Payload.self, from: details),
                            totals: try CodexRadarFourTaskDocument.publishedTotals(in: homepage))
        _ = try document.snapshots(fetchedAt: Date())
        return document
    }

    func snapshots(fetchedAt: Date) throws -> [CodexRadarTask: CodexRadarSnapshot] {
        try manifest.validate()
        guard results.schema == 1, let updatedAt = CodexRadarDateParser.parse(results.verifiedAt) else {
            throw CodexRadarClientError.invalidResponse
        }
        let (parents, _) = try parent.validatedRows(for: totals)
        guard results.roundId == manifest.roundId, results.parent == parent.roundId,
              results.rows.count == parents.count, Set(results.rows.map(\.id)) == Set(parents.keys) else {
            throw CodexRadarClientError.inconsistentSources
        }
        let rows = Dictionary(uniqueKeysWithValues: results.rows.map { ($0.id, $0) })
        var cards: [CodexRadarTask: [CodexRadarModelScore]] = [:]
        for total in totals {
            let row = rows[total.id]!
            let original = parents[total.id]!
            try row.validate(parent: original, published: total.score, weights: manifest.weights)
            let label = parent.label(for: original)
            let metrics = row.checkedMetrics(addingTo: original.metrics)
            cards[.total, default: []].append(original.totalCard(score: total.score, label: label, metrics: metrics))
            for task in CodexRadarFourTaskDocument.components {
                cards[task, default: []].append(original.card(for: task, label: label))
            }
            cards[.nailong, default: []].append(CodexRadarModelScore(
                id: row.id, label: label, score: row.nailong, status: row.nailong == nil ? "待测" : nil,
                passed: nil, tasks: nil, costUSD: row.metrics?.costUsd, wallTime: row.metrics?.wallTime,
                sampleLabel: "/100", costIsEstimate: true
            ))
        }
        var snapshots: [CodexRadarTask: CodexRadarSnapshot] = [:]
        for (task, models) in cards {
            snapshots[task] = .taskScores(task, cards: models, source: .publicFiveTask, updatedAt: updatedAt, fetchedAt: fetchedAt)
        }
        return snapshots
    }
}
