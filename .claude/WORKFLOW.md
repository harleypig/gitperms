# gitperms — workflow

Repo-specific workflow policy. Anything not stated here comes from the global
config; this file records only what is genuinely specific to gitperms.

## Follow-up tracking

**`tracker: github`**

Captured follow-ups become **GitHub issues** via `gh`, not entries in a
planning file. This repo has tracked its work as issues since 2013, and
issues stay its only tracker: there is no planning document and none is
intended (operator, 2026-12-06, [#33][i33]).

## Orchestration policy

**`team-managed: enabled`**

This repo is run under the team-of-roles model: the main-thread session is the
**Project-Manager seat** and dispatches substantive edits to the owning
role-subagent rather than authoring them directly. The norm itself, the
reminder the main session gets when it edits a substantive file directly, and
the exempt set (config/CI, lockfiles, plan files, agent memory, untracked
scratch) are defined in the global config — not restated here.

What *is* specific to gitperms is which file belongs to which seat:

| Path | Owning role |
|------|-------------|
| `handle_metadata` — the Perl tool | backend-developer |
| `setup` and the git hooks (`post-commit`, `post-checkout`, `post-index-change`, `post-merge`, `post-rewrite`) | backend-developer |
| tests | backend-developer |
| `README.md` and the pages under `docs/` | writer |
| `.claude/`, `.github/rulesets/`, hook specs | config-engineer |

The orchestrator keeps planning, review, CI/config wiring, and integration.

This sentinel is read first from the operator's per-repository settings
store, which lives with the global config outside this repository, and only
then from the declaration at the top of this section. That declaration is the
fallback, and it is read from the **working tree**, not the default branch —
so it takes effect as soon as it is on disk, **including on the branch that
adds it**. (Reading the working tree is the deliberate departure from the
auto-merge sentinel, which *is* read from the default branch.)

## Branch protection

`master` is protected in three layers, so that a mistake is caught at the
earliest point that can see it.

1. **Server-side** — the **Protect Master Branch** ruleset. The applied JSON
   at [`.github/rulesets/protect-master.json`][ruleset] is the record of
   *what* is enforced; read it rather than a copy kept in step by hand.
2. **Commit-time** — the `no-commit-to-branch` hook in
   [`.pre-commit-config.yaml`][precommit], which refuses a commit made
   directly on `master`. It is inert in a clone until `pre-commit install`
   has run there, and the `pre-commit` CI job skips it.
3. **Edit-time** — the agent's own branch guard, which refuses an edit made
   on a protected branch. It reads the protected set from that same
   `no-commit-to-branch` hook, so it needs nothing configured here beyond
   layer 2.

**The `ruleset-drift` workflow compares every record with its live ruleset**,
this one and the tag one below. It runs weekly, because a live ruleset can be
changed without a commit, and whenever a record changes. It is not a
required check. Three things follow:

- **Apply an edited record before merging it.** A pull request that edits a
  record is red until that record is live. So agree the change on the pull
  request, apply it as below, re-run the check, and merge once it is green.
- **CI does not compare `bypass_actors`.** GitHub returns that field only to a
  caller with write access to the ruleset, which the job's token does not
  have, so the job's log says the field was not compared. A bypass added to a
  live ruleset shows only when an administrator runs the script:

  ```bash
  .github/rulesets/check-live.sh harleypig/gitperms
  ```

- **A default GitHub fills in is not drift.** Reading a ruleset back shows
  fields such as `do_not_enforce_on_create: false` that the record leaves
  out. The script treats the two as equal.

What the JSON cannot say — the repo-specific reasoning:

**The required checks are exactly `perlcritic` and `tier1`.** Each is a job
name in `.github/workflows/ci.yml`, which is what GitHub Actions reports as
the check context, and both have run green on `master`. The `pre-commit` job
in the same file is not required, so GitHub does not stop a merge when it is
red. Tier 2 (the Perl version matrix) and tier 3 (the privileged container)
have runners but no tests yet and therefore no job, so they contribute **no**
context — do not require one for them until they do.

A required check that never reports blocks every merge, and with
`bypass_actors: []` there is no escape short of editing the ruleset through
the API. That is why the house template's inherited check list was never
adopted, and why a new check is added here only after it has gone green on
`master`. For the same reason **a check that runs only when certain paths
change is never made required**: every pull request that touches none of
those paths would wait on it forever.

**Each check is pinned to the GitHub Actions app** (`integration_id` 15368,
read from the check runs on `master`), so a status of the same name posted by
anything else does not satisfy it. If CI ever moves off GitHub Actions, the
pin must move with it or the check never arrives.

**A pull request need not be up to date with `master` before it merges**
(`strict_required_status_checks_policy: false`). Merges are squash-only and
several branches are often open at once; the strict policy would make every
merge send every other open branch back for an update and a fresh CI run.
Setting it to `true` and re-applying reverses that.

To change the ruleset, edit the JSON and re-apply it. Plain `gh` uses the
stored OAuth credential, which has the admin rights this needs:

```bash
gh api repos/harleypig/gitperms/rulesets/20078758 \
  --method PUT --input .github/rulesets/protect-master.json
```

## Tag protection

Release tags are protected server-side by the **Protect Release Tags**
ruleset, beside the branch one. The applied JSON at
[`.github/rulesets/protect-tags.json`][tag-ruleset] is the record of *what* is
enforced. The `ruleset-drift` check covers it too. As with the branch ruleset,
CI does not compare `bypass_actors`, and an edited record is applied before it
is merged (*Branch protection*, above).

**Why it exists.** A tag here is a distribution artifact. People install by
checking out a release tag and running its `setup`, which copies that tag's
`handle_metadata` and hooks into their repository. Deleting or moving a tag
would change what an install pinned to it gets, with nothing to show the
change. Support for installing through the pre-commit framework is planned
([#72][i72]), and its users would pin `rev:` to a tag in the same way. The
ruleset turns *a pushed tag is never moved* (`CONVENTIONS.md` *Versioning &
tagging*) from a convention into a refusal.

What the JSON cannot say — the repo-specific reasoning:

**It covers `refs/tags/v*`, and nothing else.** The pattern is matched with
`fnmatch`, and `*` does not cross a `/`, so `v0.1.0` is covered and the
lightweight `end_refactor` tag from before any convention is not, which
leaves it as it is. Any other tag beginning with `v` is covered too, and
cannot be deleted once pushed, so a scratch tag never takes that prefix.

**A matching tag cannot be deleted, force-pushed, or re-pointed.** The
`deletion` rule blocks deletion, `non_fast_forward` blocks a force push, and
`update` blocks any push to a matching tag that already exists, which is
what stops a tag being moved to another commit whatever that commit's
ancestry. `update_allows_fetch_and_merge` is `false` because it describes a
branch pulling from its upstream, which a tag never does.

**Creating a new `v*` tag is deliberately open.** Tags are cut by pushing
them, by the maintainer and by an agent running the **release-tag** skill,
so the ruleset carries no `creation` rule. Adding one would refuse every
release.

**No one bypasses it** (`bypass_actors: []`), matching the branch ruleset.
A wrong tag is never fixed by moving it: the mistake gets a new tag
(`CONVENTIONS.md` *Versioning & tagging*), so there is no legitimate
operation for a bypass to allow. Undoing a tag therefore means editing the
ruleset through the API first, and that cost is the point.

To change the ruleset, edit the JSON and re-apply it by its id, read from
`gh api repos/harleypig/gitperms/rulesets`:

```bash
gh api repos/harleypig/gitperms/rulesets/<id> \
  --method PUT --input .github/rulesets/protect-tags.json
```

## Merge and task autonomy

**`auto-merge: enabled`**

**`resolve-task: autonomous`**

Both are the operator's grant (operator, 2026-12-06, [#11][i11]). An agent
merges its own pull request once the required checks are green, without
asking first, and starts a trivial or small task without the ask that
otherwise comes before the work. Anything unclear or not green still stops
and asks. So does any task larger than small, except a medium one that the
trial at the end of this section covers.

What makes this safe here is *Branch protection* above: `master` requires
`perlcritic` and `tier1`, so a red run still stops a merge, and every merge
obeys the ruleset whether or not anyone was asked. The repository deletes
head branches on merge, which merging this way relies on.

Both are read first from the operator's per-repository settings store and
then from these lines **on the default branch**, never the working tree, so
the change that adds a line does not get its autonomy: it applies from the
next pull request.

**A medium-task trial is also running, until 2027-01-15** (operator,
2026-12-22, [#58][i58]). It is declared in the operator's per-repository
settings store, not here. While the trial is open, a medium task may start
without the ask, but only if it meets every one of the trial's criteria.
Among them, the task's approach must be settled in the issue, and the task
must be easy to reverse, stay within one area, and change nothing that can
refuse work. The full criteria, and what closes the trial early, are in the
global config. Any other medium task, and every large one, still stops and
asks.

The `resolve-task` line above stays as the fallback, so while the trial runs
the store and this file differ on purpose. From 2027-01-15 the store's value
means the same as that line.

## Deferred work — decided, tracked, not forgotten

Each row is a deliberate deferral: the decision and its precondition are
recorded here. Where a row names an issue, that issue carries the full
reasoning and the acceptance criteria.

| Deferred | Precondition | Tracked |
|----------|--------------|---------|
| A `perltidy` hook | Reformatting, in the same change, every test file and every module under `t/lib/` that does not match `.perltidyrc`; otherwise the hook fails on its first run. | [#47][i47] |
| A `shellcheck` hook | Settling what shellcheck still reports, in the same change, for the same reason. `setup` and the git hooks are clean. The rest are info-level notes: SC2329 on the tier functions `run-tests` calls by a built name, and on the tier 2 and tier 3 runners' functions, whose calls stay commented out until those tiers have tests; and SC2086 on an unquoted `return` in `t/tier2/run.sh`. Each needs a fix or a disable carrying its reason. | [#47][i47] |
| The fixing hooks (trailing whitespace, end of file) | Adopting another hook that rewrites files, most likely `perltidy` in its fixing form. See below. | No issue; recorded here. |

**Why the fixing hooks wait.** They can only rewrite files, and
`.pre-commit-config.yaml` is check-only, so they need a fix configuration of
their own. Neither a commit nor CI would use that configuration, so for these
two hooks alone it would be one more set of unused pins to keep current. In
the documents, the Markdown lint already refuses a bad end of file and any
trailing spaces other than a two-space line break. When another hook that
rewrites files is adopted, create the fix configuration for it and put these
two in the same file.

**Rejected, not deferred: the merge-finalization sentinel** (operator,
2026-12-06, [#11][i11], [#33][i33]). It guards a planning document's
completed items, and this repository has no planning document — issues are
its only tracker. It is named without its value, because a sentinel reader
matches the full declaration wherever it appears and would take it as set.

Versioning and tagging policy lives in [`CONVENTIONS.md`][conv], where the
**release-tag** skill reads it.

## Issue evaluation: local gates

The gate below restates the decide-and-close level on purpose. The general
configuration gives a decide-and-close gate this shape, and nothing checks a
gate's body mechanically: it is applied by reading it, so the stance is
written where it is applied.

<!-- MD022 is off for the gate heading: the gate format puts `position:` on
the line directly under it. -->
<!-- markdownlint-disable-next-line MD022 -->
### decide-and-close
position: replace escalate

This repository's customer type is decide-and-close (operator, 2026-11-30,
[#11][i11]). The line is blast radius, not certainty: options that are equal
and whose consequences are small, pick one and close; options where one hurts
more than another, ask. A reply that is close enough to a decision is
confirmed ("Say 'yes do this thing' so we're clear"), not asked again. With
no solid recommendation, say so: a tentative one with the alternatives, or
the options with none. A hard override, if this repository declares one,
still outranks this gate.

[ruleset]: ../.github/rulesets/protect-master.json
[tag-ruleset]: ../.github/rulesets/protect-tags.json
[precommit]: ../.pre-commit-config.yaml
[conv]: CONVENTIONS.md
[i11]: https://github.com/harleypig/gitperms/issues/11
[i33]: https://github.com/harleypig/gitperms/issues/33
[i47]: https://github.com/harleypig/gitperms/issues/47
[i58]: https://github.com/harleypig/gitperms/issues/58
[i72]: https://github.com/harleypig/gitperms/issues/72
