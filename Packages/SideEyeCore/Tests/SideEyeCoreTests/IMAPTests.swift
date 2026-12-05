import Foundation
import Testing
@testable import SideEyeCore

private func bytes(_ s: String) -> [UInt8] { Array(s.utf8) }

@Suite("IMAP protocol")
struct IMAPProtocolTests {

    @Test func framesSimpleLine() throws {
        #expect(try IMAP.completeResponseLength(in: bytes("* 3 EXISTS\r\nA1 OK")) == 12)
        #expect(try IMAP.completeResponseLength(in: bytes("* 3 EXI")) == nil)
    }

    @Test func framesLiteralAcrossLines() throws {
        let body = "Subject: hi\r\n\r\nhello\r\n"
        let response = "* 1 FETCH (UID 7 BODY[] {\(body.utf8.count)}\r\n\(body))\r\n"
        #expect(try IMAP.completeResponseLength(in: bytes(response + "A1 OK")) == response.utf8.count)
        // Literal not fully received yet.
        #expect(try IMAP.completeResponseLength(in: bytes(String(response.prefix(30)))) == nil)
    }

    @Test func rejectsHugeLiteral() {
        #expect(throws: IMAP.ProtocolError.self) {
            _ = try IMAP.completeResponseLength(in: bytes("* 1 FETCH (BODY[] {999999999}\r\n"))
        }
    }

    @Test func parsesFetch() throws {
        let body = "From: a@b.com\r\nSubject: Test\r\n\r\nBody with ) and ( and \"quotes\"\r\n"
        let response = "* 12 FETCH (UID 345 FLAGS (\\Seen \\Flagged) BODY[]<0> {\(body.utf8.count)}\r\n\(body))\r\n"
        let parsed = try IMAP.parseResponse(bytes(response))
        guard case .fetch(let seq, let attrs) = parsed else { Issue.record("not a fetch: \(parsed)"); return }
        #expect(seq == 12)
        #expect(attrs.uid == 345)
        #expect(attrs.flags == ["\\Seen", "\\Flagged"])
        #expect(attrs.body == Data(body.utf8))
    }

    @Test func parsesFetchWithAttributesAfterBody() throws {
        let response = "* 1 FETCH (BODY[] {2}\r\nhi UID 9 FLAGS ())\r\n"
        guard case .fetch(_, let attrs) = try IMAP.parseResponse(bytes(response)) else { Issue.record("not a fetch"); return }
        #expect(attrs.uid == 9)
        #expect(attrs.flags.isEmpty)
        #expect(attrs.body == Data("hi".utf8))
    }

    @Test func parsesStatusLines() throws {
        #expect(try IMAP.parseResponse(bytes("A7 NO [AUTHENTICATIONFAILED] Invalid credentials\r\n"))
                == .tagged(tag: "A7", status: .no, text: "[AUTHENTICATIONFAILED] Invalid credentials"))
        #expect(try IMAP.parseResponse(bytes("* 42 EXISTS\r\n")) == .exists(42))
        #expect(try IMAP.parseResponse(bytes("* OK [UIDVALIDITY 3] ok\r\n")) == .untaggedStatus(.ok, text: "[UIDVALIDITY 3] ok"))
        #expect(try IMAP.parseResponse(bytes("+ go ahead\r\n")) == .continuation("go ahead"))
    }

    @Test func malformedInputThrowsInsteadOfCrashing() {
        for junk in ["", "\r\n", "* 1 FETCH (UID\r\n", "* 1 FETCH (BODY[] {50}\r\nshort)\r\n", "* 1 FETCH ((((\r\n"] {
            #expect(throws: (any Error).self) { _ = try IMAP.parseResponse(bytes(junk)) }
        }
    }

    @Test func quotesSafely() {
        #expect(IMAP.quoted(#"pa"ss\word"#) == #""pa\"ss\\word""#)
        #expect(IMAP.quoted("bad\r\nA2 DELETE INBOX") == nil)
    }

    @Test func outlookPresetIsPersonalOnly() {
        #expect(MailProviderPreset.outlook.displayName == "Outlook.com / Hotmail")
        #expect(MailProviderPreset.outlook.id == "outlook")
        #expect(MailProviderPreset.outlook.auth == .oauth2)
    }

    @Test func authenticateCommandIsSingleLineSASLIR() {
        let cmd = IMAP.authenticateXOAUTH2Command(user: "me@hotmail.com", accessToken: "tok")
        #expect(cmd == "AUTHENTICATE XOAUTH2 " + IMAPCredential.xoauth2(user: "me@hotmail.com", accessToken: "tok"))
        #expect(!cmd.contains("\r") && !cmd.contains("\n"))
    }
}

@Suite("Scan policy")
struct ScanPolicyTests {
    private func item(receivedAt: Date?) -> MailboxItem {
        MailboxItem(uid: 1, message: MessageParser.parse(Data("Subject: hi\r\n\r\nbody".utf8), fallbackID: "x"),
                    isRead: false, isFlagged: false, receivedAt: receivedAt)
    }

    @Test func inboxLimitIs365() {
        #expect(ScanPolicy.inboxLimit == 365)
        #expect(ScanPolicy.inboxLimit(for: .gmail) == 365)
        #expect(ScanPolicy.inboxLimit(for: nil) == 365)
    }

    @Test func outlookLoadsNewest100() {
        #expect(ScanPolicy.inboxLimit(for: .outlook) == 100)
    }

    @Test func deepScansMailReceivedInThePastWeek() {
        let now = Date(timeIntervalSince1970: 10_000_000)
        #expect(ScanPolicy.wantsDeepScan(item(receivedAt: now.addingTimeInterval(-6 * 86_400)), now: now))
        #expect(!ScanPolicy.wantsDeepScan(item(receivedAt: now.addingTimeInterval(-8 * 86_400)), now: now))
    }

    @Test func unknownReceiveTimeIsDeepScanned() {   // never let missing data skip the check
        #expect(ScanPolicy.wantsDeepScan(item(receivedAt: nil), now: .now))
    }

    @Test func parsesInternalDate() {
        #expect(IMAP.parseInternalDate("17-Jul-1996 02:44:25 -0700") == Date(timeIntervalSince1970: 837_596_665))
        #expect(IMAP.parseInternalDate(" 3-Dec-2026 01:02:03 +0000") == Date(timeIntervalSince1970: 1_796_259_723))
        #expect(IMAP.parseInternalDate("not a date") == nil)
    }

    @Test func fetchReadsInternalDate() throws {
        let response = Array("* 1 FETCH (UID 7 INTERNALDATE \"17-Jul-1996 02:44:25 -0700\" FLAGS (\\Seen))\r\n".utf8)
        guard case .fetch(_, let attrs) = try IMAP.parseResponse(response) else { Issue.record("not a fetch"); return }
        #expect(attrs.receivedAt == Date(timeIntervalSince1970: 837_596_665))
    }
}
