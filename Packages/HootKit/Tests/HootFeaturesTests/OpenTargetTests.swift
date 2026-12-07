import Foundation
import HootDesign
@testable import HootFeatures
import XCTest

/// The diff's Open menu: which apps it lists, in what order, and where each one opens the file.
@MainActor
final class OpenTargetTests: XCTestCase {
    private let installed: Set = ["com.microsoft.VSCode", "dev.zed.Zed", "com.apple.dt.Xcode"]
    private var opened: [String] = []

    private func launcher(preferred: String? = nil) -> AppLauncher {
        var launcher = AppLauncher(
            isInstalled: { [installed] in installed.contains($0) },
            open: { [weak self] url, app in self?.opened.append("\(app) \(url.lastPathComponent)") },
            reveal: { [weak self] url in self?.opened.append("finder \(url.lastPathComponent)") },
            copy: { _ in }
        )
        launcher.preferredEditorID = { preferred }
        launcher.openWithDefaultApp = { [weak self] url in self?.opened.append("default \(url.lastPathComponent)") }
        return launcher
    }

    func testUsualEditorFirstThenTheOthersThenDefaultAppAndFinder() {
        XCTAssertEqual(launcher(preferred: "dev.zed.Zed").fileTargets(preferring: nil).map(\.title), [
            "Open in Zed", "Open in VS Code", "Open in Xcode", "Open with Default App", "Show in Finder",
        ])
    }

    func testGroupEditorComesFirst() {
        let titles = launcher(preferred: "dev.zed.Zed").fileTargets(preferring: "com.apple.dt.Xcode").map(\.title)
        XCTAssertEqual(titles.first, "Open in Xcode")
        XCTAssertEqual(titles.count, 5, "each editor once")
    }

    func testWithoutEditorsTheDefaultAppIsFirst() {
        let launcher = AppLauncher(isInstalled: { _ in false }, open: { _, _ in }, reveal: { _ in }, copy: { _ in })
        XCTAssertEqual(launcher.fileTargets(preferring: nil).map(\.title), ["Open with Default App", "Show in Finder"])
    }

    func testEachTargetOpensWhereItSays() {
        let launcher = launcher()
        let file = URL(fileURLWithPath: "/tmp/repo/user.ts")
        for target in launcher.fileTargets(preferring: nil) {
            launcher.open(file, at: target)
        }
        XCTAssertEqual(opened, [
            "com.microsoft.VSCode user.ts", "dev.zed.Zed user.ts", "com.apple.dt.Xcode user.ts",
            "default user.ts", "finder user.ts",
        ])
    }
}
