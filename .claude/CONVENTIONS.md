# gitperms — conventions

Repo-specific conventions. Anything not stated here comes from the global
config; this file records only what is genuinely specific to gitperms.

## Versioning & tagging

The global git versioning guidance requires four things of a repo: the
**method**, the **tag pattern**, the **bump policy**, and **what pushing a
tag triggers**. All four, plus the signing posture:

- **Method:** `repo` — the whole repo versions as one unit. There are no
  independently deployable subtrees to version separately.
- **Tag pattern:** `vX.Y.Z`, semver, **annotated**, cut at the merge commit
  on `master`. A pushed tag is never moved, re-pointed, or deleted; a mistake
  gets a new tag.
- **Signing:** **unsigned** — the global default. Annotated tags already
  record authorship, and nothing downstream verifies tag provenance.
- **Bump policy:** the surface under the compatibility promise is the
  **git-notes format**, the `handle_metadata` CLI, and the **hook contract**
  a consumer installs (`setup` plus the `post-*` hooks). Within a stable
  major: **MAJOR** for a breaking change to any of those three, **MINOR** for
  a backward-compatible addition, **PATCH** for a fix. A change that ships no
  consumable artifact — CI, agent config, meta — gets **no tag** at all.
  The line is pre-stable, so this policy binds loosely until `1.0.0`; see
  *The version line* below.
- **What pushing a tag triggers: nothing, in this repo.** There is no release
  workflow, no publish step, and no artifact build — pushing a tag only
  creates the ref. That is worth stating rather than leaving unsaid, because
  the global git versioning guidance tells the agent to treat a tag push as
  outward-facing and confirm first; knowing that nothing fires here is what
  makes the confirmation cheap rather than fraught.

  The real consequence is **downstream, and delayed**: people install by
  checking out a release tag and running its `setup`, which copies that tag's
  `handle_metadata` and hooks into their repository. Installing through the
  pre-commit framework, with `rev:` pinned to a tag, is planned
  ([#72][i72]). A tag is therefore a **distribution artifact** — which is why
  a `v*` tag is protected server-side against deletion and re-pointing rather
  than left to this convention alone (`WORKFLOW.md` *Tag protection*,
  [#12][i12]).

### The version line — pre-stable, first tag `v0.1.0`

**The line starts at `v0.y.z`, and the first tag is `v0.1.0`** (operator,
2026-12-06, [#49][i49]). The modernization is a breaking change: the
git-notes format moves from YAML to JSON with no migration path, and the
pre-takeover code is preserved on the [`legacy`][legacy] branch.

**Under `v0` the bump policy above is loose.** A breaking change to any of
the three surfaces is a **MINOR** bump, and a backward-compatible addition
or a fix is a **PATCH**. Strict semver binds only once `1.0.0` is tagged,
and crossing to `1.0.0` is its own decision, taken on purpose and never as
a side effect of another change.

**Why pre-stable.** The interface is still being settled: what `--set` may
safely apply from a fetched note is under security review ([#46][i46]), and
the oldest Perl the tests pass on is not yet established. A `1.x` promise
made now would have to be broken by the answers to either.

## No backward-compatibility obligation

**Changes needed to make gitperms work as designed — recording file
metadata in git and restoring it on checkout — are acceptable, including
breaking ones** (operator, 2026-07-31, [#22][i22]). The git-notes format,
the `handle_metadata` CLI and the hook contract may all change when the
alternative is keeping something that does not work. Existing users pin to
the pre-takeover code on the [`legacy`][legacy] branch (see *The version
line*, above): that branch is the compatibility story, not `master`.

It is written down because the code alone suggests the opposite default.
The modernization has already made two breaking decisions on this basis.
One is the notes format, described above. The other: a file git reports as
modified, but whose content still matches the last commit, is no longer
skipped. Only its mode has drifted, which is the damage gitperms exists to
repair, so `--set` restores its recorded mode and `--save` records its
current one.

**How it meets the versioning above.** The three surfaces this principle
frees are the same three the bump policy puts under the compatibility
promise. On the `v0` line a breaking change costs a minor bump, so the
freedom stays inexpensive until `1.0.0` is declared. The principle does not
waive the bump policy; it says a breaking change is allowed, and the
version says that one happened.

## Quality assurance & tests

- **[`QA.md`][qa]** — every QA dimension with its status, the command
  behind each active check, the checks that are never skipped, and why
  perlcritic is gated differentially against a baseline.
- **[`TESTS.md`][tests]** — the three test tiers and why they are split,
  the harness that compiles `handle_metadata`'s own source for unit tests,
  the Perl floor actually tested, tier 3's overlayfs constraint, and the
  coverage policy.

[i12]: https://github.com/harleypig/gitperms/issues/12
[i22]: https://github.com/harleypig/gitperms/issues/22
[i46]: https://github.com/harleypig/gitperms/issues/46
[i49]: https://github.com/harleypig/gitperms/issues/49
[i72]: https://github.com/harleypig/gitperms/issues/72
[legacy]: https://github.com/harleypig/gitperms/tree/legacy
[qa]: QA.md
[tests]: TESTS.md
