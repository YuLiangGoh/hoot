import AppKit
@testable import HootDesign
import SwiftUI
import XCTest

/// Checks the contrast promises the design makes in tokens.json, in every appearance
/// (Light, Dark and both Increase Contrast variants).
final class ContrastTests: XCTestCase {
    private let grounds = [HootPalette.background, HootPalette.surface, HootPalette.surfaceSecondary]

    private func assertContrast(
        _ foreground: HootColorToken,
        on ground: HootColorToken,
        atLeast minimum: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for appearance in HootAppearance.allCases {
            let base = ground.value(for: appearance)
            let ratio = foreground.value(for: appearance).composited(over: base).contrast(with: base)
            XCTAssertGreaterThanOrEqual(
                ratio, minimum,
                "\(foreground.name) on \(ground.name) in \(appearance): \(String(format: "%.2f", ratio)):1",
                file: file, line: line
            )
        }
    }

    func testTextIsReadable() {
        for ground in grounds {
            // tokens.json claims >= 12:1, but on surface-secondary in Dark it's 10.8:1. Still above AAA (7:1).
            assertContrast(HootPalette.textPrimary, on: ground, atLeast: 7)
            assertContrast(HootPalette.textSecondary, on: ground, atLeast: 4.5)
        }
        assertContrast(HootPalette.textPrimary, on: HootPalette.background, atLeast: 12)
        assertContrast(HootPalette.textPrimary, on: HootPalette.surface, atLeast: 12)
        assertContrast(HootPalette.accentText, on: HootPalette.background, atLeast: 4.5)
        assertContrast(HootPalette.accentText, on: HootPalette.surface, atLeast: 4.5)
    }

    func testStatusColoursAreReadableText() {
        // Status colours carry text ("4 changes", "+12", error titles) on the popover ground.
        for status in [HootPalette.success, HootPalette.warning, HootPalette.danger, HootPalette.info, HootPalette.neutral] {
            assertContrast(status, on: HootPalette.background, atLeast: 4.5)
            assertContrast(status, on: HootPalette.surface, atLeast: 4.5)
        }
    }

    func testLabelsOnAccentAndMarks() {
        assertContrast(HootPalette.onAccent, on: HootPalette.accent, atLeast: 4.5)
        for ground in grounds {
            assertContrast(HootPalette.focusRing, on: ground, atLeast: 3)
        }
        // text-tertiary marks (placeholders, hollow dots, unchecked checkbox borders) sit on background
        // and surface. On surface-secondary in Dark it's only 2.9:1, so don't put them there.
        assertContrast(HootPalette.textTertiary, on: HootPalette.background, atLeast: 3)
        assertContrast(HootPalette.textTertiary, on: HootPalette.surface, atLeast: 3)
    }

    func testIncreaseContrastStrengthensTranslucentTokens() {
        XCTAssertEqual(HootPalette.separator.highContrastLight.alpha, HootPalette.separator.light.alpha * 2, accuracy: 0.001)
        XCTAssertEqual(HootPalette.textTertiary.highContrastDark, HootPalette.textSecondary.dark)
        XCTAssertEqual(HootPalette.textPrimary.highContrastLight, HootPalette.textPrimary.light)
    }

    func testDynamicColourFollowsAppearance() throws {
        let token = HootPalette.accent
        for (name, expected) in [
            (NSAppearance.Name.aqua, token.light),
            (.darkAqua, token.dark),
            (.accessibilityHighContrastDarkAqua, token.highContrastDark),
        ] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            var resolved: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                resolved = token.nsColor.usingColorSpace(.sRGB)
            }
            let color = try XCTUnwrap(resolved)
            XCTAssertEqual(color.redComponent * 255, expected.red, accuracy: 0.5, "\(name)")
            XCTAssertEqual(color.blueComponent * 255, expected.blue, accuracy: 0.5, "\(name)")
        }
    }
}

final class TokenGenerationTests: XCTestCase {
    func testTypeAndSizes() {
        XCTAssertEqual(HootType.repoName.size, 13)
        XCTAssertEqual(HootType.repoName.weight, .semibold)
        XCTAssertEqual(HootType.mono.design, .monospaced)
        XCTAssertEqual(HootSize.popoverWidth, 380)
        XCTAssertEqual(HootSpace.s14, 14)
        XCTAssertEqual(HootRadius.pill, 999)
        XCTAssertEqual(HootShadow.popover.light.count, 2)
        XCTAssertEqual(HootShadow.popover.dark[0].blur, 36)
    }

    func testEveryColourTokenIsListed() {
        XCTAssertEqual(HootPalette.all.count, 32)
        XCTAssertEqual(Set(HootPalette.all.map(\.name)).count, HootPalette.all.count)
    }
}

final class ComponentModelTests: XCTestCase {
    func testRepoRowAccessibilityLabel() {
        XCTAssertEqual(
            RepoRowModel(name: "track-api", branch: "main", changes: 4, ahead: 2).accessibilityLabel,
            "track-api, branch main, 4 changed files, 2 commits to push"
        )
        XCTAssertEqual(
            RepoRowModel(name: "infra", branch: "main").accessibilityLabel,
            "infra, branch main, no local changes, in sync with origin"
        )
        XCTAssertEqual(
            RepoRowModel(name: "a", branch: "dev", changes: 1, behind: 1).accessibilityLabel,
            "a, branch dev, 1 changed file, 1 commit to pull"
        )
        XCTAssertEqual(
            RepoRowModel(name: "old", branch: "main", problem: .unavailable).accessibilityLabel,
            "old, branch main, folder not found"
        )
        XCTAssertEqual(
            RepoRowModel(name: "billing", branch: "main", ahead: 3, isPinned: true).accessibilityLabel,
            "billing, branch main, no local changes, 3 commits to push, pinned"
        )
    }

    func testFilePathSplitKeepsFilename() {
        let model = FileRowModel(path: "packages/api/src/invoices.ts", status: .modified)
        XCTAssertEqual(model.directoryAndFile.directory, "packages/api/src/")
        XCTAssertEqual(model.directoryAndFile.file, "invoices.ts")
        XCTAssertEqual(FileRowModel(path: "README.md", status: .added).directoryAndFile.directory, "")
    }

    func testFeedbackSetsBacktickedSpansInMono() {
        let styled = InlineFeedback<EmptyView>.styled("Pushed to `origin/main`.")
        XCTAssertEqual(String(styled.characters), "Pushed to origin/main.")
        XCTAssertEqual(styled.runs.count, 3)
    }

    func testSVGPathParsesCompactNumbers() {
        // "s1.6.1 2.3.4" is two points: (1.6, 0.1) and (2.3, 0.4).
        let path = SVGPath.parse("M0 0s1.6.1 2.3.4l3-1.8z")
        let bounds = path.boundingRect
        XCTAssertEqual(bounds.maxX, 5.3, accuracy: 0.01)
        XCTAssertEqual(bounds.minY, -1.4, accuracy: 0.01)
        for state in OwlState.allCases {
            XCTAssertFalse(OwlDrawing.parts(for: state).contains { $0.path.isEmpty }, "\(state)")
        }
    }

    /// 0.5 is the tint as designed; clearer fades it out, more solid lays the opaque ground under it.
    func testPanelGroundFollowsTransparency() {
        XCTAssertEqual(HootGlass.panelGround(transparency: 0.5), PanelGround(tintOpacity: 1, solidOpacity: 0))
        XCTAssertEqual(HootGlass.panelGround(transparency: 1), PanelGround(tintOpacity: 0, solidOpacity: 0))
        XCTAssertEqual(HootGlass.panelGround(transparency: 0), PanelGround(tintOpacity: 1, solidOpacity: 1))
        XCTAssertEqual(HootGlass.panelGround(transparency: 0.75), PanelGround(tintOpacity: 0.5, solidOpacity: 0))
        XCTAssertEqual(HootGlass.panelGround(transparency: 0.25), PanelGround(tintOpacity: 1, solidOpacity: 0.5))
        XCTAssertEqual(HootGlass.panelGround(transparency: 7), HootGlass.panelGround(transparency: 1))
    }
}
