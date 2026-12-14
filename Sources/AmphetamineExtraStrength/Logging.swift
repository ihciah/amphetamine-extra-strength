import Foundation
import os

extension Logger {
    /// A logger in the app's subsystem, so one `log stream` predicate on the
    /// bundle identifier shows every category.
    init(category: String) {
        self.init(
            subsystem: Bundle.main.bundleIdentifier ?? "io.github.ihciah.AmphetamineExtraStrength",
            category: category
        )
    }
}
