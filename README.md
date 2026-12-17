# Meili Status

**[Download the latest release](https://github.com/ten1seven/meili-status/releases/latest/download/MeiliStatus.zip)** · [Website](https://ten1seven.github.io/meili-status/)

An unofficial macOS menu bar app for keeping tabs on a Meilisearch Cloud account, built the same way as Vercel Status.

- **Menu bar gauge**: the account's estimated cost for the month against a budget you set, or, with no budget, the selected Build-plan project's searches against the 50K included. Accounts with neither (such as resource-based plans) show yesterday's searches against the 30-day average instead, e.g. "↓18%", with no alerts. It turns into a warning sign during a Meilisearch outage, when the instance is unhealthy, or when the gauge passes 100%.
- **Estimated cost**: month-to-date cost across every active project, a tick showing how far through the month you are, a straight-line projection to month end, each project's share, and the selected project's line items (base fee, searches, documents, runtime, storage, bandwidth).
- **Usage this month** for the selected project: searches and documents (against the Build plan's included amounts), bandwidth, storage, chat tokens, and a searches-per-day chart.
- **Instance** (optional, needs a read-only key): health, region, document counts per index, database size, queued tasks, failed tasks in the last 24 hours, and the Meilisearch version.
- **Messages**: open incidents and maintenance from status.meilisearch.com (including the cluster hosting your project), projects that aren't running, free-trial end dates, usage warnings at 75% of included amounts, budget overruns, failed tasks, and API errors.

- **Updates**: Sparkle checks the appcast on the website once a day and installs updates signed with the project's key. A banner in the menu says when one is waiting; Settings has Check for Updates… and the daily-check toggle.

SwiftUI `MenuBarExtra`, macOS 14+, universal (Apple silicon and Intel). The only dependency is [Sparkle](https://sparkle-project.org) for updates.

Not made by, endorsed by or affiliated with Meilisearch. Needs a Meilisearch Cloud account.

## Install

Download `MeiliStatus.zip` from the [latest release](https://github.com/ten1seven/meili-status/releases/latest), unzip it, drag Meili Status to Applications and open it. It's signed with a Developer ID and notarized by Apple.

## Build and run

```bash
xcodegen generate
xcodebuild -project MeiliStatus.xcodeproj -scheme MeiliStatus -configuration Release -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Release/MeiliStatus.app
```

`scripts/package.sh` builds a Release copy into `dist/` and zips it, signed with the Apple Development certificate, for local installs. Signing uses the same certificate and team as Vercel Status, so the Keychain keeps trusting the app across rebuilds. Debug builds and copies run from DerivedData never update themselves.

## Releasing

`scripts/release.sh 1.0.1` bumps the version in `project.yml` (and commits it), builds a universal Release, signs it with Developer ID and hardened runtime (Sparkle's helpers inside out, then the app), notarizes and staples it, checks it with Gatekeeper, and signs the zip for Sparkle. It needs the Developer ID certificate, the `notarytool-profile` notary credential and the Sparkle key (keychain account `meili-status`) on this Mac. `--dry-run` builds and signs the current version without notarizing or committing.

Then add an `<item>` to `docs/appcast.xml` with the printed `edSignature` and `length`, tag the version, upload `build/release/MeiliStatus.zip` to a GitHub release with that tag, and push `main`, in that order so the appcast never points at a missing zip. The website (`docs/`, on GitHub Pages) reads the newest version from the appcast. `swift scripts/render-og.swift` re-renders its social preview image; `docs/img/popup.jpg` and `detail.jpg` are crops of the `--snapshot` render.

The Sparkle private key lives only in this Mac's login keychain. Back it up (`generate_keys --account meili-status -x key.txt`, from `build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin`) and keep it somewhere safe: without it, installed copies can't be updated.

## Multiple accounts

Sign in to as many Meilisearch Cloud accounts as you like (for example one per client) and switch between them from the name at the top of the menu. Every account refreshes in the background, so switching is instant and the switcher shows each one's cost so far this month.

- **Add Account** (in the switcher or Settings) opens Meilisearch sign-in in a private Safari window with no saved cookies, so you can sign in as someone other than the account your browser remembers. *More → Add Using Default Browser* uses your normal browser instead.
- If one login can see projects in several Meilisearch teams, each team gets its own entry in the switcher, so two clients' costs are never added together.
- Budgets and the featured project are saved per entry. Give an account a label (such as the client's name) by editing its name in Settings.
- Signing in again with a login that's already listed refreshes that account instead of adding a duplicate. Lapsed sessions show as "signed out", with a **Sign In Again** button.
- **Other accounts** (under the header) lists every other entry with its gauge percentage: budget used, or included searches for a Build-plan project with no budget. A trend icon marks one on pace to pass its limit, a warning sign one at 90% or more. Click a row to switch. The menu bar icon also shows the warning sign when any account is over 100%.

## Sharing

The export button in the menu footer (the share icon) exports the account on screen, for **this month so far** or **last month** (fetched on demand, since the menu only holds the current month):

- **Save Image… / Copy Image**: a card with the estimated cost, its breakdown, usage against the plan's included amounts, and the searches-per-day chart. It leaves out emails, keys, instance URLs and other accounts, so it's safe to send to a client.
- **Save CSV…**: daily usage for the featured project, then each project's cost line items.

Files are saved to Downloads by default and shown in Finder.

## Notifications

With **Notify when an account nears its limit** on (Settings → Behavior, on by default), every signed-in account is checked after each refresh, and macOS notifications go out when one:

1. is on pace to pass its limit by month end (from the fifth day or so of the month, when projections settle down),
2. reaches 90%, and
3. passes 100%.

Each level fires once per account per month; if usage drops back (say you raise the budget), it can fire again. Clicking a notification switches the menu to that account. **Send Test Notification** checks that macOS is letting them through.

## Setup

1. **Management token.** In the Meilisearch Cloud dashboard, create a personal access token (only team admins can do this today). Open **Settings…** from the menu and paste it. It's stored in the Keychain and used only for GET requests.
2. **Project.** Pick the project to feature. Cost totals always include every active project.
3. **Instance key (optional).** Paste the project's *Default Read-Only Admin API Key* (or any key with `*.get` on all indexes) to unlock the Instance section. Keys are stored per project. Never use the master key.
4. **Budget.** Set a monthly budget to drive the gauge, or leave it at 0 to track included searches.

## Where the data comes from

| Data | Endpoint |
| --- | --- |
| Projects, plan, status | `GET https://api.meilisearch.com/api/v2/projects` |
| Daily usage | `GET /api/v2/projects/{id}/usage?from=&to=` |
| Estimated cost | `GET /api/v2/projects/{id}/cost?from=&to=` |
| Account, regions | `GET /api/v2/me`, `GET /api/v2/regions` |
| Instance health | `GET {project url}/health` (no key) |
| Stats, tasks, version | `GET {project url}/stats`, `/tasks?statuses=failed`, `/version` |
| Platform status | `GET https://status.meilisearch.com/en/index.json` (Better Stack) |

**Caveats**

- The Management API isn't publicly documented. These routes and fields come from the official `meili` CLI (github.com/meilisearch/cli), which generates its client from Meilisearch's private OpenAPI file. Fields may change without notice, so the decoding is lenient.
- Costs are Meilisearch's own *estimate*, per UTC calendar month. Invoices and payment history live only in the Billing tab of the dashboard (Stripe); there's no API for them.
- The API returns prices but not included quotas, so Build-plan allowances (50K searches, 100K documents) are hard-coded from the pricing page.

## Debugging

Render the UI with sample data (no network):

```bash
build/DerivedData/Build/Products/Debug/MeiliStatus.app/Contents/MacOS/MeiliStatus --snapshot /tmp/meili-snapshots
```

Dump the raw Management API responses for the stored token, to check real field names and units (never requests master keys):

```bash
build/DerivedData/Build/Products/Debug/MeiliStatus.app/Contents/MacOS/MeiliStatus --dump /tmp/meili-dump
```

Render the menu from your real accounts (during startup and after switching accounts), printing the model state at each step. Run it against the Release build too, since that's where optimizer problems show up:

```bash
dist/MeiliStatus.app/Contents/MacOS/MeiliStatus --live-snapshot /tmp/meili-live
```

## App icon

The icon is generated, not drawn by hand: `scripts/render-icon.swift` draws the 1024px artwork with CoreGraphics (dark rounded tile with a pink glow, the three-bar glyph from the menu bar, and a usage bar). To change it, edit the script, then render it and resize it into `MeiliStatus/Assets.xcassets/AppIcon.appiconset/`:

```bash
swiftc -O -o /tmp/render-icon scripts/render-icon.swift && /tmp/render-icon /tmp/icon-1024.png
for s in 16 32 128 256 512; do sips -z $s $s /tmp/icon-1024.png --out MeiliStatus/Assets.xcassets/AppIcon.appiconset/icon_${s}x${s}@1x.png; sips -z $((s*2)) $((s*2)) /tmp/icon-1024.png --out MeiliStatus/Assets.xcassets/AppIcon.appiconset/icon_${s}x${s}@2x.png; done
```
