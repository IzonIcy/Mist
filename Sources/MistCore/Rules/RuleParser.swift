import Foundation

/// Builds a `Rule` from a parsed `[[rules]]` TOML table.
///
/// Expected shape:
/// ```toml
/// [[rules]]
/// name = "Float Safari"          # optional
/// window_app = "Safari"          # any of window_app / window_title_contains / window_bundle_id
/// window_title_contains = "Picture-in-Picture"
/// float = true                   # action fields
/// monitor = 2
/// workspace = "main"
/// layout = "bsp"
/// ```
///
/// Conditions are AND-ed together when more than one is present.
struct RuleParser {
    let table: TOMLTable

    func parse() throws -> Rule {
        let name = table.string(forKey: "name")

        var conditions: [RuleCondition] = []
        if let app = table.string(forKey: "window_app") {
            conditions.append(AppNameCondition(value: app))
        }
        if let title = table.string(forKey: "window_title_contains") {
            conditions.append(TitleContainsCondition(substring: title))
        }
        if let bundle = table.string(forKey: "window_bundle_id") {
            conditions.append(BundleIDCondition(bundleID: bundle))
        }

        guard !conditions.isEmpty else {
            throw MistError.invalidConfiguration("rule \(name ?? "<unnamed>") has no condition")
        }

        var actions: [RuleAction] = []
        if let value = table.bool(forKey: "float") {
            actions.append(.float(value))
        }
        // No public accessibility attribute exposes a window's level, so this
        // action could only ever be recorded. Recorded-and-ignored is the
        // failure mode the config is supposed to reject, so it does.
        if table.value(forKey: "always_on_top") != nil {
            let literal = table.bool(forKey: "always_on_top").map { $0 ? "true" : "false" } ?? "not a boolean"
            throw MistError.invalidConfiguration(
                "rule '\(name ?? "<unnamed>")' has 'always_on_top = \(literal)', which Mist cannot apply: "
                + "the accessibility API exposes no window level, so no public call raises another app's window")
        }
        if let monitor = table.integer(forKey: "monitor") {
            actions.append(.monitor(Int(monitor)))
        }
        if let workspace = table.string(forKey: "workspace") {
            actions.append(.workspace(workspace))
        }
        if let layout = table.string(forKey: "layout"), let layoutName = LayoutName(rawValue: layout) {
            actions.append(.layout(layoutName))
        }

        guard !actions.isEmpty else {
            throw MistError.invalidConfiguration("rule '\(name ?? "<unnamed>")' has no action")
        }

        return Rule(name: name, condition: CompoundCondition(conditions: conditions), actions: actions)
    }
}

/// AND-composes multiple conditions.
struct CompoundCondition: RuleCondition {
    let conditions: [RuleCondition]
    func matches(_ w: WindowSnapshot) -> Bool {
        conditions.allSatisfy { $0.matches(w) }
    }
    var description: String {
        conditions.map(\.description).joined(separator: " && ")
    }
}
