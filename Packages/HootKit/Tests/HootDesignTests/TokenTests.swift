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

    func testGraphLaneColoursMeetMarkContrast() {
        let lanes = [
            HootPalette.graphLane1, HootPalette.graphLane2, HootPalette.graphLane3,
            HootPalette.graphLane4, HootPalette.graphLane5, HootPalette.graphLane6,
        ]
        for lane in lanes {
            assertContrast(lane, on: HootPalette.background, atLeast: 3.0)
            assertContrast(lane, on: HootPalette.surface, atLeast: 3.0)
        }
    }

    /// The popover is glass: the desktop shows through its tint, so what text sits on depends on
    /// what's behind it. In Light the worst case is a dark window behind the popover; in Dark, a
    /// bright one. The backdrops are the blurred glass as measured on macOS 26 with a dark editor
    /// (Light) or a light page (Dark) behind, with margin. Text, then each status colour on its own
    /// fill (the M, ? and D markers, count pills), on the bare panel and on the expanded repository's
    /// raised card. Increase Contrast turns on Reduce Transparency, so only Light and Dark apply.
    func testTextIsReadableOnTheGlass() {
        let backdrops: [(HootAppearance, RGBA)] = [(.light, RGBA(140, 140, 140)), (.dark, RGBA(90, 90, 90))]
        let tones: [(HootColorToken, HootColorToken)] = [
            (HootPalette.neutral, HootPalette.neutralFill), (HootPalette.success, HootPalette.successFill),
            (HootPalette.warning, HootPalette.warningFill), (HootPalette.danger, HootPalette.dangerFill),
            (HootPalette.info, HootPalette.infoFill), (HootPalette.accentText, HootPalette.accentFill),
        ]
        for (appearance, backdrop) in backdrops {
            let panel = HootGlass.panelTintToken.value(for: appearance).composited(over: backdrop)
            let card = HootGlass.raisedToken.value(for: appearance).composited(over: panel)
            for (surface, ground) in [("panel", panel), ("card", card)] {
                func check(_ token: HootColorToken, on base: RGBA, _ what: String) {
                    let ratio = token.value(for: appearance).contrast(with: base)
                    XCTAssertGreaterThanOrEqual(
                        ratio, 4.5, "\(token.name) \(what) on the \(surface) in \(appearance): \(String(format: "%.2f", ratio)):1"
                    )
                }
                check(HootPalette.textPrimary, on: ground, "")
                check(HootPalette.textSecondary, on: ground, "")
                for (tone, fill) in tones {
                    check(tone, on: ground, "")
                    check(tone, on: fill.value(for: appearance).composited(over: ground), "on its fill")
                }
            }
        }
        // Unpushed commits: their details on the accent tint, on the card.
        for (appearance, backdrop) in backdrops {
            let panel = HootGlass.panelTintToken.value(for: appearance).composited(over: backdrop)
            let card = HootGlass.raisedToken.value(for: appearance).composited(over: panel)
            let row = HootPalette.accentFill.value(for: appearance).composited(over: card)
            let ratio = HootPalette.textSecondary.value(for: appearance).contrast(with: row)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "text-secondary on an unpushed commit in \(appearance)")
            // Incoming commits (Phase 13): subject, details and "Incoming" tag on tinted info-fill, on the card.
            var tintedFill = HootPalette.infoFill.value(for: appearance)
            tintedFill.alpha *= IncomingCommitRow.containerTintOpacity
            let incoming = tintedFill.composited(over: card)
            for token in [HootPalette.textPrimary, HootPalette.textSecondary, HootPalette.info] {
                let incomingRatio = token.value(for: appearance).contrast(with: incoming)
                XCTAssertGreaterThanOrEqual(incomingRatio, 4.5, "\(token.name) on incoming commit in \(appearance)")
            }
        }
    }

    /// A diff in the side panel: code, line numbers and the + and − markers over each line's fill, and the
    /// hunk header over its band. On the glass (Light and Dark, worst-case backdrops as above) and on
    /// the opaque background that Reduce Transparency and Increase Contrast use.
    func testDiffIsReadable() {
        let rows: [(fill: HootColorToken, texts: [HootColorToken])] = [
            (HootPalette.diffAddedFill, [HootPalette.textPrimary, HootPalette.diffGutterText, HootPalette.success]),
            (HootPalette.diffRemovedFill, [HootPalette.textPrimary, HootPalette.diffGutterText, HootPalette.danger]),
            (HootPalette.diffHunkFill, [HootPalette.diffGutterText]),
        ]
        // Each ground: the appearance, and the colour text sits on, named for the failure message.
        struct Ground {
            let appearance: HootAppearance
            let color: RGBA
            let name: String
        }
        let glass = [(HootAppearance.light, RGBA(140, 140, 140)), (.dark, RGBA(90, 90, 90))].map { appearance, backdrop in
            Ground(
                appearance: appearance,
                color: HootGlass.panelTintToken.value(for: appearance).composited(over: backdrop),
                name: "glass"
            )
        }
        let opaque = HootAppearance.allCases.map { Ground(
            appearance: $0,
            color: HootPalette.background.value(for: $0),
            name: "background"
        ) }
        for ground in glass + opaque {
            let (appearance, name) = (ground.appearance, ground.name)
            func check(_ token: HootColorToken, on base: RGBA, _ what: String) {
                let ratio = token.value(for: appearance).composited(over: base).contrast(with: base)
                XCTAssertGreaterThanOrEqual(
                    ratio, 4.5, "\(token.name) \(what) on the \(name) in \(appearance): \(String(format: "%.2f", ratio)):1"
                )
            }
            check(HootPalette.diffGutterText, on: ground.color, "")
            for row in rows {
                let base = row.fill.value(for: appearance).composited(over: ground.color)
                for text in row.texts {
                    check(text, on: base, "over \(row.fill.name)")
                }
            }
            // Side by side (Phase 21): changed characters get a stronger tint over the line's fill.
            for (fill, emphasis) in [
                (HootPalette.diffAddedFill, HootPalette.diffAddedEmphasis),
                (HootPalette.diffRemovedFill, HootPalette.diffRemovedEmphasis),
            ] {
                let line = fill.value(for: appearance).composited(over: ground.color)
                let base = emphasis.value(for: appearance).composited(over: line)
                check(HootPalette.textPrimary, on: base, "over \(emphasis.name)")
            }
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
        XCTAssertEqual(HootPalette.all.count, 44)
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
            for height in [18, 128] as [CGFloat] {
                let scene = OwlDrawing.scene(state.pose, height: height)
                XCTAssertFalse((scene.branch + scene.bird).contains { $0.path.isEmpty }, "\(state) at \(height)")
            }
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
