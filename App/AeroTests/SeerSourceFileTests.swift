import Foundation
import Testing
@testable import Aero

private func withSourceFile(_ bytes: Data, named name: String = "research notes.txt", _ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent(name)
    try bytes.write(to: url)
    try body(url)
}

@Test func seerSourceFilePreservesFilenameAndContents() throws {
    let text = "  Húna\r\n研究\n"
    try withSourceFile(Data(text.utf8)) { url in
        let file = try SeerSourceFile(reading: url)
        #expect(file.name == "research notes.txt")
        #expect(file.text == text)
    }
}

@Test func seerSourceFileAllowsExactly128KiBOfUTF8() throws {
    let text = String(repeating: "é", count: 65_536)
    try withSourceFile(Data(text.utf8)) { url in
        let file = try SeerSourceFile(reading: url)
        #expect(file.text == text)
    }
}

@Test func seerSourceFileRejectsOneExtraByte() throws {
    try withSourceFile(Data(repeating: 65, count: 131_073)) { url in
        #expect(throws: SeerSourceFile.Problem.tooLarge) { try SeerSourceFile(reading: url) }
    }
}

@Test func seerSourceFileRejectsLargeSparseFileBeforeDecoding() throws {
    try withSourceFile(Data()) { url in
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 64 * 1_024 * 1_024)
        try handle.close()
        #expect(throws: SeerSourceFile.Problem.tooLarge) { try SeerSourceFile(reading: url) }
    }
}

@Test(arguments: [Data("note\0text".utf8), Data([0xC3, 0x28])])
func seerSourceFileRejectsBinaryAndInvalidUTF8(_ bytes: Data) throws {
    try withSourceFile(bytes) { url in
        #expect(throws: SeerSourceFile.Problem.notText) { try SeerSourceFile(reading: url) }
    }
}

@Test(arguments: [Data(), Data(" \t\r\n\u{2003}".utf8)])
func seerSourceFileRejectsBlankText(_ bytes: Data) throws {
    try withSourceFile(bytes) { url in
        #expect(throws: SeerSourceFile.Problem.empty) { try SeerSourceFile(reading: url) }
    }
}
