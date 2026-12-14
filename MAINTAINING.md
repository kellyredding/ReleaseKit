# Maintaining ReleaseKit

## The boundary

ReleaseKit names no app, no person and no person's tool, and no device a key
might come from: it talks only to GitHub and the machine's own disk. Every
name an app has is a setting or a hook the app supplies, which is what lets
any app take it and keeps the repository fit to open. `bin/check-boundary`
refuses the names it knows in every file and file name, and `swift test` runs
it with its own test. The only exceptions are this repository's URL in
`README.md` and here, and the `Copyright` line of `LICENSE`.

A new piece that seems to need an app's name needs a setting or a hook
instead, named generically and documented in `README.md`.

## What an app takes

- **The scripts**, vendored by tag: `bin/vendor APP vX.Y.Z` copies that tag's
  `scripts/` and `test/installer` into `APP/vendor/ReleaseKit/`, and the app
  commits them. Its own checks run `vendor/ReleaseKit/bin/check`. An app with
  an assembled installer edits `install.app.sh` and runs
  `vendor/ReleaseKit/bin/assemble`; one that keeps its own `install.sh` says
  `installer=own` in its `releasekit.conf`.
- **`ReleaseUpdate`**, pinned exactly by URL:
  `.package(url: "https://github.com/kellyredding/ReleaseKit.git", exact: "X.Y.Z")`.

Each app moves to a new release on its own schedule, scripts and package
together, and only when it wants what the release brings.

## Testing a change in an app before releasing

- **Scripts:** commit the change on a branch here, tag it locally with a
  throwaway tag (`v0.0.0`, deleted afterwards, never pushed), and run
  `bin/vendor APP v0.0.0` into the app's working tree. Run the app's checks
  and its installer test there, then restore its `vendor/ReleaseKit/` and
  `install.sh` from its own history. Never commit a working copy vendored
  from a throwaway tag: `VERSION` would name a tag no one can fetch.
- **`ReleaseUpdate`:** point the app's package at this checkout with a
  `path:` dependency, build and test it there, then restore the `url:` and
  `exact:` form. Never commit the `path:` pin.

## Releasing

Releases are tags only; there are no GitHub releases.

1. `swift test` passes from the repository root.
2. Commit to `main` and push.
3. Point the README at the new version in a commit of its own,
   `docs(readme): point the installation example at X.Y.Z`: the status line
   and the `exact:` example. Its body says why the bump is major, minor or
   patch. It lands before the tag, because a tag is immutable once anything
   has vendored or resolved it.
4. Tag that commit with a lightweight tag `vX.Y.Z`, push the tag, and confirm
   with `git ls-remote --tags origin vX.Y.Z`.

A minor release brings new surface or behaviour an app notices: a new hook, a
new setting, a change in what a core refuses. A patch is a fix with neither.
While the major version is zero, a minor release may also break an app, and
says how in its README commit.

## Rules the code can't show

- A core never calls a hook in an `if`, a `||` or a `&&`: bash ignores `set -e`
  inside a function called that way, so a hook's failing command would pass
  silently. `release-core.sh` and `package-core.sh` call hooks bare, or in a
  subshell with `set +e` around it to read the status.
- A key source's status is never remapped on its way out of `sign.sh`,
  `bin/package` or `bin/release`.
- `test/installer` and everything under `scripts/` reach apps by vendoring, so
  each must run from `APP/vendor/ReleaseKit/` as well as from here.
