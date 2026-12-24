import XCTest
@testable import ProductiumCore

final class BoardNotesTests: XCTestCase {
    func testANoteReadsAsANoteNotAnAnswer() {
        let now = Fx.mon(12)
        let note = OutboxItem(text: "bio quiz thursday", at: now, source: .app, context: BoardNotes.context(was: nil))
        XCTAssertTrue(note.boxText(now: now, calendar: Fx.cal).hasPrefix("(On my Board: "))
        XCTAssertTrue(note.boxText(now: now, calendar: Fx.cal).hasSuffix(") bio quiz thursday"))
        let answer = OutboxItem(text: "gym", at: now, source: .notification, context: "What are you up to?")
        XCTAssertEqual(answer.boxText(now: now, calendar: Fx.cal), "(Answering: What are you up to?) gym")
    }

    func testAnEditSaysWhatWasAlreadyTakenIn() {
        XCTAssertTrue(BoardNotes.context(was: "bio quiz thu").contains("“bio quiz thu”"))
        XCTAssertEqual(BoardNotes.context(was: " \n"), BoardNotes.context(was: nil))
    }

    func testTheLineUnderANote() {
        XCTAssertEqual(BoardNotes.line(changes: ["Added Bio quiz", "Added Milk"], needsYou: false), "Added Bio quiz · Added Milk")
        XCTAssertEqual(BoardNotes.line(changes: [], needsYou: false), "")
        XCTAssertEqual(BoardNotes.line(changes: ["Added Bio quiz"], needsYou: true), "Needs your OK on Today")
        XCTAssertEqual(BoardNotes.line(changes: [String(repeating: "x", count: 500)], needsYou: false).count, 200)
    }
}
