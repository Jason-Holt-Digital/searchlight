# Releasing searchlight

Use this to publish a new `searchlight` version to pub.dev and, when they
need it, the companion packages that depend on it. Publishing cannot be
undone; read `bad-release.md` before you start.

## 1. Pick the version

The package is below 1.0, so a breaking change bumps the minor version
(0.4.2 to 0.5.0) and anything else bumps the patch (0.4.2 to 0.4.3). A
breaking release adds a migration table to `README.md`, as 0.4.0 did.

## 2. Open the release PR

In a worktree from `origin/main`, change three files in one commit titled
`chore: release searchlight X.Y.Z (CHANGELOG, version)`:

- `pubspec.yaml`: `version: X.Y.Z`.
- `CHANGELOG.md`: rename `## Unreleased` to `## [X.Y.Z] - YYYY-MM-DD`.
- `README.md`: the install snippet's `searchlight: ^X.Y.Z`.

Run the checks in `AGENTS.md`, then the publish dry run:

```bash
dart pub publish --dry-run
```

It must end with `Package has 0 warnings.` Open the PR, wait for CI, and
squash-merge it.

## 3. Publish from the merge commit

Publish from a clean worktree at the merge commit, so no local file ends up
in the archive:

```bash
git fetch origin
git worktree add .worktrees/release-X.Y.Z origin/main
cd .worktrees/release-X.Y.Z
dart pub get --no-example
dart pub publish
```

`dart pub publish` lists the files and asks for confirmation. The signed-in
Google account must be an admin of the `jasonholtdigital.com` publisher; run
`dart pub login` first if pub asks.

## 4. Tag and write the GitHub release

```bash
git tag vX.Y.Z
git push origin vX.Y.Z
awk -v v=X.Y.Z '$0 ~ "^## \\[" v "\\]" {f=1; next} /^## /{f=0} f' CHANGELOG.md > /tmp/notes.md
gh release create vX.Y.Z --verify-tag --title vX.Y.Z --notes-file /tmp/notes.md
```

The `awk` line copies that version's CHANGELOG section, which is what earlier
releases used as their notes. Then remove the worktree with
`git worktree remove .worktrees/release-X.Y.Z`.

## 5. Check pub.dev

pub.dev analyzes a new version within a few minutes. Then:

```bash
curl -s https://pub.dev/api/packages/searchlight | python3 -c 'import json,sys; print(json.load(sys.stdin)["latest"]["version"])'
curl -s https://pub.dev/api/packages/searchlight/score
curl -s https://pub.dev/api/packages/searchlight/publisher
```

Expect the new version, `"grantedPoints":160,"maxPoints":160`, and
`{"publisherId":"jasonholtdigital.com"}`. Fewer points means pub.dev found a
problem; the package's Scores tab on pub.dev says which.

## 6. Release the companion packages

Each companion is its own repository and resolves `searchlight` from
pub.dev, so publish in dependency order and wait for each version to appear
on pub.dev before the next:

1. `searchlight`
2. [`searchlight_pdf`](https://github.com/Jason-Holt-Digital/searchlight_pdf)
3. [`searchlight_semantic`](https://github.com/Jason-Holt-Digital/searchlight_semantic)
   (depends on both above)

[`searchlight_highlight`](https://github.com/Jason-Holt-Digital/searchlight_highlight)
and
[`searchlight_parsedoc`](https://github.com/Jason-Holt-Digital/searchlight_parsedoc)
depend only on `searchlight`. A patch or additive release needs nothing from
them, because their `^0.4.0` constraint already allows it. After a minor
(breaking) release, release each one with the new constraint.

In each companion, set `searchlight: ^X.Y.Z`, delete any
`dependency_overrides` that pointed at a git or path copy of searchlight,
run its checks and `dart pub publish --dry-run`, then follow steps 3 to 5
there. `searchlight_pdf` also has `dart run tool/release_check.dart`, which
fails while an override remains or the required searchlight version is not
on pub.dev.

`example/` uses `searchlight` by path and is not published.
