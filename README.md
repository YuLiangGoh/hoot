# Hoot 🦉

A lightweight native macOS menu bar app that watches your local Git repositories: see what changed at a glance, then commit, pull or push in one or two clicks.

> Status: Phases 0–7 done (Git engine, monitoring, design system, Overview popover, Changes tab with commit, push, pull and discard, History tab, Settings window). Phase 8 (Hardening) in progress. Work happens on `develop`.

## Docs

| Document | What it is |
|---|---|
| [doc/PLAN.md](doc/PLAN.md) | Product plan and scope (MVP / v2 / v3) |
| [doc/HOOT_SYSTEM_UI_UX_DESIGN.md](doc/HOOT_SYSTEM_UI_UX_DESIGN.md) | UI/UX specification |
| [doc/Hoot/](doc/Hoot/) | Design system: tokens, components, Overview prototype, [recommendations](doc/Hoot/recommendations.md) |
| [doc/DEVELOPMENT_PLAN.md](doc/DEVELOPMENT_PLAN.md) | Development phases, architecture and milestones |

Target: macOS 15+, SwiftUI, Git CLI.

## Development

Requirements: Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen), SwiftLint, SwiftFormat.

```sh
brew install xcodegen swiftlint swiftformat
make run      # generate the Xcode project, build, and launch Hoot
make test     # unit tests (real git, temp repos)
make uitest   # UI tests that drive the real app
make lint     # SwiftLint --strict + SwiftFormat check + generated tokens are current
make tokens   # regenerate design tokens from doc/Hoot/tokens.json
make gallery  # open the debug design gallery (every component, Light and Dark)
make demo     # open the popover with fixture repositories (SCENARIO=mixed|clean|empty|loading)
```

`Hoot.xcodeproj` is generated from `project.yml` and isn't committed. Run `make project` after changing `project.yml` or adding files.

Branches: `main` holds releases; work happens on `develop`.

## Licence

MIT. See [LICENSE](LICENSE).
