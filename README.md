# QuotaSwap

A macOS menu bar app for people who use more than one Claude account in the Claude desktop app.

**Website:** [quotaswap.taotao.au](https://quotaswap.taotao.au), with a clickable preview of the menu.

- **One-click account switching.** No signing out, no browser sign-in. QuotaSwap keeps a local snapshot of each account's login and swaps them.
- **Your Code sessions follow you.** The desktop app keeps a separate Code session list per account. QuotaSwap merges those lists every five minutes and when you switch, so every account shows every session, with its full history.
- **The `claude` command switches too.** Switching also signs the `claude` command in Terminal in to the same account. Each account signs in to it once (`claude auth login`), and QuotaSwap keeps that sign-in from then on.
- **Usage for every account, with pace.** Each account shows its 5-hour and weekly usage and when each resets. A tick on the bar marks how much of the window has passed. The bar turns red when you are using faster than the clock, yellow when you are on pace, and green when you are behind it.
- **Git history beside your Code chat.** QuotaSwap adds a Git history button above the prompt in Claude Code. It opens a pane next to the chat with your uncommitted changes at the top and the project's commits below: click a commit for its message and changed files, click a file for its diff. Untick **Show Git history button in Claude** in the menu and the button leaves every open session within seconds.

The menu bar shows the signed-in account's 5-hour and weekly usage as two small bars, each with its percentage and a tick for the time passed. A bar turns orange when you are using faster than the clock and red when the limit is used up.

Not affiliated with or endorsed by Anthropic. Use it within Anthropic's terms for your plans.

## Install

Requires macOS 13 or later. Builds are notarized and universal (Apple silicon and Intel).

```bash
brew install --cask hellotaotao/tap/quotaswap
```

Or download the DMG from [Releases](https://github.com/hellotaotao/QuotaSwap/releases).

## Getting started

1. Sign in to Claude as usual, then open QuotaSwap from the menu bar and click **Save this account**.
2. Click **Add account…**. Claude restarts at its sign-in screen, and the account you just saved stays saved.
3. Sign in to your other account in Claude, then click **Save this account** in QuotaSwap again.
4. From now on, click **Use account** next to any account to switch.

To have QuotaSwap start when you log in, tick **Open at login** in its menu.

If you use the `claude` command in Terminal, sign each account in to it once. When the command uses a different account from Claude, the QuotaSwap menu says so and **Sign in in Terminal…** opens `claude auth login` with the email filled in. QuotaSwap picks the sign-in up the next time you open its menu, and from then on **Use account** switches the command too. Untick **Switch the claude command too** to keep the command on one account.

The first time QuotaSwap reads usage, macOS asks whether it may use the "Claude Safe Storage" keychain item. QuotaSwap needs it to decrypt Claude's session cookie on your Mac. Choose **Always Allow** so you are not asked again.

Use **Add account…** rather than Claude's own **Log out**. Logging out may revoke the saved login on Anthropic's side, and you would have to sign in and save that account again.

## How it works

QuotaSwap relies on undocumented details of the Claude desktop app. That is why it runs a self-check before every change.

| What | Where |
|---|---|
| Login snapshot per account: the OAuth token cache from `config.json` and the `Cookies` database, both still encrypted by Claude | `~/Library/Application Support/Claude-accounts/` (readable only by you) |
| Code session lists, one per account | `~/Library/Application Support/Claude/claude-code-sessions/` |
| Session transcripts, shared by all accounts | `~/.claude/projects/` |
| A copy of each account's sign-in to the `claude` command | Your login keychain, item "QuotaSwap: claude command sign-in" |
| The `claude` command's current sign-in: the `claudeAiOauth` entry only. Sign-ins to MCP servers in the same item are left as they are. | Your login keychain, item "Claude Code-credentials" |
| The `claude` command's account details (`oauthAccount`). The rest of the file is left as it is. | `~/.claude.json` |
| The Git history mod and its on/off switch (`git-history.json`) | `~/.claude/plugins/marketplaces/quotaswap/` |
| Two entries that load the mod: the `quotaswap` marketplace and the `git-history@quotaswap` plugin. The rest of the file is left as it is. | `~/.claude/settings.json` |

**Switching** quits Claude, saves the current account's latest login (tokens rotate, so the snapshot is refreshed every time you leave an account), merges the Code session lists, restores the target account's login, and reopens Claude. Running chats and Code sessions stop when Claude quits; QuotaSwap asks before it does that.

**Between switches**, the menu bar app copies new, changed and deleted Code session entries to your other accounts' lists every five minutes. It doesn't write to the signed-in account's list, so Claude stays open.

**The `claude` command** can't share a sign-in with the desktop app: refreshing a token retires the one before it, so each would keep signing the other out. So each account signs in to the command once, separately. Whenever you open the menu, QuotaSwap copies the command's current sign-in into its own keychain item for that account, which keeps refreshed tokens. A switch puts the target account's copy back. `claude` sessions that are already running move to the new account the next time they renew their sign-in; new ones start on it. QuotaSwap reads and writes these keychain items with `/usr/bin/security`, the same tool Claude Code uses, so macOS doesn't ask for permission.

**Usage** comes from the same endpoint claude.ai uses for its usage page, called with each account's saved session cookie. Nothing is refreshed or rotated, so checking usage never invalidates a saved login.

**Git history** is a Claude Code mod that ships inside QuotaSwap. At launch QuotaSwap copies it to `~/.claude/plugins/marketplaces/quotaswap/` and adds it to Claude Code's settings, so it loads the next time a session starts. The menu checkbox only rewrites a small switch file there, which the mod reads every five seconds, so sessions that are already open follow it without a restart. If you delete QuotaSwap, the mod notices the app is gone and hides the button. To remove the mod itself, run `claude plugin uninstall git-history@quotaswap` and `claude plugin marketplace remove quotaswap`. The checkbox is hidden on Macs without Claude Code (no `~/.claude` folder).

**Self-check.** Before any change, QuotaSwap verifies that Claude's config fields, cookie database and session index still look as expected. If a Claude update changes them, switching is disabled and the menu explains which check failed. Nothing is written in that state.

**Privacy.** Everything stays on your Mac. The only network requests are the usage requests to claude.ai. There is no telemetry.

## Command line

The Homebrew cask also installs a `quotaswap` command:

```text
quotaswap list                 saved accounts, * marks the signed-in one
quotaswap usage                5-hour and weekly usage of every saved account
quotaswap doctor               check the Claude internals QuotaSwap relies on
quotaswap use ACCOUNT          switch Claude to ACCOUNT (name, email, or a unique prefix)
quotaswap save [NAME]          save the signed-in account
quotaswap add                  sign Claude out locally to add another account
quotaswap rename OLD NEW       change a saved account's short name
quotaswap sync [--dry-run]     merge Code session lists across accounts
quotaswap sync --background    update the other accounts' lists without closing Claude
quotaswap autostart [on|off]   show or change whether QuotaSwap opens at login
quotaswap git-history [on|off] show or change the Git history button in Claude Code
quotaswap claude-command       which account the claude command in Terminal uses
quotaswap claude-command ACCOUNT    sign only the claude command in to ACCOUNT
quotaswap claude-command on|off     whether switching accounts also switches it
```

## Uninstall

```bash
brew uninstall --zap --cask quotaswap
```

`--zap` also deletes the saved login snapshots in `~/Library/Application Support/Claude-accounts/`. Claude itself keeps whichever account was signed in last. The copies of `claude` command sign-ins stay in your login keychain; delete them with `security delete-generic-password -s "QuotaSwap: claude command sign-in"`, once per account.

## Build from source

```bash
scripts/build-app.sh      # universal build/QuotaSwap.app; SIGN_ID=- signs ad hoc
scripts/test-fake.sh      # end-to-end tests against a fake Claude directory
```

The tests need `python3` with the `cryptography` package to forge encrypted cookies. They never touch your real Claude data.

## License

MIT
