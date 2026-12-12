import Foundation
import XCTest

/// Settings for one test, kept apart from yours and empty at the start.
///
/// The name is fixed on purpose: macOS keeps a file in `~/Library/Preferences` for every suite, even
/// after it's cleared, so a new name per run leaves a new file per run.
public func scratchDefaults(_ name: String) throws -> UserDefaults {
    let suite = "io.github.yulianggoh.hoot.tests.\(name)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    return defaults
}
