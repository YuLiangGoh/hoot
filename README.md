# Hoot 🦉

A small macOS menu bar app that watches your local Git repositories. See what changed across all of them at a glance, then commit, pull or push in a click or two, without opening a terminal or an IDE.

<p align="center">
  <img src="screenshots/overview-dark.png" width="360" alt="Hoot's popover in Dark: nine repositories, with errors first, then uncommitted changes, then commits to push or pull, then the ones in sync.">
  <img src="screenshots/changes-light.png" width="360" alt="Hoot's popover in Light with design-tokens expanded: seven changed files, each with a checkbox, and a commit message.">
</p>
<p align="center">
  <img src="screenshots/side-panel-light.png" width="740" alt="Hoot in Light with track-api expanded and src/routes/user.ts selected: beside the popover, a panel shows the file's diff, with line numbers, removed lines in red and added lines in green.">
</p>
<p align="center">
  <img src="screenshots/commit-detail-light.png" width="740" alt="Hoot in Light with docs-site's History open and a commit selected: beside the popover, a panel shows the commit's message, its author and committer, and the two files it changed.">
</p>

## What it does

- **One list for every repository.** Branch, changed files, commits to push and pull. Problems first, then work in progress, then the rest.
- **The owl in the menu bar** shows the most urgent state across all of them: changes, commits to push or pull, or a problem. It can show the number of changed files beside it.
- **Commit without leaving what you're doing.** Expand a repository to pick files, write a message, and commit or commit and push. Pull, push, fetch and discard are a click away, and repositories behind their remote list incoming commits above Pull (noting whether Pull will merge or rebase when diverged).
- **Suggest Message** (optional, off unless you choose a provider): press **⌥⌘M** in the commit field and Hoot writes a message for the selected files in your repository's style, such as Conventional Commits or a ticket prefix from the branch name. It runs only when you ask, never commits by itself, and ⌘Z gives back what you had typed. Choose in Settings → Commit Messages: Apple's on-device model (macOS 26 with Apple Intelligence; nothing leaves your Mac) or Claude with your own Anthropic API key.
- **See what changed before you commit.** Click a file, or press Space on it, and its diff opens beside the popover. ↑ and ↓ move it from file to file. Select lines to copy them, or open the file in your editor. Switch any diff to **side by side** (⇧⌘D) to see the old file beside the new one, with the changed characters marked.
- **History** of recent commits beside a lane graph of their branches and merges, with incoming commits above the remote marker in a lane of their own and the ones you haven't pushed marked. Click one to see its whole message, who wrote it and the files it changed, each with its diff. Copy its hash, open it on GitHub, GitLab or Bitbucket, or revert it with a new commit.
- **Full graph window.** Open any repository's complete multi-branch history in a standalone resizable window (from History, the repository's context menu, or **⇧⌘G**). Filter by local branches, remote branches and tags in the sidebar, search by commit message, author or hash (**⌘F**, **⌘G** / **⇧⌘G**), and inspect commit details and file diffs beside the graph.
- **Pull request status** (optional, off by default) for github.com, gitlab.com, GitHub Enterprise and self-hosted GitLab: the expanded repository shows its branch's pull or merge request with its checks and reviews ("Checks failing", "Approved", "Merged"), and a row whose checks fail gets a small mark. Open Pull Request, or Create Pull Request… for a pushed branch without one, are in the repository's menus. Turn it on per site in Settings → Accounts; Hoot uses your `gh` or `glab` sign-in, or a read-only token you paste there.
- **Git over SSH, set up for you.** Settings → Accounts checks whether SSH works for each site and walks through what's missing: trust the site's host key (checked against the fingerprints GitHub and GitLab publish), generate a key, add it to `~/.ssh/config` (backed up first) and to your account on the site, then switch repositories from HTTPS to SSH (checked against the remote, put back if it fails). When a pull or push fails for an SSH reason, Set Up SSH… opens it.
- **Branch switcher.** Click the branch in an expanded repository (or press ⌘B) to filter and switch local branches, track remote-only branches, create a new branch, or switch back from a detached HEAD.
- **Merge into the current branch.** In the branch switcher, right-click a branch (or ⌥-click it) for **Merge "feature/login" into main…**, also on branches in the full graph window. See the commits it brings in, choose fast-forward when possible, always a merge commit, or fast-forward only (your `merge.ff` setting comes first), and edit the message. Nothing is pushed. If uncommitted changes are in the way, Stash and Merge puts them back after. When a merge stops on conflicts, Changes lists the conflicted files first, shows ours beside theirs, and offers Keep Ours, Keep Theirs, Mark Resolved (once the conflict markers are gone) and Abort Merge…; Commit finishes it. Conflicts are edited in your editor: Hoot has no merge editor.
- **Stashes.** Stash tracked and untracked changes from the More menu with an optional message, inspect any stash's diff in the side panel, and Pop, Apply or Drop stashes from Changes.
- **Stays current by itself.** Hoot refreshes when files change and fetches in the background (every 15 minutes by default).
- **Notifications about new commits** (optional, off by default): when a background fetch finds commits you haven't pulled, Hoot says so, one repository or a summary of several. Click it to see them. Groups can turn it on or off for their repositories.
- **Groups and pinning** for when the list gets long.
- **Open in** your editor, Terminal or Finder.

Hoot runs your own `git`, so your SSH keys, credential helpers, hooks and `pull.rebase` settings work as they do in Terminal.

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
| ⌘W | Close the active graph or Settings window |
| ↑ ↓ | Move between repositories, their files and their commits |
| Return or Space | Expand or collapse a repository or incoming commits; on a file, show or hide its diff; on a commit, its details |
| Tab, then ⇧↑ ⇧↓ | From the file whose diff shows: go into its lines and select some (⌘A selects all) |
| Tab, then ↑ ↓ and Return | From the commit whose details show: go into its files and open one's diff |
| ⌘C | Copy the selected lines |
| ⇧Tab | Back from the side panel to the popover |
| ⌥⌘M | Suggest a commit message for the selected files |
| ⌘↩ | Commit, from the commit message |
| ⇧⌘↩ | Commit and push |
| ⌘R | Refresh every repository |
| ⌘, | Settings |
| Esc | Back from a commit's file to the commit, close the side panel, then clear the search, then collapse, then close |
| ⌘Q | Quit Hoot |

Right-click the owl for Settings…, Check for Updates… and Quit Hoot.

## Updates

Hoot checks [Releases](https://github.com/YuLiangGoh/hoot/releases) once a day and tells you when there's a new version, in Settings → General and in the owl's menu. To update, download the new version and replace Hoot in your Applications folder. You can turn the check off in Settings → General.

## Privacy

Everything Hoot does happens on your Mac, unless you choose Claude for Suggest Message (below). It has no account, no analytics and no telemetry.

Hoot connects to the network in these ways:

- **Git**, to your own remotes: background fetches (you can change how often, or turn them off, in Settings → Git & Refresh) and the pulls and pushes you ask for.
- **The update check**: once a day, it asks GitHub for the latest release of Hoot. Turn it off in Settings → General.
- **Pull request status**, only if you turn it on for a site in Settings → Accounts: it asks that site about your repositories' current branches when the popover opens (at most once a minute each), after a push, and with each background fetch. It only reads, except when you choose Add Key to a site, which uploads your SSH public key to your account there. It uses the token of your signed-in `gh` or `glab`, or a personal access token you paste, which is kept in your Keychain.
- **Suggest Message with Claude**, only if you choose Claude in Settings → Commit Messages and add your own API key: each time you press Suggest Message, Hoot sends Anthropic the diff of the files selected for the commit, their paths and line counts, the branch name and the last 10 commit subjects. Nothing is sent before that. Files that look like secrets (`.env` files, keys, certificates, encrypted files, or anything marked `hoot-private` in `.gitattributes`) are never sent, not even their names; binary and generated files go as line counts only. The key is kept in your Keychain. With On This Mac, the suggestion is written by Apple's on-device model and nothing leaves your Mac.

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
make icon     # redraw the app icon from scripts/gen-app-icon.swift
make gallery  # open the debug design gallery (every component, Light and Dark)
make demo     # open the popover with fixture repositories (SCENARIO=mixed|clean|empty|loading|edge|stress|groups|graph|merge)
make release  # build build/Hoot.zip: universal, ad-hoc signed, as published in Releases
```

The pictures in `screenshots/` come from `ScreenshotUITests`, attached to its test results. They're taken over a plain backdrop, so nothing else on your Mac shows.

`Hoot.xcodeproj` is generated from `project.yml` and isn't committed. Run `make project` after changing `project.yml` or adding files.

Branches: `main` holds releases; work happens on `develop`.

To release: set `MARKETING_VERSION` (and bump `CURRENT_PROJECT_VERSION`) in `project.yml`, merge to `main`, and push a tag such as `v0.1.3`. The Release workflow builds Hoot.zip and attaches it to a draft release; write the notes and publish it. Hoot's update check compares the tag with its own version.

## Licence

MIT. See [LICENSE](LICENSE).
