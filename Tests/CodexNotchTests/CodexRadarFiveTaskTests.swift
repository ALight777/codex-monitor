import CryptoKit
import Foundation
import Testing
@testable import CodexNotch

// Four representative configurations from the Dec 14 round, without artwork or judge prose.
private struct FiveTaskFixture {
    var html: String
    var final: String
    var parent: String

    init() throws {
        html = String(decoding: try officialFourTaskFixture("radar-five-home-20261214", extension: "html"), as: UTF8.self)
        final = String(decoding: try officialFourTaskFixture("radar-five-final-20261214"), as: UTF8.self)
        parent = String(decoding: try officialFourTaskFixture("radar-five-parent-20261214"), as: UTF8.self)
    }

    mutating func updateFinal(_ updated: String) {
        func hash(_ text: String) -> String {
            SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        html = html.replacingOccurrences(of: hash(final), with: hash(updated))
        final = updated
    }

    func assemble() throws -> CodexRadarFiveTaskDocument {
        let manifest = try #require(try CodexRadarFiveTaskDocument.Manifest.extract(from: html))
        return try CodexRadarFiveTaskDocument.assemble(homepage: html, manifest: manifest,
                                                       final: Data(final.utf8), details: Data(parent.utf8))
    }
}

@Test func radarFiveTaskMatchesPublishedScoresMetricsAndOrder() throws {
    let document = try FiveTaskFixture().assemble()
    let snapshots = try document.snapshots(fetchedAt: Date())
    #expect(snapshots.count == 6)
    #expect(snapshots.values.allSatisfy { $0.state == .ready && $0.dataSource == .publicFiveTask && $0.models.count == 4 })
    let total = try #require(snapshots[.total])
    #expect(total.monitoredAt == CodexRadarDateParser.parse("2026-12-14T15:56:12.842869+00:00"))
    #expect(total.models.map(\.scoreText) == ["140.10", "131.99", "52.56", "57.00"])
    #expect(total.models.first?.label == "GPT-6.3 Astra persistent")
    #expect(total.models.first?.costUSD == 23.2061364)
    #expect(total.models.first?.wallTime == "耗时 120.23 分钟")
    #expect(snapshots[.combined]?.models.first?.score == 62.5)
    #expect(snapshots[.combined]?.models.first?.status == "言语证据")
    #expect(snapshots[.pelican]?.models.first?.status == "运动证据")
    #expect(snapshots[.pompeii]?.models[1].score == 86.95652173913044)
    #expect(snapshots[.candy]?.models.last?.scoreIsCorrect == false)
    #expect(snapshots[.nailong]?.models.map(\.score) == [99, 93, 0, 39])
    #expect(snapshots[.nailong]?.models.first?.wallTime == "耗时 41.15 分钟")
    #expect(snapshots[.nailong]?.models.first?.costUSD == 8.3842252)
}

@Test func radarFiveTaskRejectsMixedRoundsChangedRulesAndMismatchedGrades() throws {
    let fixture = try FiveTaskFixture()
    for (old, new) in [("140.10", "140.11"), ("\"nailong\": 90", "\"nailong\": 89"),
                       ("codex-five-nailong-20261214", "different-round"), ("codex-five-task-trend", "changed")] {
        var changed = fixture
        changed.html = fixture.html.replacingOccurrences(of: old, with: new)
        #expect(throws: (any Error).self) { try changed.assemble() }
    }
    for (old, new) in [("codex-four-repeat-oauth-20261214", "different-parent"), ("\"score\": 62.5", "\"score\": 62"),
                       ("combined-speech-evidence-20261212", "pelican-motion-evidence-20261212-r2")] {
        var changed = fixture
        changed.parent = fixture.parent.replacingOccurrences(of: old, with: new)
        #expect(throws: (any Error).self) { try changed.assemble() }
    }
    var damaged = fixture
    damaged.final += " "
    #expect(throws: CodexRadarClientError.self) { try damaged.assemble() }
    for (old, new) in [("\"nailong\": 99", "\"nailong\": null"), ("\"nailong\": 99", "\"nailong\": 98"),
                       ("\"score150\": 140.1", "\"score150\": 140.101"), ("persistent", "low")] {
        var changed = fixture
        changed.updateFinal(fixture.final.replacingOccurrences(of: old, with: new))
        #expect(throws: (any Error).self) { try changed.assemble() }
    }
}

@Test func radarFiveTaskKeepsMissingResultsAndUnverifiedMetricsUnknown() throws {
    var fixture = try FiveTaskFixture()
    fixture.updateFinal(fixture.final.replacingOccurrences(of: "\"nailong\": 99", with: "\"nailong\": null")
        .replacingOccurrences(of: "\"score150\": 140.1", with: "\"score150\": null")
        .replacingOccurrences(of: "8.3842252", with: "null")
        .replacingOccurrences(of: "7213.757660549134", with: "1"))
    fixture.html = fixture.html.replacingOccurrences(of: "140.10", with: "--")
    let snapshots = try fixture.assemble().snapshots(fetchedAt: Date())
    #expect(snapshots[.total]?.state == .stale)
    #expect(snapshots[.total]?.models.first?.costUSD == nil)
    #expect(snapshots[.total]?.models.first?.wallTime == nil)
    #expect(snapshots[.nailong]?.models.first?.status == "待测")
    #expect(snapshots[.combined]?.state == .ready)
}

@Test func radarFiveTaskDiscoversDatedFilesAndRestrictsPublicRequests() async throws {
    let fixture = try FiveTaskFixture()
    let filename = "codex-nailong-20261215-final.json"
    let url = CodexRadarClient.newsURL.appendingPathComponent("data/" + filename)
    #expect(CodexRadarClient.isAllowed(url, authorized: false))
    #expect(!CodexRadarClient.isAllowed(url, authorized: true))
    for path in [filename + "?foo=bar", filename + "#a", "codex-nailong-latest.json", "codex-nailong-20261215-draft.json"] {
        #expect(!CodexRadarClient.isAllowed(URL(string: "https://codexradar.com/data/" + path)!, authorized: false))
    }
    let client = CodexRadarClient { request in
        let data: String
        switch request.url {
        case CodexRadarClient.newsURL: data = fixture.html.replacingOccurrences(of: "20261214-final.json", with: "20261215-final.json")
        case CodexRadarClient.fourTaskURL: data = fixture.parent
        case url: data = fixture.final
        default: throw URLError(.badURL)
        }
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        return (Data(data.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    let result = await client.fetchPublicData()
    let restored = try CodexRadarPublicDocument.snapshots(data: result.scores.get(), fetchedAt: Date())
    #expect(restored[.total]?.models.first?.scoreText == "140.10")
    let item = try #require(CodexRadarNewsParser.decode(result.homepage.get(), fetchedAt: Date()).items.first)
    #expect(item.title == "如何打开持续模式")
    #expect(item.summary?.contains("可用推理级别") == true)
    #expect(item.url.absoluteString == "https://codexradar.com/#recent-notice-codex-persistent-mode-20261212")
    let changed = fixture.html.replacingOccurrences(of: "home-recent-entry-title", with: "changed")
    #expect(throws: (any Error).self) { try CodexRadarNewsParser.decode(Data(changed.utf8), fetchedAt: Date()) }
}
