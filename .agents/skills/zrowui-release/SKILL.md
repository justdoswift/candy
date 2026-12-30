---
name: zrowui-release
description: Release a zrowui app for macOS and let it update itself. Covers zrowui release, latest.json and changelog.json of a channel, deltas from release to release, release notes, build numbers, signing of helpers, and the parts of pkg/pack an app uses to look, load, check and exchange itself. Use when packing a release, writing an updater, or when an update is refused or loads too much.
---

# Release and self-update

## Make a release

```bash
zrowui release --config zrowui.pack.json --channel canary --notes notes.md --dmg --notarize   # into dist/
zrowui release … --upload                                                                     # and to the server of "remote"
```

Try it first with `--ad-hoc --out <folder>`: no certificate, no upload. `--build-num` sets the build; without it a release takes the one before plus one.
`--version` goes before the version of the config, for example
`0.2.0-canary.1a2b3c4`. Use one source of numbers for a channel, for example `git rev-list --count HEAD`: a build is newer only when its number is higher.

Keep `stdout` for the JSON result. Follow `stderr` for timed stages, a reminder every 30 seconds during a long step, sizes, skipped deltas and uploads. `--verbose` adds details without printing command arguments or child output in progress messages. `--quiet` hides progress, not errors.

| File of a channel | Has |
| --- | --- |
| `latest.json` | the newest build, the whole archive, the DMG, and up to 32 delta links (`chain_v2` when present, otherwise `chain`) |
| `changelog.json` | version, build, day and `--notes` of every release (each at most 4 KB) |

An app that is five releases behind loads five deltas and applies them in order. The tool needs the release before to make a delta: it is kept in
`.zrowui-pack/` beside the config. On a machine without that folder the release has no delta and the changelog starts anew, so make all releases of a
channel in one place.

On Apple Silicon the CLI also tries HDiffPatch + Zstd for changed app files of 64 KiB to 64 MiB. No separate tools are needed. Use
`parse_channel_app` and `way_from`, not a hand-parsed `chain`: the latter stops before a patch that needs the new decoder. Older clients get the
whole archive instead. Component updates keep the original format.

The disk image has one name in a channel (`…/canary/Zrow-Code-Canary.dmg`), so a link to it always gives the newest.
Its window shows an arrow to Applications and "Drag to Applications to install". For a picture of your own set `"background": "path.png"` in `dmg`:
`window_width` x `window_height` at 2x with 144 DPI, light under the icon names (Finder writes them in black, in the dark theme too) and white at the
edges (so a larger window shows no seam).

`"keep": 5` in `updates` keeps the server small: one disk image, one whole archive and the deltas of the five newest releases. What older ones left is
deleted after the new `latest.json` is up. A program that file still names, because it has not changed since, stays. Only what the tool put there itself
goes (`published.json` in `.zrowui-pack/`), and a refusal of the server does not fail the release: the next one tries again. The changelog keeps every
release. An app further behind loads the archive. Without `keep` everything stays.

The digest in `sha256_resource` is of the **signed** helper. A helper that did not change keeps its signature, so its bytes and the delta stay small.

| From the environment | For |
| --- | --- |
| `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` (or `AWS_…`) | `--upload` |
| `R2_ENDPOINT`, `R2_BUCKET` | where the config names no `remote.endpoint` or `remote.bucket` |
| `NOTARY_KEYCHAIN_PROFILE`, or `NOTARY_APPLE_ID` + `NOTARY_TEAM_ID` + `NOTARY_PASSWORD` (or `APPLE_…`) | `--notarize` |
| `SIGN_IDENTITY` | the certificate |

What is missing is said before anything is built.

## An app that updates itself

The app loads the files; `pkg/pack` does the rest and touches no network. In a lane (see `zrowui-lane`):

```blood
let a = zrowui_pack.parse_channel_app(latest_json)?              // .None: the channel has no app yet
let files = zrowui_pack.AppFiles.read(app_path)?
if a.way_from(installed_build) is .Some(links) {
    for l in links { files = (move files).after(l, load(l.url))? }
} else { files = zrowui_pack.AppFiles.of_archive(a, load(a.full_url))? }
let staged = zrowui_pack.staged_path(app_path)
files.write(staged)?
zrowui_pack.check_staged(staged, zrowui_pack.signed_as(app_path)?, a.build)?
```

`changed_helpers(app_path, staged)` names the programs that are new: ask before a restart ends their work. As the very last step of the process call
`exchange_apps(app_path, staged)` and start the app again; delete `staged` (now the old version) at the next start.

- When a delta does not fit, load the whole archive. Never write into the app that runs.
- `check_staged` refuses another identifier, another team and another build. An app of another channel with its own identifier is another app.
- An app on a disk image, or moved by macOS to a read-only place, cannot exchange itself: offer the DMG.
- Windows has no exchange of folders in one step yet, and `release` packs apps for macOS only.
