# ReleaseKit

Packages, signs, releases, installs and updates a macOS command-line app
through GitHub, for apps whose repositories may be private. An app keeps only
its own names, its build and its checks; ReleaseKit holds the rest:

- **`scripts/`**, the bash cores an app's `bin/package`, `bin/release`,
  `bin/signing-identity` and `install.sh` are built over. An app vendors them;
  nothing is fetched while it builds.
- **`ReleaseUpdate`**, a Swift library for an app's `update` command, which
  installs the latest release (or one by `--version`) through the
  repository's `install.sh`, or packages and installs a checkout with
  `--local`.
- **`RULES.md`**, the rules every app's installer and release keep, and
  **`test/installer`**, which checks an `install.sh` against them in a
  sandboxed `HOME`.

It names no app. Every name an app has (its tool, repository, archive, signing
identity, bundle identifiers) is a setting the app passes in.

## Status

Unreleased. Holds what one or more command-line binaries need: building,
signing each binary, an optional launch agent restarted by the app's own
installer step, and updates. Pin it exactly, and expect breaking changes in
minor versions while the major version is zero.

## Requirements

- macOS 14+ on Apple Silicon, with Xcode's command-line tools
- `gh`, signed in, for releases and installs
- 1Password's `op` for signing with a release identity, unless the app's key
  source hook gets the key another way
- Swift tools 6.0 (language mode 5) for `ReleaseUpdate`

## How an app uses it

### Vendoring the scripts

From a ReleaseKit checkout on a clean tree:

```bash
bin/vendor ~/path/to/app vX.Y.Z
```

copies that tag's `scripts/` and `test/installer` into the app's
`vendor/ReleaseKit/`, with `VERSION` holding the tag and `SHA256SUMS` each
file's checksum, and writes `vendor/ReleaseKit/bin/check`, which the app's own
checks run: it fails, naming the file, when a vendored file isn't the tag's.
The app commits `vendor/ReleaseKit/` as it is and never edits it.

### The installer

`install.sh` is fetched alone (`gh api …/contents/install.sh | bash`), so it
can't load other files. By default bin/vendor assembles it from the app's
`install.app.sh` and ReleaseKit's `install-core.sh`, inside one `{ … }`;
`vendor/ReleaseKit/bin/check` fails when `install.sh` isn't that assembly, and
`vendor/ReleaseKit/bin/assemble` writes it again after an edit to
`install.app.sh`. `install.app.sh` sets the app's names and may define a hook:

```bash
RK_TOOL="example-tool"
RK_REPO="example/example-tool"
RK_ASSET="example-tool-darwin-arm64.tar.gz"
RK_ROOT_DIR="$HOME/.example-tool"
RK_MIN_MACOS=14
# RK_BINARIES="example-tool example-helper"   # default: RK_TOOL

# Called once the install record is written. RK_REGISTER is false under
# --no-register, the sandbox flag; rk_say and rk_step print.
rk_after_install() {
  $RK_REGISTER || return 0
  "$RK_ROOT_DIR/bin/example-tool" service restart | while read -r l; do rk_step "$l"; done
}
```

An app may keep its own `install.sh` instead, as long as it keeps
`RULES.md`; it says so in its settings (below), and bin/vendor then leaves out
`install-core.sh` and assembles nothing. Likewise an app may keep its own
`update` command rather than `ReleaseUpdate`.

### The app's settings

`releasekit.conf` at the app's root, optional, one `KEY=VALUE` a line:

| Setting | Values | Default | What it says |
|---|---|---|---|
| `installer` | `assembled`, `own` | `assembled` | whether bin/vendor assembles `install.sh` or the app keeps its own |
| `wrapped` | `true`, `false` | `true` | whether the vendored `test/installer` holds `install.sh` to `RULES.md`'s rule 1: the whole script inside `{ … }`, so a download cut off partway runs nothing |

### Packaging

The app's `bin/package` sets its names, defines two hooks and sources the
core with its own arguments:

```bash
#!/usr/bin/env bash
root="$(cd "$(dirname "$0")/.." && pwd)"
RK_TOOL="example-tool"
RK_ASSET="example-tool-darwin-arm64.tar.gz"
RK_BINARY_ID_PREFIX="com.example.example-tool"   # each binary: PREFIX.<its name>
RK_MIN_MACOS=14
RK_TOOLS="swift"                                 # beyond the core's own tools
rk_checks() { rk_run_logged specs swift test -c release; }
rk_build() {                                     # prints each binary's path
  rk_run_logged build swift build -c release --product example-tool
  echo "$(swift build -c release --show-bin-path)/example-tool"
}
. "$root/bin/lib/signing.sh"                     # the app's signing settings, below
. "$root/vendor/ReleaseKit/scripts/package-core.sh" "$@"
```

It writes one archive, `RK_TOOL/` holding `bin/<each binary>`, `VERSION` and
`manifest.json`, and its `.sha256`. `--local` allows a dirty tree, `--sign
op|adhoc` picks the signing, `--preflight` checks only the machine and tools.
`test/sample-app` is a whole app built this way.

### Releasing

The app's `bin/release` sets `RK_TOOL`, `RK_REPO`, `RK_ASSET`,
`RK_IDENTITY`, `RK_BINARY_ID_PREFIX`, `RK_MIN_MACOS` and, optionally,
`RK_VERSION_CHECK` (a source file whose `"X.Y.Z"` must match `VERSION`),
defines `rk_release_checks` (every check the release runs) and sources
`release-core.sh` the same way. It refuses, before anything slow, unless the
tree is clean on `main` and pushed, the notes in `release-notes/vX.Y.Z.md`
exist, `gh` is signed in, the tag is free and the signing settings are set;
then runs the checks, packages, verifies the archive (checksum, manifest,
`--version`, system-only links, each binary's signature against the pin), tags
and publishes the release marked latest. A failing check stops it, and is
fixed, never rerun past. Run again after a failure, it finishes what was left.

### Signing

Each release is signed with one self-signed identity, kept in 1Password and
made with `bin/signing-identity create` (over `scripts/signing-identity`). The
app sets the names of the two variables that locate it, set in the
maintainer's own shell profile, and pins its certificate:

```bash
RK_SIGNING_OP_ACCOUNT_VAR=EXAMPLE_TOOL_SIGNING_OP_ACCOUNT   # its value: the op account
RK_SIGNING_OP_ITEM_VAR=EXAMPLE_TOOL_SIGNING_OP_ITEM         # its value: op://VAULT/ITEM
RK_IDENTITY="Example Tool Release Signing"
RK_RELEASE_SHA1="…"   # bin/signing-identity show prints it
```

Signing fetches the identity into a throwaway keychain, checks it is the
pinned one, signs, and deletes the keychain. The login keychain is never used.

## The hooks

Each hook is a bash function the app defines before sourcing a core. Every one
is optional but `rk_checks`, `rk_build` and `rk_release_checks`.

**The release approval hook.** ReleaseKit decides nothing about who may
release; an app that wants a check of its own supplies it:

- `rk_approve DRY_RUN TOOL VERSION` runs before anything else can refuse a
  release, with `DRY_RUN` `true` or `false`. A non-zero return, or an exit,
  refuses it, and nothing is tagged or published. A line it leaves in
  `RK_RECORD_LINE` ends the release description and is the tag's second
  message. Without the hook there is no such check; an app may also set
  `RK_RECORD_LINE` itself before sourcing.
- `rk_app_option OPTION [VALUE]` takes an option the core doesn't know:
  it returns 0, setting `RK_OPTION_TAKES` to 1 or 2 (the option and its
  value), or non-zero when it doesn't know it either.

**The key source hook.** Without it, the identity comes from 1Password at this
machine, with retries while its approval prompt is up. An app that gets the
key another way supplies:

- `rk_key_source SIGNING LABEL WHAT FETCH FILE` sets `RK_KEY_VIA` to `local`,
  having run `FETCH` in this shell (which reads 1Password into `FILE` and the
  password), or `remote`, having written `FILE` itself and set
  `RK_KEY_PASSWORD`. Once it returns 0 the key is the hook's: ReleaseKit
  never reads 1Password again. A non-zero status refuses the signing and
  passes through `sign.sh`, `bin/package` and `bin/release` unchanged, so an
  app's own codes (3 to 6, say, for declined, no answer, refused and
  restarted) reach whoever ran it. The identity is checked against the pin
  whichever way it came.
- `rk_key_done SIGNING signed|failed [MESSAGE]` is called once after a
  `remote` key, with how the signing ended.

## The installer test

```bash
test/installer --install-sh FILE --archive FILE [--pass ARG]... \
    [--expect PATH]... [--keep PATH]... [--version-cmd PATH] [--wrapped true|false]
```

`PATH`s are relative to the sandbox `HOME`. The archive is one the app's
package script wrote, named as the release asset. `--pass` carries the
installer's sandbox flag to every run. Vendored, it reads the app's `wrapped`
setting. It prints one line per check and exits 1 at the first failure,
keeping the sandbox for inspection.

## ReleaseUpdate

```swift
.package(url: "https://github.com/kellyredding/ReleaseKit.git", exact: "0.0.0")
```

```swift
let settings = UpdateSettings(
    command: "example-tool update",
    repository: "example/example-tool",
    assetName: "example-tool-darwin-arm64.tar.gz",
    checkoutMarkers: ["bin/package", "install.sh"],
    installs: "Updates ~/.example-tool and its command in ~/.local/bin."
)
let options = try UpdateArguments.parse(arguments)
exit(await Updater(settings: settings).run(options))
```

## The gate

`swift test` from the repository root runs everything: the specs, the
optimizer sweep (`ast-grep` over every Swift file with the rules in
`Lint/rules/`), `shellcheck` over every script, the script specs under
`test/`, the installer self-test against both stand-ins (`fixtures/example-tool`
and `test/sample-app`), and the boundary (`bin/check-boundary`, which refuses
any app's or person's name). It needs `ast-grep` and `shellcheck`
(`brew install ast-grep shellcheck`).

`MAINTAINING.md` covers changing and releasing ReleaseKit.
