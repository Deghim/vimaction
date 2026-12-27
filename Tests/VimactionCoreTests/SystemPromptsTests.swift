// SPDX-License-Identifier: GPL-3.0-only

import Testing

@testable import VimactionCore

@Suite struct SystemPromptsTests {
    @Test func matchesByBundleOrBySystemExecutableOnly() {
        #expect(SystemPrompts.isPrompt(bundleID: "com.apple.SecurityAgent", executablePath: nil))
        #expect(SystemPrompts.isPrompt(bundleID: nil, executablePath: "/System/Library/Frameworks/X/coreauthd"))
        #expect(!SystemPrompts.isPrompt(bundleID: "com.example.app", executablePath: "/Users/me/SecurityAgent"))
        #expect(SystemPrompts.isFileDialog(executablePath: "/System/X/com.apple.appkit.xpc.openAndSavePanelService"))
        #expect(!SystemPrompts.isFileDialog(executablePath: "/tmp/openAndSavePanelService"))
    }

    func allows(_ source: ElementSource, _ windows: [StackedWindow]) -> Bool {
        SystemPrompts.allowsClick(source: source, pid: 1, windows: windows)
    }

    @Test func contentIsClickedOnlyWhenItsProcessIsOnTop() {
        let own = StackedWindow(pid: 1, layer: 0)
        #expect(allows(.window, [own]))
        // An overlay high above lets clicks through.
        #expect(allows(.window, [StackedWindow(pid: 2, layer: 1000), own]))
        #expect(!allows(.window, [StackedWindow(pid: 2, layer: 0), own]))
        #expect(!allows(.vision, [StackedWindow(pid: 2, layer: 3), own]))
        #expect(!allows(.window, []))
        #expect(allows(.window, [StackedWindow(pid: 2, layer: 0, isFileDialog: true), own]))
    }

    @Test func nothingIsClickedThroughAPrompt() {
        let prompt = StackedWindow(pid: 9, layer: 8, isPrompt: true)
        for source in [ElementSource.window, .vision, .menu, .dock, .menuBar] {
            #expect(!allows(source, [prompt, StackedWindow(pid: 1, layer: 0)]))
        }
    }

    @Test func theSystemsOwnSurfacesBelongToOtherProcesses() {
        for source in [ElementSource.menuBar, .menuBarExtra, .dock, .notification, .menu] {
            #expect(allows(source, [StackedWindow(pid: 2, layer: 20), StackedWindow(pid: 3, layer: 0)]))
            #expect(allows(source, []))
        }
    }
}
