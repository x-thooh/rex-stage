# RexStage (`rex-stage` CLI) for coding agents

RexStage gives each Rex tab a native, zero-flicker, multi-tab WebKit Stage pane
for **Web pages, local HTML reports, offline Markdown (Mermaid/KaTeX/highlight),
Images (with Before/After Diff), Videos/Audio (HTTP 206), PDFs, and Remote
Stage Hub viewing on iPhone/iPad/remote Macs**. Print this guide at any time
with `rex-stage skill`. A `rexweb` compatibility symlink is also installed.

## Install

Requirements: macOS 14 or later, Rex with a working `rex` command, and `jq`
(plus Xcode command line tools only if building from source).

```sh
curl -fsSL https://raw.githubusercontent.com/x-thooh/rex-stage/main/install.sh | sh
```

The script asks no questions, downloads a prebuilt macOS release (or builds
from source automatically), migrates any legacy `~/.rexweb` config safely, and
ends with `rex-stage doctor`.

## Check it

```sh
rex-stage doctor        # one line per check; exits 1 if any check fails
rex-stage update        # update to latest release (--check to inspect)
```

## Use it

`rex-stage open <TARGET>` automatically reuses the stage pane belonging to your
current Rex tab (opening a new tab, or focusing an existing tab if the same
URL/file is already open). Relative local paths are automatically resolved. Pass
`--new-pane` if you explicitly need a second side-by-side stage pane.

Always keep the ID that `open` prints and pass it with `-b`. Without `-b`,
commands act on the most recently used stage pane, which may belong to another
tab or session.

```sh
id=$(rex-stage open --focus=false localhost:3000) || echo "load failed: see stderr"
rex-stage open --focus=false ./report.html   # adds/focuses a tab in the same pane
rex-stage open --focus=false ./ROADMAP.md    # offline Markdown + Mermaid + KaTeX
rex-stage diff ./before.png ./after.png      # images: interactive Before/After split slider
rex-stage diff ./old.ts ./new.ts            # code/text: opens `openidea diff` (OpenIDEA)
rex-stage remote [-b "$id"] [--url-only]     # open Remote Stage Hub on iPhone / remote Mac
rex-stage context -b "$id" --screenshot      # structured Stage context for agents
rex-stage tabs -b "$id"                      # list tabs inside the pane
rex-stage tabs select 1 -b "$id"             # switch active tab (1-based)
rex-stage snapshot -b "$id"                  # numbered controls, then the page text
rex-stage click -b "$id" e3                  # refs last until the next snapshot
rex-stage type -b "$id" --submit e1 'hello'
rex-stage wait -b "$id" --text 'Saved'
rex-stage eval -b "$id" 'document.title'     # prints JSON
rex-stage screenshot -b "$id" /tmp/page.png
rex-stage mode [smart|stage|ask|external]    # view or change default Cmd+Click routing mode
rex-stage close -b "$id"
```

- `open` prints the block ID, then waits for the target. If it fails to load, it
  still prints the ID, writes `Error: ...` to stderr, and exits 1.
- `open` accepts `http`/`https` URLs, bare ports (`3000`), `file://` URLs,
  relative or absolute local file paths (`.html`, `.md`/`.mdx`/`.mmd`,
  `.png`/`.jpg`/`.webp`/`.gif`/`.svg`, `.mp4`/`.mov`/`.webm`/`.mp3`/`.m4a`/`.wav`,
  `.pdf`), and stdin piping (`rex-stage open - --md` / `--html` / `--mermaid`).
  Local files automatically open in their native Stage viewer with live reload watching.
- `remote` opens the mobile-first Remote Stage Hub on any connected remote
  iOS/Tailscale Rex client (using Rex's built-in localhost port forwarding over
  Tailscale). Remote clients require Remote Control enabled in Rex Settings.
- `snapshot`, `eval`, and `screenshot` work even when the pane is on an
  inactive tab or temporarily occluded by a Rex floating layer. `click`, `type`,
  and `press` require the pane to be visible.
- `info --json` prints `{id, session, window_id, kind, target, url, title, loading, visible, occluded, watching, error, tab_count, active_tab, tabs}`.
- Errors go to stderr as `Error: ...`, with exit status 1.

## Needs a person

These commands open a macOS dialog. Don't run them unattended:

- `rex-stage links on` / `links off` (default browser confirmation)
- `rex-stage html-links on` / `html-links off` (default `.html` handler)
- `rex-stage route <group> on|off` (per-type file handler registration)
- `rex-stage cookies import` (Keychain prompt for "Chrome Safe Storage")

## When something breaks

1. Run `rex-stage doctor` and fix what it reports.
2. Restart RexStage: `pkill -x RexStage`. Panes reconnect within 2 seconds and
   restore all open tabs from `~/.rex-stage/state.json`.
3. Read what the pane itself says: `rex capture -b "$id"`.
4. Force reinstall or rebuild from source: `rex-stage update --force` (or `rex-stage update --from-source`).

## How it talks

RexStage listens on `127.0.0.1:18802`.
- **Control plane**: POST requests with JSON and an `x-rex-stage-token` header
  (legacy `x-rexweb-token` also accepted) holding `~/.rex-stage/token` (`0600`),
  strictly limited to `127.0.0.1` / `localhost`.
- **Media / Remote plane**: Read-only GET requests under `/m/<mediaToken>/...`
  using a separate token stored in `~/.rex-stage/media-token` (`0600`) that
  never grants control-plane access.
