import Foundation
import Testing
@testable import GitCore

@Test func bugReportURLFillsInTheIssueForm() throws {
    let url = try #require(AppInfo.bugReportURL(
        title: "C++ & diff #1", description: "Line 1\nPerché? a=b", version: "0.5.0 (1)", macOS: "26.1", git: ""
    ))
    #expect(url.absoluteString.hasPrefix("https://github.com/thomasporro/cairn/issues/new?"))
    #expect(url.absoluteString.contains("title=C%2B%2B%20%26%20diff%20%231"))
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    let fields = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    #expect(fields == [
        "template": "bug_report.yml", "title": "C++ & diff #1", "description": "Line 1\nPerché? a=b",
        "version": "0.5.0 (1)", "macos": "26.1",
    ])
}

@Test func bugReportFieldsAreInTheIssueForm() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let form = try String(contentsOf: root.appending(path: ".github/ISSUE_TEMPLATE/bug_report.yml"), encoding: .utf8)
    for id in ["description", "version", "macos", "git"] { #expect(form.contains("    id: \(id)\n")) }
}

@Test func bugReportRefusesADescriptionThatDoesNotFitInALink() {
    #expect(AppInfo.bugReportURL(
        title: "", description: String(repeating: "è", count: 2000), version: "", macOS: "", git: ""
    ) == nil)
}
