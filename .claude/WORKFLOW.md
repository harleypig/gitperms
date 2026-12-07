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
| `setup` and the git hooks (`post-commit`, `post-checkout`, `post-merge`) | backend-developer |
| tests | backend-developer |
| `README` and user-facing documentation | writer |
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
   has run there.
3. **Edit-time** — the agent's own branch guard, which refuses an edit made
   on a protected branch. It reads the protected set from that same
   `no-commit-to-branch` hook, so it needs nothing configured here beyond
   layer 2.

**The record and the live ruleset match**, so both checks below are
required at GitHub and a red run stops a merge. Reading the ruleset back
from the API also shows fields GitHub fills in with their defaults, such as
`do_not_enforce_on_create: false`; the record leaves those out, and that is
not drift.

What the JSON cannot say — the repo-specific reasoning:

**The required checks are exactly `perlcritic` and `tier1`.** Those are the
two job names in `.github/workflows/ci.yml`, and both have run green on
`master`; a job name is what GitHub Actions reports as the check context.
Tier 2 (the Perl version matrix) and tier 3 (the privileged container) have
runners but no tests yet and therefore no job, so they contribute **no**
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

## Merge and task autonomy

**`auto-merge: enabled`**

**`resolve-task: autonomous`**

Both are the operator's grant (operator, 2026-12-06, [#11][i11]). An agent
merges its own pull request once the required checks are green, without
asking first, and starts a trivial or small task without the ask that
otherwise comes before the work. Anything larger, unclear, or not green
still stops and asks.

What makes this safe here is *Branch protection* above: `master` requires
`perlcritic` and `tier1`, so a red run still stops a merge, and every merge
obeys the ruleset whether or not anyone was asked. The repository deletes
head branches on merge, which merging this way relies on.

Both are read first from the operator's per-repository settings store and
then from these lines **on the default branch**, never the working tree, so
the change that adds a line does not get its autonomy: it applies from the
next pull request.

## Deferred work — decided, tracked, not forgotten

Each row is a deliberate deferral: the decision and its precondition are
recorded here, and the tracked issue carries the full reasoning and the
acceptance criteria.

| Deferred | Precondition | Tracked |
|----------|--------------|---------|
| A `perltidy` hook | Reformatting, in the same change, the test files that do not match `.perltidyrc`; otherwise the hook fails on its first run. | [#10][i10] |
| A `shellcheck` hook | Settling what shellcheck still reports, in the same change, for the same reason. `setup` and the git hooks are clean. The rest are info-level notes: SC2329 on the tier functions `run-tests` calls by a built name, and on the tier 2 and tier 3 runners' functions, whose calls stay commented out until those tiers have tests; and SC2086 on an unquoted `return` in `t/tier2/run.sh`. Each needs a fix or a disable carrying its reason. | [#10][i10] |
| The fixing hooks (trailing whitespace, end of file) | A fix configuration of their own: they can only rewrite files, and `.pre-commit-config.yaml` is check-only. | [#10][i10] |
| A tag-protection ruleset over `refs/tags/v*` (deletion, force-update) | The first release tag (`v0.1.0`) being cut — there is nothing to protect until a tag exists, and a tag here is a distribution artifact (pre-commit consumers pin `rev:`). | [#12][i12] |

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
[precommit]: ../.pre-commit-config.yaml
[conv]: CONVENTIONS.md
[i10]: https://github.com/harleypig/gitperms/issues/10
[i11]: https://github.com/harleypig/gitperms/issues/11
[i12]: https://github.com/harleypig/gitperms/issues/12
[i33]: https://github.com/harleypig/gitperms/issues/33
