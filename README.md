# CodeBarAI

A macOS menu bar app for developers who work with AI coding tools. It shows how much of your **Claude Code**, **Codex**, **Cursor**, **Kiro CLI** and **Antigravity** limits you have left, keeps an eye on your local Git repositories, and lets you commit and push without leaving the menu bar. It can also write the commit message for you with Apple's on-device model.

<p align="center">
  <img src="Git menubar ai/Assets.xcassets/AppIcon.appiconset/app-icon-256.png" width="128" alt="CodeBarAI icon">
</p>

## Features

### AI usage in the menu bar
- Shows the **percentage left** in each installed provider's main limits, right in the status item:
  - **Claude Code**: 5-hour session and 7-day weekly limits (plus the Sonnet and Opus weekly limits in the detail view)
  - **Codex**: primary (session) and secondary (weekly) windows
  - **Cursor**: Auto and API usage for the current billing cycle, plus the amount spent against your limit
  - **Kiro CLI**: monthly credits used against your plan, plus free-trial and bonus credits when you have them
  - **Antigravity** (Google's app and its `agy` CLI): the quota left for each model family, such as Gemini Flash, Claude Opus and Claude Sonnet, with its reset time. The menu bar shows the first two in the order of Antigravity's model picker
- Finds installed tools on its own and refreshes usage in the background. It backs off after errors and follows `Retry-After` when a provider rate-limits it.
- Connect or disconnect each provider separately.
- **Multiple Claude accounts**: discovers account folders such as `~/.claude-work` and `~/.claude-account-2`, with separate usage, refresh times, and connect/disconnect controls. Add other config folders with **Add Claude Account…** and rename them from their **⋯** menus.
- **Multiple Codex accounts**: discovers Codex home folders such as `~/.codex-work` (each signed in with its own `CODEX_HOME`), with separate usage, limit resets, and connect/disconnect controls. Add folders elsewhere with **Add Codex Account…** and rename them from their **⋯** menus.
- **Organize Menu Bar…** lets you check any combination of accounts and use the arrows to set their order, including Claude, Codex, Cursor, Kiro CLI, and Antigravity. Visibility and order are saved between launches. Multiple Claude or Codex accounts use small numbered badges inside their logos; hover to see their full names. Numbers stay with their accounts when you reorder or hide them.
- If no installed account is selected for display, the status item shows how many files have changed across your repositories.

### Git from the menu bar
- Add any local Git repository. It's watched with FSEvents, so status updates as soon as files change.
- Shows the **five most recently worked on projects**, based on local changes and activity in CodeBarAI. **View more** expands the full list, and **View less** returns to five. Recency is saved between launches. Each row shows the branch, ahead/behind counts and the number of changed files.
- **Commit** or **Commit & Push** in one click (`git add -A`, `git commit`, `git push`).
- **Publish** a branch that has no upstream yet (`git push --set-upstream`).
- Clear warnings for merge conflicts, a detached HEAD, a merge/rebase/cherry-pick in progress, or a branch with no remote.

### Working from several machines
- **Background fetch**: every project runs `git fetch --all --prune` every minute by default, even with the menu closed. Choose 1, 5 or 15 minutes, or turn it off, in **Settings**. Opening the menu also fetches projects not checked in the last 30 seconds, and the refresh buttons fetch right away.
- **Automatic updates**: when a branch has new commits on the remote and none of its own to push, CodeBarAI fast-forwards it (`git merge --ff-only @{upstream}`). Git refuses, changing nothing, if an uncommitted edit touches a file the incoming commits change; the project then shows **Pull** instead.
- **Sync card**: each project shows whether it is up to date, behind (**Pull**), ahead (**Push**), or diverged (**Sync** pulls, then pushes), with the incoming and unpushed commits listed.
- **Pull strategy**: Rebase (default, keeps history linear), Merge, or Fast-forward only. Pulls use `--autostash`, so uncommitted work is set aside and put back.
- **Rejected pushes**: if another machine pushed first, **Commit & Push** and **Push** pull those commits in and push again. You can turn this off in Settings.
- **Conflicts**: a paused rebase or merge gets **Continue**, **Abort** and (for rebases) **Skip Commit**. Each conflicted file has a **Resolve** menu: keep your version, keep theirs, open it in Cursor, or mark it resolved after editing. CodeBarAI won't mark a file as resolved while it still has conflict markers.
- **Stash**: **Stash Changes** from the ⋯ menu, then restore or delete entries later. If an autostash can't be put back cleanly, CodeBarAI tells you, and the stash entry is kept.
- **Branches**: **Switch Branch** lists local branches, plus branches pushed from other machines (`git switch --track`).
- **Sensitive file check**: before committing, CodeBarAI warns you if `git add -A` would include files like `.env`, `id_rsa`, `*.pem`, `*.p12` or `credentials.json`, and asks you to confirm.

### Running servers
- A third section shows local development servers started from Terminal or CodeBarAI, including Node/npm/npx, Bun, Deno, Python, and other common runtimes. It also finds server binaries running inside your added projects.
- Each entry shows its project or folder, runtime, and listening TCP ports. Related npm/npx launcher and child processes are grouped into one entry.
- **Stop** sends a graceful termination request to that server job. **Force Stop** becomes available if it does not shut down. Other terminal jobs and other users' processes are excluded from termination.
- The **⋯** menu opens a local server in your browser or reveals its project folder. The list refreshes every five seconds while the section is active.

### Vercel deployments
- The **Deploys** tab shows the latest deployment of each Vercel project across all your teams: status (ready, building, queued, failed, canceled), production or preview, branch, commit message and age.
- It uses your **Vercel CLI login** (`vercel login`) with no setup, and renews the CLI's short-lived token by running `vercel whoami` when it expires. You can instead save an access token in **Settings**; it's kept in your keychain and only sent to `api.vercel.com`.
- The tab badge counts builds in progress. The list refreshes every 10 seconds while something is building and every minute otherwise, only while the tab is open.
- **Choose Teams…** in the tab's **⋯** menu lets you check which teams to show. Your choice is saved, and teams you join later are shown until you uncheck them.
- Open a deployment, open it in the Vercel dashboard, or copy its URL from the **⋯** menu.

### Commit message generation
- Writes a [Conventional Commit](https://www.conventionalcommits.org/) subject line (`type(scope): summary`) from the changed files and a short excerpt of the diff.
- Uses **Apple Foundation Models** (Apple Intelligence) when it's available. Otherwise it falls back to a local heuristic based on file paths, branch names and diff stats.
- **Nothing leaves your Mac.** No commit message request goes to a third party.

### Jump into your tools
- Open a repository (or one changed file) in **Cursor**.
- Start a **Claude Code** session for the repository in a new Terminal window.
- When multiple Claude accounts are configured, the **Claude Code** button and repository context menu let you choose the account for each new session. Existing sessions keep their account.
- Open the repository in the **Codex** desktop app.
- **Start Server**: finds a `dev`, `start` or `serve` script in `package.json`, works out the package manager (npm, pnpm, yarn or bun) from the `packageManager` field or the lockfile, installs dependencies if `node_modules` is missing, and runs the script in Terminal.
- Open the repository in Finder or Terminal.
- Shows each project's `favicon.ico` next to it in the list, when one exists.

## Requirements

- macOS 27 or later
- Xcode 27 or later (to build)
- Git, either at `/usr/bin/git` (Xcode Command Line Tools) or from Homebrew
- Optional: Claude Code, Codex, Cursor, Kiro CLI and/or Antigravity, signed in with a subscription
- Optional: Apple Intelligence turned on, for on-device commit messages

## Building from source

```bash
git clone https://github.com/luisdanielhj/CodeBarAI.git
cd CodeBarAI
open "Git menubar ai.xcodeproj"
```

1. In Xcode, select the **CodeBarAI** target and go to **Signing & Capabilities**.
2. Pick your own development team and change the bundle identifier to one you own. The project comes with a placeholder.
3. Choose the **CodeBarAI** scheme and press **⌘R**.

The app runs as a menu bar–only agent (`LSUIElement`), so it has no Dock icon. Look for it in the menu bar.

To build from the command line:

```bash
xcodebuild -project "Git menubar ai.xcodeproj" -scheme CodeBarAI -configuration Release build
```

To run the isolated multi-account checks (no live credentials or provider requests):

```bash
bash scripts/test-claude-accounts.sh
```

To check the API list prices used on the Cost screen, including GPT-6.3 Astra's long-context rate:

```bash
bash scripts/test-model-pricing.sh
```

To check Antigravity sign-in parsing and quota parsing on synthetic data (no Keychain reads or provider requests):

```bash
bash scripts/test-antigravity-usage.sh
```

To check server discovery and graceful/forced shutdown using temporary Node servers (requires Node.js):

```bash
bash scripts/test-running-servers.sh
```

To check fetching, pulling, rejected-push recovery, conflict resolution, stash and branch tracking, using a temporary remote and two clones that act as two machines:

```bash
bash scripts/test-git-sync.sh
```

### Using multiple Claude accounts

Each account needs its own Claude Code config directory, as described in [Claude Code's authentication guide](https://code.claude.com/docs/en/authentication#log-in-with-multiple-accounts). For example, sign in to a second account with:

```bash
CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude auth login
```

CodeBarAI discovers `~/.claude-*` folders containing Claude config files. For folders elsewhere, use **Add Claude Account…** and choose the directory used by `CLAUDE_CONFIG_DIR`. Each account's **⋯** menu provides **Rename Account…**, **Show in Menu Bar**, and **Disconnect**. Removing an added account from CodeBarAI leaves its Claude files and Keychain credentials intact; add the folder again to restore it.

Click **Organize Menu Bar…** above the usage cards to show several accounts at once, hide accounts, and arrange them with the arrow buttons. Click **Done** to return to usage. Hiding an account keeps it connected and available in the Claude Code launch picker. Newly discovered accounts are available in the organizer for you to select.

Choosing an account starts Claude with that account's config and Keychain location, clearing inherited API keys, bearer/OAuth tokens, and cloud-provider switches for that new process. Account-specific and managed Claude settings still apply.

### Using multiple Codex accounts

Codex keeps its ChatGPT sign-in, sessions and settings in one home folder, `~/.codex` by default. A second account uses its own folder through `CODEX_HOME`:

```bash
CODEX_HOME="$HOME/.codex-work" codex login
```

Run Codex for that account the same way (`CODEX_HOME="$HOME/.codex-work" codex`), or with an alias. Apps that launch Codex for you, such as T3 Code, can point an extra Codex instance at the same folder. CodeBarAI discovers `~/.codex-*` folders containing `auth.json` or `config.toml` and shows each as its own **Codex · Name** card, named after the folder. A folder with no sign-in yet shows a card that asks you to sign in. For folders elsewhere, use **Add Codex Account…** and choose the folder used by `CODEX_HOME`. Removing an account from CodeBarAI leaves its folder and sign-in intact. The Cost and Tokens screens combine the session logs of every Codex account. The **Codex** desktop app button still opens the app with its own sign-in.

### Using multiple Kiro accounts

Kiro CLI keeps its sign-in in one database. A second account uses its own database through `KIRO_TEST_DB_PATH`, an undocumented Kiro CLI setting that a future release could change. A wrapper script such as `~/.local/bin/kiro-cli-2` keeps it separate:

```bash
#!/bin/sh
export KIRO_TEST_DB_PATH="$HOME/.kiro-account-2/data.sqlite3"
exec "$HOME/.local/bin/kiro-cli" "$@"
```

Sign in with `kiro-cli-2 login`. CodeBarAI discovers `~/.kiro-*` folders containing a `data.sqlite3` and shows each as its own **Kiro · Name** card, named after the folder. Cost and tokens on the cost screens still combine all Kiro accounts, because they share `~/.kiro`.

## Permissions

CodeBarAI is **not sandboxed**, because it needs to run `git` and read your AI tools' local sign-in data. macOS may ask you for:

- **Automation (Terminal)**: to open a Terminal window and run `claude` or your dev server command in it.
- **Keychain access**: only if a tool stores its credentials in the Keychain. The app never opens a Keychain prompt by itself. If access is denied, it shows a message and you can allow access in Keychain Access. Cursor is the exception that asks: its sign-in is encrypted, and the key is read only when you click **Allow Keychain Access**. macOS then asks whether `security` may use `Cursor Safe Storage`; choose **Always Allow**. The key is kept in memory only.

## Privacy and how usage is read

The usage numbers come from your own subscription accounts, using the sign-in data each tool already keeps on your Mac:

| Provider    | Where credentials are read from                                                      | Sent to                                      |
|-------------|--------------------------------------------------------------------------------------|----------------------------------------------|
| Claude Code | Each account's `.credentials.json`, then its own Keychain entry (`Claude Code-credentials` for the default login, or a directory-specific entry for a custom config folder) | `api.anthropic.com/api/oauth/usage` |
| Codex       | `auth.json` in each account's Codex home (`~/.codex`, `$CODEX_HOME`, or an added folder), then Keychain `Codex Auth` | `chatgpt.com/backend-api/wham/usage`         |
| Cursor      | Cursor's local `state.vscdb` (read-only). Cursor 3 encrypts the token there; it is decrypted with the `Cursor Safe Storage` Keychain key, read only after you click **Allow Keychain Access** | `cursor.com/api/usage-summary`               |
| Kiro CLI    | Kiro CLI's local `~/Library/Application Support/kiro-cli/data.sqlite3` (read-only)    | `q.<region>.amazonaws.com/getUsageLimits`    |
| Antigravity | Keychain item `gemini` / `antigravity`, shared by the Antigravity app and `agy` CLI, read through `/usr/bin/security` (no prompt) | `oauth2.googleapis.com/token` to renew, then `cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels` and `:loadCodeAssist` |

- Kiro CLI's access token expires after about an hour. When it has expired, CodeBarAI runs `kiro-cli whoami` (at most once every 10 minutes) so the CLI renews and saves its own token. CodeBarAI never refreshes or writes Kiro's credentials itself.
- Antigravity doesn't save the access tokens it renews, so the saved one is usually expired. CodeBarAI renews it **in memory** with the saved refresh token, using the OAuth client secret read from your installed Antigravity (`language_server` inside the app, or `~/.local/bin/agy`). Google doesn't rotate the refresh token, so Antigravity stays signed in. CodeBarAI never writes the Keychain item.
- Each token is sent **only** to its own provider's usage endpoint. CodeBarAI never saves, logs or forwards it anywhere else.
- Requests use an ephemeral `URLSession` with no cookies and no cache. **Redirects are refused**, so a token can't be sent on to another host.
- A provider's credentials are only read when that provider is enabled. You can disconnect any provider from the usage view.
- Your repository list, Claude and Codex account folder paths and labels, and menu bar account visibility and order are kept in `UserDefaults`. Tokens are held only in memory. There is no analytics or telemetry.
- Running-server discovery reads local process and socket metadata. Server command arguments and environment values are never displayed, logged, persisted, or sent anywhere.

> **Note:** These usage endpoints are not public, documented APIs. Providers can change them without notice, and a provider may then show "unsupported usage response" until the app is updated. CodeBarAI is not affiliated with Anthropic, OpenAI, Cursor, Amazon or Google.

## Project structure

```
Git menubar ai/
├── MyApp.swift                    # App entry point, MenuBarExtra and status item rendering
├── Models/
│   ├── GitStatus.swift            # Status snapshot, file changes, commit/push blockers
│   └── Repository.swift
├── ViewModels/
│   ├── AppModel.swift             # Repository list, refresh scheduling, git actions
│   ├── RepositoryState.swift      # Per-repository observable UI state
│   └── AIUsageModel.swift         # Provider enablement and usage refresh loop
├── Services/
│   ├── GitClient.swift            # Runs git non-interactively (no prompts, BatchMode SSH)
│   ├── ProcessRunner.swift        # Async Process wrapper with timeouts
│   ├── FileSystemWatcher.swift    # FSEvents watcher that ignores routine .git noise
│   ├── AIUsageService.swift       # Reads credentials and fetches/parses provider usage
│   ├── CommitMessageGenerator.swift   # Foundation Models guided generation
│   ├── CommitMessageHeuristic.swift   # Local fallback message builder
│   ├── SensitiveFileScanner.swift # Name-based secret detection before commit
│   ├── DevServer.swift            # package.json script and package manager detection
│   ├── SystemIntegration.swift    # Finder, Terminal, Cursor, Claude Code, Codex
│   ├── ProjectIconLoader.swift    # Finds a project's favicon.ico, with limits
│   ├── RepositoryStore.swift      # Saves the repository list
│   └── GitFailure.swift           # Readable git errors and hints
└── Views/                         # SwiftUI views for the menu bar window
```

Built with SwiftUI and the Observation framework, using Swift concurrency throughout. There are no third-party dependencies.

## Contributing

Issues and pull requests are welcome. Before opening a PR:

- Keep the app dependency-free unless there's a strong reason not to.
- Follow the existing style: small focused types, doc comments that explain *why*, and `nonisolated`/`Sendable` value types for anything that crosses actors.
- If you change credential handling or network requests, describe the privacy impact in the PR.
- Test with at least one real repository, including a failure case (no upstream, conflicts, detached HEAD).

## License

Released under the [MIT License](LICENSE). Copyright (c) 2026 Daniel Juarez.
