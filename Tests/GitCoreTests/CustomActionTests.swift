import Foundation
import Testing
@testable import GitCore

@Test func customActionPlaceholderExpansionMatchesCSharp() {
    let ctx = CustomActionContext(
        repoPath: "/tmp/my-repo",
        currentBranch: "main",
        targetBranch: "feature/login",
        targetBranchFriendlyName: "origin/feature/login",
        remote: "origin",
        sha: "deadbeef1234",
        tag: "v2.0.0",
        file: "Sources/App.swift"
    )
    let expanded = CustomActionRunner.expand(
        "--repo=${REPO} --branch=${BRANCH} --friendly=${BRANCH_FRIENDLY_NAME} --remote=${REMOTE} --sha=${SHA} --tag=${TAG} --file=${FILE} $1 $2",
        context: ctx,
        parameters: ["first", "second"]
    )
    #expect(expanded == "--repo=/tmp/my-repo --branch=feature/login --friendly=origin/feature/login --remote=origin --sha=deadbeef1234 --tag=v2.0.0 --file=Sources/App.swift first second")

    // Falls back to HEAD when no branch is set
    let detached = CustomActionContext(repoPath: "/tmp/repo")
    #expect(CustomActionRunner.expand("${BRANCH} ${BRANCH_FRIENDLY_NAME}", context: detached) == "HEAD HEAD")
}

@Test func customActionRunnerExecutesCommandAndCapturesOutput() async throws {
    let dir = FileManager.default.temporaryDirectory
    let action = CustomAction(
        name: "Echo Branch",
        scope: .repository,
        executable: "/bin/echo",
        arguments: "hello ${BRANCH} from ${SHA}",
        waitForExit: true
    )
    let ctx = CustomActionContext(repoPath: dir.path, currentBranch: "main", sha: "abc1234")
    let result = try await CustomActionRunner.run(action, context: ctx, in: dir)
    #expect(result.exitCode == 0)
    #expect(result.combinedOutput == "hello main from abc1234")
}

@Test func customActionKeepsSpacesAndLargeErrorOutput() async throws {
    let dir = FileManager.default.temporaryDirectory
    let context = CustomActionContext(repoPath: "/tmp/my repo")
    let echo = CustomAction(name: "e", executable: "/usr/bin/printf", arguments: #"'[%s]' ${REPO} "" $1"#)
    let result = try await CustomActionRunner.run(echo, context: context, parameters: ["a b"], in: dir)
    #expect(result.stdout == "[/tmp/my repo][][a][b]")

    // More than a pipe buffer on stderr used to block forever.
    let noisy = CustomAction(name: "n", executable: "sh", arguments: "-c 'head -c 300000 /dev/zero >&2; echo done'")
    let loud = try await CustomActionRunner.run(noisy, context: context, in: dir)
    #expect(loud.stdout == "done\n")
    #expect(loud.stderr.utf8.count == 300_000)
}
