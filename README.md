<picture>
  <source media="(prefers-color-scheme: dark)" srcset="screenshots/banner-dark.png">
  <img src="screenshots/banner-light.png" alt="Hoot: all your Git repositories, in the menu bar. An owl sits on a branch that grows out of a commit graph.">
</picture>

# Hoot

A small macOS menu bar app that watches your local Git repositories. See what changed across all of them at a glance, then commit, pull or push in a click or two, without opening a terminal or an IDE.

**[Download Hoot](https://github.com/YuLiangGoh/hoot/releases/latest)** · macOS 15 or later · free and open source · [how to install](#install)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="screenshots/side-panel-dark.png">
    <img src="screenshots/side-panel-light.png" width="740" alt="Hoot with track-api expanded and src/routes/user.ts selected: beside the popover, a panel shows the file's diff, with line numbers, removed lines in red and added lines in green.">
  </picture>
</p>

## What it does

- **One list for every repository**, with problems first, then work in progress, then the rest.
- **Commit, push and pull** from the menu bar, choosing the files that go in.
- **See the diff first**, beside the list or [side by side](#diffs).
- **[History and a full graph](#history-and-graph)** of branches and merges, with what you haven't pushed or pulled marked.
- **[Branches, merges and stashes](#branches-merges-and-stashes)**: switch, create, merge and resolve conflicts, stash and pop.
- **[Suggested commit messages](#suggested-commit-messages)** in your repository's style. Optional.
- **[Pull request status](#pull-request-status)** from GitHub and GitLab. Optional.
- **[SSH set up for you](#git-over-ssh)**, step by step.
- **Stays current by itself**: it refreshes when files change and fetches in the background, and can [notify you](#notifications-and-groups) about new commits.

Hoot runs your own `git`, so your SSH keys, credential helpers, hooks and `pull.rebase` settings work as they do in Terminal.

### The owl

The owl in the menu bar shows the most urgent state across all your repositories, and can show the number of changed files beside it.

<p align="center">
  <img src="screenshots/owl.gif" width="640" alt="The owl's five states: asleep with two z's when everything is clean, awake with uncommitted changes, a wing raised with commits to push, leaning towards a filled commit with commits to pull, and puffed up beside a red commit when a repository needs attention.">
</p>

It also acts out what you do: it flies off with a push, lands with a pull and pecks a commit into place. With Reduce Motion on, it holds still.

## Requirements

- macOS 15 or later, on Apple silicon or Intel.
- Git. Hoot looks in Homebrew's folders first, then uses the Xcode Command Line Tools (`xcode-select --install`). You can choose another `git` in Settings → Git & Refresh.

## Install

1. Download `Hoot.zip` from [Releases](https://github.com/YuLiangGoh/hoot/releases/latest).
2. Unzip it and move **Hoot** to your Applications folder.
3. Open Hoot.

Hoot isn't signed with an Apple Developer ID yet, so the first time, macOS says it can't check Hoot for malicious software and won't open it. To open it anyway:

1. Choose **Done** in that message.
2. Open **System Settings → Privacy & Security**, scroll down to "Hoot was blocked to protect your Mac", and choose **Open Anyway**.
3. Confirm with your password or Touch ID, then choose **Open**.

You only do this once. If you'd rather use Terminal: `xattr -dr com.apple.quarantine /Applications/Hoot.app`.

You can also [build Hoot from source](#development).

## Getting started

Click the owl in the menu bar, or press **⌥⌘G** from any app. Then choose **Add Repository…** for one repository, or **Scan Folder…** to add every repository in a folder such as `~/code`. You can change the list later in Settings → Repositories.

To open Hoot every time you log in, turn on **Open Hoot when you log in** in Settings → General.

### Keyboard

| Keys | What it does |
|---|---|
| ⌥⌘G | Show or hide Hoot, from any app (change it in Settings → General) |
| ⌘F | Search repositories by name or branch |
| ⌘B | Open or close the branch switcher |
| ⌥-click or ⌥↩ on a branch | Merge it into the current branch |
| ⇧⌘G | Open the full graph window for the expanded repository |
| ↑ ↓ | Move between repositories, their files and their commits |
| Return or Space | Expand or collapse a repository; on a file or commit, show or hide its details |
| ⌥⌘M | Suggest a commit message for the selected files |
| ⌘↩ | Commit, from the commit message |
| ⇧⌘↩ | Commit and push |
| ⌘R | Refresh every repository |
| ⌘, | Settings |
| Esc | Go back one step, then close |

Right-click the owl for Settings…, Check for Updates… and Quit Hoot.

## More about the features

### Diffs

Click a file, or press Space on it, to open its diff beside the popover. ↑ and ↓ move from file to file, and ⇧⌘D switches to side by side.

### History and graph

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="screenshots/commit-detail-dark.png">
    <img src="screenshots/commit-detail-light.png" width="740" alt="Hoot with docs-site's History open and a commit selected: beside the popover, a panel shows the commit's message, its author and committer, and the two files it changed.">
  </picture>
</p>

Click a commit to see its message, author and files. You can copy its hash, open it on GitHub, GitLab or Bitbucket, or revert it with a new commit. ⇧⌘G opens the repository's complete history in its own window, where you can filter by branch and tag and search.

### Branches, merges and stashes

Click the branch in an expanded repository, or press ⌘B, to switch or create branches. Right-click a branch there to merge it into the current one; nothing is pushed.

If a merge stops on conflicts, Hoot lists those files first and offers Keep Ours, Keep Theirs, Mark Resolved and Abort Merge…. For anything finer, use your own editor: Hoot has no merge editor.

Stash changes from the More menu, and pop, apply or drop them from Changes.

### Suggested commit messages

Press ⌥⌘M in the commit field for a message in your repository's style. It's off until you choose Apple's on-device model (macOS 26 with Apple Intelligence) or Claude with your own API key in Settings → Commit Messages. It never commits by itself. [Privacy](#privacy) says what is sent.

### Pull request status

See the current branch's pull or merge request, with its checks and reviews. Turn it on for github.com, gitlab.com, GitHub Enterprise or your own GitLab in Settings → Accounts. Hoot uses your `gh` or `glab` sign-in, or a read-only token you paste.

### Git over SSH

Settings → Accounts checks whether SSH works for each site and walks you through what's missing: the host key, a key of your own, and switching repositories from HTTPS. It backs up `~/.ssh/config` before changing it.

### Notifications and groups

Hoot fetches every 15 minutes unless you change it, and can tell you when there are commits to pull (off by default). Pin repositories or put them in groups when the list gets long.

## Updates

Hoot checks [Releases](https://github.com/YuLiangGoh/hoot/releases) once a day and tells you when there's a new version, in Settings → General and in the owl's menu. To update, download the new version and replace Hoot in your Applications folder. You can turn the check off in Settings → General.

## Privacy

Everything Hoot does happens on your Mac, unless you choose Claude for Suggest Message (below). It has no account, no analytics and no telemetry.

Hoot connects to the network in these ways:

- **Git**, to your own remotes: background fetches (change or turn them off in Settings → Git & Refresh) and the pulls and pushes you ask for.
- **The update check**: once a day, it asks GitHub for the latest release of Hoot. Turn it off in Settings → General.
- **Pull request status**, only if you turn it on for a site in Settings → Accounts: it asks that site about your repositories' current branches. It only reads, except when you choose Add Key, which uploads your SSH public key to your account there.
- **Suggest Message with Claude**, only if you choose Claude in Settings → Commit Messages and add your own API key: each time you press Suggest Message, Hoot sends Anthropic the diff of the files selected for the commit, their paths and line counts, the branch name and the last 10 commit subjects. Nothing is sent before that. Files that look like secrets (`.env` files, keys, certificates, encrypted files, or anything marked `hoot-private` in `.gitattributes`) are never sent, not even their names; binary and generated files go as line counts only. With Apple's on-device model, nothing leaves your Mac.

Your repository list and settings are stored in `~/Library/Application Support/Hoot/` and Hoot's preferences. Hoot never sees or stores your Git credentials: Git and your credential helper handle them. The only secrets Hoot keeps are a pull request token you choose to paste in Settings → Accounts and an Anthropic API key you choose to add in Settings → Commit Messages, both in your Keychain. SSH setup only changes `~/.ssh` when you click it: a new key, a block added to the end of `~/.ssh/config` (after a backup), or host keys added to `known_hosts`. A key's passphrase goes to the macOS Keychain through `ssh-add`, as Terminal would store it.

## Development

Requirements: Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen), SwiftLint, SwiftFormat.

```sh
brew install xcodegen swiftlint swiftformat
make run      # generate the Xcode project, build, and launch Hoot
make test     # unit tests (real git, temp repos)
make uitest   # UI tests that drive the real app
make lint     # SwiftLint --strict + SwiftFormat check + generated tokens are current
make tokens   # regenerate design tokens from design/tokens.json
make banner   # redraw the README banners from the app's own owl (scripts/banner)
make icon     # redraw the app icon from the app's own owl (scripts/app-icon)
make gallery  # open the debug design gallery (every component, Light and Dark)
make demo     # open the popover with fixture repositories (SCENARIO=mixed|clean|empty|loading|edge|stress|groups|graph|merge)
make release  # build build/Hoot.zip: universal, ad-hoc signed unless you set SIGN_IDENTITY (scripts/package-release.sh)
```

The pictures of the app in `screenshots/` come from `ScreenshotUITests`, attached to its test results. They're taken over a plain backdrop, so nothing else on your Mac shows. `owl.gif` is written by `OwlActivityTests` when `HOOT_SNAPSHOT_DIR` is set.

`Hoot.xcodeproj` is generated from `project.yml` and isn't committed. Run `make project` after changing `project.yml` or adding files.

Branches: `main` holds releases; work happens on `develop`.

To release: set `MARKETING_VERSION` (and bump `CURRENT_PROJECT_VERSION`) in `project.yml`, merge to `main`, and push a tag such as `v0.1.3`. The Release workflow builds Hoot.zip and attaches it to a draft release; write the notes and publish it. Hoot's update check compares the tag with its own version.

## Licence

MIT. See [LICENSE](LICENSE).
