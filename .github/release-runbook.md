# Release runbook

How `eventful` reaches Hex and gets its tag and GitHub Release. The workflow is
`.github/workflows/release.yml`, run on every push to `master`. It publishes
only when the push is exactly the merge of one `release/<version>` pull request
from this repository into `master`, where `<version>` is the `@version` in
`mix.exs`. Merging that pull request is the publish decision. Every other push
to `master` runs the verify job, which reports "not the merge of a
release/<version> pull request", and publishes nothing.

Pushing a tag by hand publishes nothing: the workflow creates the tag itself
once Hex serves the release. Tags are the bare version (`3.4.0`, not
`v3.4.0`), matching earlier releases and the docs `source_ref` in `mix.exs`.

## Routine release

1. Land the work on `develop` through `feature/*` pull requests.
2. From the updated `develop`, create `release/<version>`: set `@version` in
   `mix.exs` and turn the changelog's `## Unreleased` heading into
   `## <version> — YYYY-MM-DD` with real notes (dated, non-empty).
3. Open the pull request `release/<version>` → `master` and merge it with a
   merge commit, so `master` carries the merge commit the workflow checks and
   tags. Do not use `git flow release finish` and push: a local merge has no
   pull request, so the workflow publishes nothing.
4. Approve the staged release on hex.pm when the run asks (below).
5. Merge `master` back into `develop`.

## What the workflow does

The **verify** job (no environment; `contents: read`, `pull-requests: read`)
runs `.github/scripts/release-merge.sh`. It asks GitHub which pull requests
merged the pushed commit, reading again for up to about 100 seconds while
GitHub has not associated the merge yet. It reports a release only when exactly
one merged pull request has this commit as its merge commit, base `master`, its
head in this repository and head ref `release/<version>`. A release merge then
stops with an error, before anything is uploaded, when:

- the head ref's version is not the `mix.exs` version;
- `CHANGELOG.md` has no non-empty `## <version> — YYYY-MM-DD` section;
- the tag `<version>` already exists at another commit;
- GitHub gives any unexpected answer.

The **hex** job runs only for a release, in the `release` environment, with
`contents: write` and `id-token: write`. It:

1. builds the package and reads what Hex already serves
   (`.github/scripts/hex-release-state.sh`, public endpoint, no credentials);
2. uploads only what is missing with `mix hex.publish --yes --wait` (or
   `mix hex.publish docs --yes --wait`), with no `HEX_API_KEY`: the job's OIDC
   token is exchanged for a short-lived token that can publish only
   `eventful`;
3. waits until Hex serves the package and its docs
   (`.github/scripts/wait-for-hex-release.sh`);
4. creates the lightweight tag `<version>` at the merge commit through the
   GitHub REST API when it is missing (`.github/scripts/release-tag.sh`). A tag
   already at the merge is kept; a tag anywhere else stops the run;
5. creates the GitHub Release with `gh release create --verify-tag` and notes
   from the changelog section, unless it already exists.

`contents: write` is what lets the job's token create the tag and the GitHub
Release. The checkout keeps no credentials; the token goes only to the steps
that call GitHub.

## Hex workload identity and the `release` environment

On hex.pm, a full owner of `eventful` (with two-factor authentication) adds a
workload identity under the package's Settings > Workload identities:

- Repository owner: `zacksiri`
- Repositories: `eventful`
- Workflow: `release.yml`
- Environment: `release`

Keep both names. On GitHub, keep the `release` environment's deployment branch
policy limited to the branch `master`, so no other branch or tag can run a job
in it, and add required reviewers to gate publishing further. The job must not
see a `HEX_API_KEY`: a configured key takes precedence over workload identity.
A successful exchange prints "Authenticated with Workload Identity" in the
publish step.

## Staged publishing

When staged publishing is on for the package, Hex stages each release published
by a workload identity for an owner's approval. `mix hex.publish --wait` prints
the approval URL, which the workflow also raises as a notice and adds to the run
summary, then waits for the approval, renewing its token. It fails if the
release is rejected or expires. Approve the package and docs at the printed URL
(or https://hex.pm/dashboard/staged-releases).

## Hotfixes

A `hotfix/*` pull request merged into `master` publishes nothing. To publish a
hotfix, give the branch that carries it into `master` the name
`release/<version>`, either by naming the hotfix branch that way or by cutting a
`release/<version>` branch from it, with the version bump and dated changelog
section as above. Merge `master` back into `develop` afterwards.

## Concurrency

All runs share the `release-master` concurrency group with
`cancel-in-progress: false` and `queue: max`: one run executes at a time and up
to 100 wait, so an unrelated push to `master` never replaces a waiting release
run. Waiting runs are not guaranteed to start in push order.

## Reruns and recovery

A rerun of the same run is safe:

- it uploads only what Hex does not serve, so if an earlier run's staged
  release is still waiting, approve or reject it first;
- a tag already at the merge is kept;
- a GitHub Release that already exists is left alone.

When a run stops because the tag exists at another commit, find out why before
doing anything: a release never moves a tag. Never use
`mix hex.publish --replace`.

A workflow change cannot be fully proven before a real release merge; check the
first run after any change to this workflow end to end.
