# gitperms — quality assurance

The QA doc for this repository: every QA dimension, its status, and the
command behind each one that runs. The test suite's own layout and policy
are in [`TESTS.md`][tests]; this file says which checks exist and which do
not.

Status vocabulary: **Active** (in place; the entry names the command that runs
it or the mechanism that enforces it), **Planned** (a decision to build it,
linked to its issue), **Off** (deliberately not done, with the reason),
**N/A** (does not apply to a command-line tool run from git hooks),
**Missing** (applies, nothing checks it, and nobody has decided whether to
build it). A dimension listing more than one status has parts that differ, and
each part says which.

`./run-tests 1`, `./t/perlcritic.sh`, the dependency guard, the complexity
run and `.github/rulesets/check-live.sh` were run on 2026-12-23 against
`master` at c47fcfc, and passed unless the entry says otherwise. The
pre-commit hooks were run the same day over that tree plus the change that
added the perltidy and shellcheck hooks, and passed. The `workflow-lint`
workflow was not run by hand; its latest run on `master`, read on 2026-12-23,
passed.

## The checks that are never skipped

Together these take a little over a minute, so no hurry justifies dropping
them:

```sh
./run-tests 1          # tier 1: the whole host suite, most of that time
./t/perlcritic.sh      # perlcritic, differential against the baseline
```

Across the 38 successful CI runs of 2026-12-23, tier 1's step took 30 to 73
seconds, with a median of about 50. The time grows with the suite, so the
latest runs are the best guide: the last five of those took 69 to 73. To
measure it again, read the step's start and end times from a run with
`gh run view <id> --json jobs`.

`t/perlcritic.sh` needs `perlcritic` on `PATH`, or `PERLCRITIC` naming a
wrapper. CI's wrapper runs the digest-pinned `perl-tools` image; running the
script through that same image locally gives the same result as CI.

`.pre-commit-config.yaml` holds check-only hooks: `no-commit-to-branch` for
`master`, merge-conflict, large-file, case-conflict, symlink, shebang,
line-ending, YAML, JSON and Markdown checks, perltidy, shellcheck,
private-key detection, and a gitleaks scan. The Markdown, perltidy,
shellcheck and gitleaks hooks need Docker. The hooks in the file run in two
places:

- **On every commit**, over the files it changes, in a clone where
  `pre-commit install` has run. The gitleaks hook always scans the whole
  tree.
- **In CI**, over every tracked file, as the `pre-commit` job. It skips
  `no-commit-to-branch`, which would fail on `master` itself.

Two hooks are configured with a flag so that they also check something outside
a local commit. Without `--assume-in-merge`, `check-merge-conflict` looks only
while a merge or rebase is in progress; without `--enforce-all`,
`check-added-large-files` looks only at newly staged files.

To run the hooks by hand:

```sh
pre-commit run --all-files
```

## Dimensions

### 1. Format — Active (Perl), Missing (shell)

- **Perl: Active.** The `perltidy` pre-commit hook compares every Perl file
  with what perltidy makes of it under `.perltidyrc`, and prints the
  difference:

  ```sh
  pre-commit run perltidy --all-files
  ```

  It changes nothing. It runs perltidy from the `perl-tools` image that the
  perlcritic job uses, so a new image can bring a new perltidy that formats
  some files differently. When that happens, reformat those files in the
  change that updates the image.
- **Shell: Missing.** `setup`, the hooks, `run-tests` and the scripts under
  `t/` are POSIX shell, and no formatter has been chosen or declined for
  them.

### 2. Lint — Active

- **Perl: Active.** `./t/perlcritic.sh`, and the CI job `perlcritic`.
  Output on this run: `perlcritic: severity 4, 1 known violation(s), none
  new`. The gate is differential; see *The perlcritic decision*, below.
- **GitHub Actions workflows: Active.** The `workflow-lint` workflow runs
  actionlint and zizmor when a workflow, the Dependabot configuration or
  either tool's image pin changes, and once a week. zizmor runs online; see
  *Security*, below, for what that adds. The workflow backs no required check.
- **Markdown: Active.** The `markdownlint-docker` pre-commit hook checks every
  tracked Markdown file against `.markdownlint.json`:

  ```sh
  pre-commit run markdownlint-docker --all-files
  ```

- **Shell: Active.** The `shellcheck` pre-commit hook checks `setup`, the
  git hooks and every other shell script, and fails on any finding,
  info-level notes included:

  ```sh
  pre-commit run shellcheck --all-files
  ```

### 3. Type-check — N/A

Perl and POSIX shell have no static type checker in use here, and the
project takes no dependency to add one.

### 4. Code smell / complexity — Missing

The `.perlcriticrc` profile carries perlcritic's complexity policies, but at
severity 3, below the severity-4 gate, so nothing enforces them. Run once by
hand, `perlcritic --theme complexity --severity 1 handle_metadata` reports
`Modules::ProhibitExcessMainComplexity` and
`Subroutines::ProhibitExcessComplexity`. No decision has been taken on
whether to gate them.

### 5. Security — Active (supply chain, secrets), Missing (SAST), N/A (audit trail)

- **Supply chain: Active.** gitperms depends on nothing outside core Perl,
  which is the point of the modernization. `t/00-compile.t` asserts that
  every module the script imports ships with the Perl running the tests,
  and CI's `tier1` job refuses the known former dependencies before
  anything else runs:

  ```sh
  ! grep -nE '^\s*use\s+(Linux::|IPC::Run3|File::Touch|Unix::Mknod|YAML|Term::ReadKey)' handle_metadata
  ```

  The images the workflows name are pinned by digest, the actions by commit,
  and the pre-commit release by hash. Dependabot proposes updates to all
  three. For the images, each is named in a one-line Dockerfile under
  `.github/`, where Dependabot can read it. The hooks in
  `.pre-commit-config.yaml` are pinned by tag, and `pre-commit autoupdate`
  refreshes them, with two exceptions: the gitleaks image tag is edited by
  hand, and perltidy runs the digest-pinned `perl-tools` image, which
  Dependabot updates.
- **Known-vulnerable actions: Active.** Dependabot raises no alert for an
  action pinned to a commit, so zizmor's online audit in `workflow-lint` is
  what reports one. It runs weekly as well as on change, because an advisory
  can be published when nothing here has changed. Dependabot alerts and
  security updates are enabled in the repository settings.
- **Secrets: Active.** GitHub secret scanning and push protection are
  enabled, as read back from the API on 2026-12-23. The pre-commit hooks run
  gitleaks and private-key detection on each commit and in CI. They read the
  files as they stand, not the history.
- **Static analysis for security flaws: Missing.** perlcritic catches some
  unsafe idioms, but no security-focused scan runs, and none has been
  chosen or declined.
- **Audit trail: N/A.** gitperms records and restores file metadata for the
  person running git; it takes no action that has to be attributed to
  anyone beyond what git's own history already records.

### 6. Tests — Active (tier 1), Missing (tiers 2 and 3)

- **Tier 1: Active.** `./run-tests 1`, and the CI job `tier1`. This run:
  `All tests successful`, `Result: PASS`.
- **Tiers 2 and 3: Missing.** Both runners exist and report SKIP (exit 77)
  because neither has tests yet; no issue tracks filling them. `./run-tests`
  with no arguments reports tiers 2 and 3 as `SKIP  runner reported nothing
  to do`.

The tier split, the harness, the Perl floor and the coverage policy are in
[`TESTS.md`][tests].

### 7. UI/UX & accessibility — N/A

A command-line tool driven by git hooks; it has no interface beyond its
options and messages.

### 8. End-to-end — Active

The real flow is `setup` installing the hooks into a repository, then git
running them on commit, checkout, merge and rewrite. Tier 1 runs that flow
end to end in throwaway repositories, including from a linked worktree, so
`./run-tests 1` covers it.

### 9. Compatibility — Missing

gitperms claims to run on the Perl versions its `use 5.014` declares and to
interoperate with git's notes, hooks and worktrees. CI tests one Perl and
one git: whatever `ubuntu-latest` ships, recorded in the `tier1` job log.
The tier 2 matrix that would test more is a scaffold, and a manual run on
the oldest image it names fails; see *The Perl floor* in
[`TESTS.md`][tests].

### 10. Performance & load — Off

Nothing has been measured and nothing has been reported slow. gitperms runs
once per commit or checkout over the tracked files; revisit if a large
repository shows a hook taking long enough to notice.

### 11. Reliability & observability — N/A

There is no running service to monitor. Graceful failure (a missing note,
an unwritable file, a repository in an odd state) is a behaviour of the
tool, and tier 1 tests it as such.

### 12. Build — N/A (compile), Active (install), Planned (upgrade), Missing (uninstall)

- **Compile: N/A.** The script runs in place; `t/00-compile.t` checks that
  it and `setup` parse.
- **Install: Active.** `setup` installing the hooks and the git
  configuration is exercised by tier 1.
- **Upgrade: Planned, [#66][i66].** Updating an install is a manual procedure,
  described in `docs/updating-and-recovery.md`, because `setup` refuses once
  the hooks exist. Nothing runs that procedure's commands yet; the issue
  tracks a tier 1 test that will. There is no upgrade path from the legacy
  code and none is intended (see [`CONVENTIONS.md`][conv] *No
  backward-compatibility obligation*).
- **Uninstall: Missing.** No uninstall path exists, and none has been
  decided on.

### 13. Documentation — Active (Markdown lint), Planned (one page), Missing (the rest)

`README.md` is the front door, and the pages under `docs/` hold the detail.
Together they are the user documentation.

- **Markdown lint: Active**, as under Lint. It checks form only.
- **Agreement with the code: Planned for one page, [#66][i66].** That issue
  tracks a test that runs the commands on `docs/updating-and-recovery.md`.
- **Agreement with the code, everywhere else: Missing.** Nothing checks
  `README.md` or the other pages, and no check has been chosen or declined.

### 14. Code review — Active (pull request), Off (required approval)

- **Pull request: Active.** The **Protect Master Branch** ruleset enforces
  it: every change to `master` goes through a pull request, squash-merged,
  with its threads resolved and the required checks passing.
- **Required approval: Off.** The ruleset requires no approving review, and
  GitHub does not let an author approve their own pull request. Nothing
  enforces that a review took place.

### 15. CI — Active

- **Jobs: Active.** `.github/workflows/ci.yml` runs `perlcritic` and
  `tier1`, and the pre-commit hooks as `pre-commit`, on every pull request
  and push to `master`. `workflow-lint.yml` and `ruleset-drift.yml` run when
  the files they cover change, and weekly.
- **Required checks: Active.** The **Protect Master Branch** ruleset
  requires `perlcritic` and `tier1`, both pinned to the GitHub Actions app,
  so a pull request cannot merge until both pass. No other job is required.
- **Ruleset drift: Active.** The `ruleset-drift` job runs
  `.github/rulesets/check-live.sh`, which fails when a record under
  `.github/rulesets/` and its live ruleset differ. What it cannot see, and
  the order it sets for changing a ruleset, are in [`WORKFLOW.md`][workflow]
  *Branch protection*.

### 16. Safety — Missing

gitperms changes ownership, permission bits (setuid and setgid included),
and immutable and append-only flags on real files, from values held in a
git note that can arrive from a remote. No one has written down the hazards
or the limits it must stay within.

## The perlcritic decision — differential, not absolute

**Decided:** perlcritic runs at `--severity 4`, and the gate fails only when
the set of violations *changes* against `t/perlcritic.baseline`.

**Why not an absolute gate.** An absolute severity-4 gate is red on the
current code: run directly on 2026-12-23, it exits 2 on
`Variables::RequireLocalizedPunctuationVars` in `handle_metadata`. Those hits
are deliberate. `$ENV{GIT_DIR}` and `$ENV{GIT_WORK_TREE}` are set for the
process and every git child it spawns. `$!` is set to 0 where a file is
skipped without a system error, so that the caller's warning does not quote an
unrelated earlier one. Localising any of them would undo the assignment before
it is used. A check that is red from day one either wedges the branch ruleset
once it is required or teaches everyone to ignore it.

**How the differential gate works.** `t/perlcritic.sh` reduces each
violation to `<file> <policy>`, sorted and deduplicated, and compares the
list with the baseline. Line numbers are left out because they move on every
edit. A violation not in the baseline fails the run as a new problem; a
baseline entry no longer hit also fails it, so a fix has to drop its line
from the baseline and the file cannot quietly go stale. A run in which
perlcritic itself fails is a failure too, not an empty diff ([#32][i32]).
Running `t/perlcritic.sh --update` rewrites the baseline, keeping its
header.

**What it costs.** The unit is policy per file, so a second occurrence of a
policy already in the baseline passes unnoticed. Every baseline entry carries
its reason in the file's header; an entry without one is a defect.

[tests]: TESTS.md
[conv]: CONVENTIONS.md
[workflow]: WORKFLOW.md
[i32]: https://github.com/harleypig/gitperms/issues/32
[i66]: https://github.com/harleypig/gitperms/issues/66
