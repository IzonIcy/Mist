import Testing
@testable import MistCore

@Suite("Command parsing")
struct MistCommandTests {
    @Test func parsesEachVerb() {
        #expect(MistCommand.parse("focus left") == .success(.focus(.left)))
        #expect(MistCommand.parse("focus up") == .success(.focus(.up)))
        #expect(MistCommand.parse("float toggle") == .success(.toggleFloat))
        #expect(MistCommand.parse("workspace focus 2") == .success(.workspaceFocus("2")))
        #expect(MistCommand.parse("workspace move 3") == .success(.workspaceMove("3")))
        #expect(MistCommand.parse("split") == .success(.split))
        #expect(MistCommand.parse("resize right") == .success(.resize(.horizontal, 40)))
        #expect(MistCommand.parse("resize left 80") == .success(.resize(.horizontal, -80)))
        #expect(MistCommand.parse("resize down 25.5") == .success(.resize(.vertical, 25.5)))
        #expect(MistCommand.parse("query") == .success(.query))
        #expect(MistCommand.parse("reload") == .success(.reloadConfig))
    }

    @Test func toleratesExtraSpaces() {
        #expect(MistCommand.parse("  focus   right  ") == .success(.focus(.right)))
    }

    @Test func refusesUnknownVerbs() {
        #expect(MistCommand.parse("frobnicate") == .failure(.unknownVerb("frobnicate")))
        #expect(MistCommand.parse("float spin") == .failure(.unknownVerb("float spin")))
        #expect(MistCommand.parse("workspace vanish") == .failure(.unknownWorkspaceOperation("vanish")))
    }

    @Test func refusesMissingAndBadArguments() {
        #expect(MistCommand.parse("") == .failure(.empty))
        #expect(MistCommand.parse("focus") == .failure(.missingArgument("focus")))
        #expect(MistCommand.parse("focus sideways") == .failure(.unknownDirection("sideways")))
        #expect(MistCommand.parse("resize") == .failure(.missingArgument("resize")))
        #expect(MistCommand.parse("resize right wide") == .failure(.badNumber("wide")))
        #expect(MistCommand.parse("resize right -5") == .failure(.badNumber("-5")))
        #expect(MistCommand.parse("workspace") == .failure(.missingArgument("workspace")))
        #expect(MistCommand.parse("workspace focus") == .failure(.missingArgument("workspace focus")))
    }

    @Test func everyFailureExplainsItself() {
        #expect(MistCommandError.unknownVerb("x").message == "unknown command 'x'")
        #expect(MistCommandError.missingArgument("focus").message == "'focus' needs an argument")
        #expect(MistCommandError.unknownDirection("x").message == "unknown direction 'x'")
    }
}
