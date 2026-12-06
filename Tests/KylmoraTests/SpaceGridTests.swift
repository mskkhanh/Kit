import AppKit
import Testing
@testable import Kylmora

// The Spaces pane's list of spaces, which is a wrapping grid rather than a
// single column, and the limit on how long a space's name may be -- which is
// what makes a card's width a knowable number rather than a guess.

@Suite("How long a space's name may be")
@MainActor
struct SpaceNameLengthTests {
    @Test("A name is trimmed and cut to the limit")
    func clamped() {
        let long = String(repeating: "a", count: Space.maximumNameLength + 20)
        #expect(Space.clampName(long).count == Space.maximumNameLength)
        #expect(Space.clampName("  Work  ") == "Work")
        #expect(Space.clampName("Work") == "Work")
    }

    @Test("Counted the way a person counts characters")
    func countsGraphemes() {
        // Not UTF-16 units: a flag is one character to whoever typed it, and
        // cutting it in half produces something that is not a character at all.
        let flags = String(repeating: "\u{1F3F4}\u{200D}\u{2620}\u{FE0F}", count: Space.maximumNameLength + 5)
        #expect(Space.clampName(flags).count == Space.maximumNameLength)
    }

    @Test("Every way a space is made holds to it")
    func sessionClamps() {
        // The limit lives in the session rather than in a text field, because a
        // name also arrives from the companion iPhone and from the menu bar.
        let session = TestSession.make().0
        let long = String(repeating: "b", count: 80)
        let space = session.addSpace(named: long)
        #expect(space.name.count == Space.maximumNameLength)

        session.rename(space, to: String(repeating: "c", count: 80))
        #expect(space.name.count == Space.maximumNameLength)
    }

    @Test("A renamed space keeps its name when the new one is only whitespace")
    func renameRejectsEmpty() {
        let session = TestSession.make().0
        let space = session.addSpace(named: "Work")
        session.rename(space, to: "   ")
        #expect(space.name == "Work")
    }

    @Test("The field refuses the character past the limit")
    func formatterStopsTyping() {
        // Rather than taking a long name and quietly storing a short one.
        let formatter = LimitedLengthFormatter(limit: Space.maximumNameLength)
        let atLimit = String(repeating: "a", count: Space.maximumNameLength)
        #expect(formatter.isPartialStringValid(atLimit, newEditingString: nil, errorDescription: nil))
        #expect(!formatter.isPartialStringValid(atLimit + "a", newEditingString: nil, errorDescription: nil))
    }
}
