import Foundation
import Testing
@testable import GitCore

@Test func gitEnvironmentSetsTerminalPromptZeroAndAskpass() {
    let baseEnv = Git.environment(base: [:], askpassPath: nil)
    #expect(baseEnv["GIT_TERMINAL_PROMPT"] == "0")
    #expect(baseEnv["LANG"] == "C")
    #expect(baseEnv["LC_ALL"] == "C")
    #expect(baseEnv["GIT_ASKPASS"] == nil)

    let withAskpass = Git.environment(base: [:], askpassPath: "/Applications/SourceGit.app/Contents/MacOS/SourceGit")
    #expect(withAskpass["GIT_TERMINAL_PROMPT"] == "0")
    #expect(withAskpass["GIT_ASKPASS"] == "/Applications/SourceGit.app/Contents/MacOS/SourceGit")
    #expect(withAskpass["SSH_ASKPASS"] == "/Applications/SourceGit.app/Contents/MacOS/SourceGit")
    #expect(withAskpass["SSH_ASKPASS_REQUIRE"] == "prefer")
    #expect(withAskpass["SOURCEGIT_LAUNCH_AS_ASKPASS"] == "TRUE")
    #expect(withAskpass["DISPLAY"] == "required")
}

@Test func detectsAskpassInvocation() {
    #expect(!Askpass.isAskpassInvocation(environment: [:]))
    #expect(!Askpass.isAskpassInvocation(environment: ["SOURCEGIT_LAUNCH_AS_ASKPASS": "FALSE"]))
    #expect(Askpass.isAskpassInvocation(environment: ["SOURCEGIT_LAUNCH_AS_ASKPASS": "TRUE"]))
}

@Test func parsesGitAndSshAskpassPrompts() {
    let sshPwd = Askpass.parsePrompt("git@github.com's password:")
    #expect(sshPwd.message == "Enter the password for git@github.com")
    #expect(sshPwd.hostOrTarget == "git@github.com")
    #expect(sshPwd.isSecret == true)

    let sshKey = Askpass.parsePrompt(
        "Enter passphrase for key '/Users/alice/.ssh/id_ed25519': ",
        homeDirectory: "/Users/alice"
    )
    #expect(sshKey.message == "Enter passphrase for key ~/.ssh/id_ed25519")
    #expect(sshKey.hostOrTarget == "~/.ssh/id_ed25519")
    #expect(sshKey.isSecret == true)

    let httpsPwd = Askpass.parsePrompt("Password for 'https://alice@github.com': ")
    #expect(httpsPwd.message == "Enter the password for https://alice@github.com")
    #expect(httpsPwd.hostOrTarget == "https://alice@github.com")
    #expect(httpsPwd.isSecret == true)

    let httpsUser = Askpass.parsePrompt("Username for 'https://github.com': ")
    #expect(httpsUser.message == "Enter username for https://github.com")
    #expect(httpsUser.hostOrTarget == "https://github.com")
    #expect(httpsUser.isSecret == false)
}
