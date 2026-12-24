import Foundation
import XCTest
@testable import WorkStationKit

/** Хук и агент через настоящий сокет во временной папке. */
final class ApprovalSocketTests: XCTestCase {
    private var socket: URL!
    private let request = ApprovalRequest(id: "r-1", tool: "Bash", detail: "npm test", isComplete: true, project: "app")

    override func setUpWithError() throws {
        // Путь сокета ограничен 104 байтами — короткое имя папки
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ws-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        socket = directory.appendingPathComponent("a.sock")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: socket.deletingLastPathComponent())
    }

    func testIslandDecisionReachesHook() throws {
        let received = Box<ApprovalRequest>()
        let server = Box<ApprovalServer>()
        server.value = try ApprovalServer(socket: socket, onRequest: { [weak server] request in
            received.value = request
            server?.value?.reply(request.id, .allow)
        }, onGone: { _ in })
        defer { server.value?.stop() }

        let decision = askForApproval(request, socket: socket, timeout: 5)

        XCTAssertEqual(decision, .allow)
        XCTAssertEqual(received.value, request)
    }

    func testHookAnswersClaudeCodeWithIslandDecision() throws {
        let server = Box<ApprovalServer>()
        server.value = try ApprovalServer(socket: socket, onRequest: { [weak server] in server?.value?.reply($0.id, .deny) }, onGone: { _ in })
        defer { server.value?.stop() }
        let input = Data(#"{"session_id": "s", "tool_name": "Bash", "tool_input": {"command": "rm -rf build"}}"#.utf8)

        let output = answerPermissionFromIsland(input: input, projectDirectory: "/p", socket: socket, timeout: 5)

        let object = output.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        let decision = (object?["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
        XCTAssertEqual(decision?["behavior"] as? String, "deny")
        // На вопрос с вариантами остров не отвечает — и даже не подключается
        XCTAssertNil(answerPermissionFromIsland(input: Data(#"{"tool_name": "AskUserQuestion", "tool_input": {}}"#.utf8), projectDirectory: nil, socket: socket, timeout: 5))
    }

    func testHookIgnoresAllowWhenPartOfRequestIsHidden() throws {
        let server = Box<ApprovalServer>()
        server.value = try ApprovalServer(socket: socket, onRequest: { [weak server] in server?.value?.reply($0.id, .allow) }, onGone: { _ in })
        defer { server.value?.stop() }
        let input = Data(#"{"tool_name":"Bash","tool_input":{"command":"ls","extra":true}}"#.utf8)
        XCTAssertNil(answerPermissionFromIsland(input: input, projectDirectory: nil, socket: socket, timeout: 5))
    }

    func testSocketIsPrivate() throws {
        let server = try ApprovalServer(socket: socket, onRequest: { _ in }, onGone: { _ in })
        defer { server.stop() }

        let permissions = try FileManager.default.attributesOfItem(atPath: socket.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testNoIslandMeansNoWait() {
        let started = Date()

        XCTAssertNil(askForApproval(request, socket: socket, timeout: 30))
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testHookGivesUpAndIslandForgetsRequest() throws {
        let gone = DispatchSemaphore(value: 0)
        let server = try ApprovalServer(socket: socket, onRequest: { _ in }, onGone: { id in
            if id == "r-1" { gone.signal() }
        })
        defer { server.stop() }
        let started = Date()

        XCTAssertNil(askForApproval(request, socket: socket, timeout: 0.5))
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        XCTAssertEqual(gone.wait(timeout: .now() + 3), .success)
    }

    func testOversizedRequestIsDropped() throws {
        let received = Box<ApprovalRequest>()
        let server = try ApprovalServer(socket: socket, onRequest: { received.value = $0 }, onGone: { _ in })
        defer { server.stop() }

        sendRaw(String(repeating: "x", count: 70 * 1024) + "\n")
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertNil(received.value)
    }

    func testServerRechecksRequestFromHook() throws {
        let received = Box<ApprovalRequest>()
        let server = try ApprovalServer(socket: socket, onRequest: { received.value = $0 }, onGone: { _ in })
        defer { server.stop() }
        let forged = ApprovalRequest(id: "r-2", tool: "Bash", detail: "echo a\u{200B}b", isComplete: true, project: "app")

        _ = askForApproval(forged, socket: socket, timeout: 0.3)

        XCTAssertEqual(received.value?.isComplete, false)
    }

    func testStoppingDuringRequestDoesNotCrash() throws {
        var server: ApprovalServer? = try ApprovalServer(socket: socket, onRequest: { _ in }, onGone: { _ in })
        let fd = quietSocket()
        defer { close(fd) }
        XCTAssertTrue(connectUnixSocket(fd, path: socket.path))

        // Запрос ещё читается, а настройку уже выключили
        server?.stop()
        server = nil
        _ = "{}\n".withCString { write(fd, $0, strlen($0)) }
        Thread.sleep(forTimeInterval: 0.3)
    }

    func testDeliveryIsReportedOnlyWhenHookStillWaits() throws {
        let delivered = DispatchSemaphore(value: 0)
        let lost = Box<Bool>()
        let server = Box<ApprovalServer>()
        server.value = try ApprovalServer(socket: socket, onRequest: { [weak server] request in
            server?.value?.reply(request.id, .allow) { if $0 { delivered.signal() } }
        }, onGone: { _ in })
        defer { server.value?.stop() }

        _ = askForApproval(request, socket: socket, timeout: 5)
        server.value?.reply("nobody", .allow) { lost.value = $0 }
        Thread.sleep(forTimeInterval: 0.2)

        XCTAssertEqual(delivered.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(lost.value, false)
    }

    func testBrokenRequestIsDropped() throws {
        let received = Box<ApprovalRequest>()
        let server = try ApprovalServer(socket: socket, onRequest: { received.value = $0 }, onGone: { _ in })
        defer { server.stop() }

        sendRaw("not json\n")
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertNil(received.value)
    }

    func testStaleSocketFileIsReplacedButOtherFilesAreNot() throws {
        let first = try ApprovalServer(socket: socket, onRequest: { _ in }, onGone: { _ in })
        first.stop()
        try Data().write(to: socket)

        XCTAssertThrowsErrorShim { _ = try ApprovalServer(socket: socket, onRequest: { _ in }, onGone: { _ in }) }
    }

    private func sendRaw(_ text: String) {
        let fd = quietSocket()
        defer { close(fd) }
        guard connectUnixSocket(fd, path: socket.path) else { return }
        _ = text.withCString { write(fd, $0, strlen($0)) }
    }

    /** Сокет, запись в который после закрытия сервером — ошибка, а не SIGPIPE для всего процесса тестов. */
    private func quietSocket() -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    private func XCTAssertThrowsErrorShim(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) {
        do {
            try body()
            XCTAssertTrue(false, "ожидалась ошибка", file: file, line: line)
        } catch {}
    }
}

/** Значение, которое пишет колбэк сервера из другого потока. */
final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    var value: Value? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
