# A bad searchlight release

Use this when a published version breaks users: it fails to resolve,
crashes, returns wrong results, or breaks the API without a minor bump.
pub.dev never deletes a version, so the choice is between fixing forward and
retracting.

## Fix forward (the default)

For a bug in the code, publish a fixed version:

1. Fix it on `main` with a test, and describe the fix under `## Unreleased`
   in `CHANGELOG.md`.
2. Release the next patch version with `releasing.md`.
3. Users on `^X.Y.Z` get the fix with `dart pub upgrade`.

## Retract (within 7 days of publishing)

Retract when publishing a newer version cannot help, mainly a missing or
too-loose dependency constraint: the version solver can keep picking the bad
version whatever comes after it. A retracted version stays listed under
"Retracted versions" with a RETRACTED badge, and new resolutions skip it.
Apps that already have it in `pubspec.lock` keep it until they upgrade.

1. Sign in to pub.dev with a Google account that is an admin of the
   `jasonholtdigital.com` publisher.
2. Open <https://pub.dev/packages/searchlight/admin> and retract the
   version. There is no `dart pub` command for this.
3. Restoring is possible from the same page within 7 days of retracting.
4. Publish a fixed version if users need one, and note the retraction in
   that version's CHANGELOG entry.
5. Check: `curl -s https://pub.dev/api/packages/searchlight` lists the
   version with `"retracted":true`.

After 7 days only fixing forward is possible. See
[Retract a package version](https://dart.dev/tools/pub/publishing#retract)
for pub's rules.

## Companion packages

If a companion was published against the bad version, check whether its
constraint still lets users resolve it. A companion whose lowest allowed
`searchlight` version is retracted needs its own release with a raised
constraint.
