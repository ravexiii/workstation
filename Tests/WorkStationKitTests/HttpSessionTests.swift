import XCTest
@testable import WorkStationKit

final class HttpSessionTests: XCTestCase {
    private final class Probe {
        weak var task: URLSessionTask?
    }

    func testRejectedResponsesReleaseTasksWhileSessionStaysOpen() async throws {
        let session = URLSession.stubbed()
        defer {
            session.invalidateAndCancel()
            StubUrlProtocol.handler = nil
            StubUrlProtocol.headers = nil
        }
        let probes = (0..<20).map { _ in Probe() }
        for (index, probe) in probes.enumerated() {
            let status = [403, 407, 200][index % 3]
            StubUrlProtocol.headers = ["Content-Length": "20000"]
            StubUrlProtocol.handler = { _ in (status, Data(repeating: 1, count: 20000)) }
            try await checkResponse(session, probe: probe, status: status)
        }
        // URLSession завершает отмену асинхронно.
        for _ in 0..<100 {
            if probes.allSatisfy({ $0.task == nil }) { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("После отклонения ответа остались сетевые задачи: \(probes.filter { $0.task != nil }.count)")
    }

    private func checkResponse(_ session: URLSession, probe: Probe, status: Int) async throws {
        let request = URLRequest(url: URL(string: "https://jira.example/")!)
        let (bytes, response) = try await session.bytes(for: request, delegate: SameServerRedirects.shared)
        probe.task = bytes.task
        do {
            try await requireSuccess(response, bytes: bytes, unexpected: JiraError.unexpectedResponse, httpError: jiraHttpError)
            XCTAssertEqual(status, 200)
            let data = try await readBody(bytes, maxBytes: 100)
            XCTAssertNil(data)
        } catch JiraError.forbidden {
            XCTAssertEqual(status, 403)
        } catch JiraError.http(407) {
            XCTAssertEqual(status, 407)
        }
    }
}
