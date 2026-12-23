# gitperms — tests

How the test suite is laid out and why, what the harness relies on, and the
coverage policy. Which QA checks run, and the commands behind them, are in
[`QA.md`][qa].

## Running it

```sh
./run-tests            # every tier whose prerequisites are present
./run-tests 1          # one tier; 'all' names all three
./run-tests --list     # which tiers can run here, and why not
```

Tier 1 alone is `prove --directives -I t/lib t`. It uses `-I t/lib` rather
than `-l` because the helpers live beside the tests and there is no
distribution `lib/`. `--directives` prints each skipped or TODO result,
which `prove` otherwise hides behind a bare `ok`, so a log shows whether a
check actually ran.

## Three tiers, split by what the host has to provide

| Tier | Runs on | For |
|------|---------|-----|
| 1 | the host, unprivileged | everything that needs only Perl and git |
| 2 | unprivileged containers | tier 1 across a matrix of Perl versions |
| 3 | a privileged container | operations unsafe on a working system |

**Why the split exists.** gitperms restores ownership, special bits, device
nodes and ext2 attributes, and tests of those would change real files on the
machine running them. Those operations are **contained, not skipped**: they
belong in tier 3's container, where the damage stays inside it. A test
behind a skip flag never runs, and still reads as coverage.

**A missing prerequisite is a SKIP, never a FAIL.** `run-tests` probes each
tier first: tier 1 needs `perl` and `prove`, tier 2 needs a usable Docker,
and tier 3 needs Docker and `/dev/loop-control`. A tier runner reports its
result by exit status: 0 pass, 77 skip, anything else fail. So a contributor
with nothing but Perl still gets a useful result, and the summary says which
tiers did not run and why.

**One tier 1 file needs more than Perl and git.** `t/24-check-live.t` tests
`.github/rulesets/check-live.sh`, the comparison of the ruleset records with
the live rulesets, against a stand-in for `gh`, so it needs no network and no
token. The script needs `jq`, and the file skips where `jq` is missing.

**Where each tier stands today.** Tier 1 is the suite, and CI runs it as the
`tier1` job. Tiers 2 and 3 are scaffolds: the container plumbing is written,
no tests exist, and each runner exits 77 after printing what it would do. No
issue tracks filling them in ([`QA.md`][qa] lists both as Missing).

### Tier 3 — the overlayfs constraint

**`FS_IOC_SETFLAGS` is not implemented on overlayfs, which is Docker's
default storage driver.** Attribute tests that run on a container's
ordinary filesystem fail for reasons that have nothing to do with
gitperms, and the failure looks like a gitperms bug. So tier 3 creates an
ext4 image inside the container, mounts it over a loop device, and runs the
attribute tests on that mount and never on overlayfs. Mounting it needs
`--privileged`, or `CAP_SYS_ADMIN` plus `/dev/loop-control`.

**Keep tier 3 in two halves.** `CAP_CHOWN` and `CAP_MKNOD` are in Docker's
default capability set, so the chown and device-node tests need no extra
privilege. Only the attribute tests need the privileged container,
including the ones that set the immutable and append-only flags, which also
need `CAP_LINUX_IMMUTABLE`. The runner
keeps the two apart (`t/tier3/capable` and `t/tier3/privileged`, neither
written yet), so the weaker half still runs under rootless Docker and on
hardened CI runners where the privileged half cannot.

**What the tree bears out.** The constraint and the two-halves plan are
recorded in `t/tier3/run.sh`, and its loop-device probe is what `run-tests`
checks. Nothing has exercised that plan: tier 3 has no tests, so the
overlayfs failure has not been reproduced in this suite, and the loopback
mount has never run.

## The harness — testing a script's subroutines

`handle_metadata` is a script, not a module. Its top level finds the git
directory, parses `@ARGV`, and exits, so loading it with `require` or `do`
would run all of that. `GitPerms::Test::Harness` (under `t/lib`) instead
compiles the script's **own source**, not a copy of it, into a separate
package, `GitPerms::Script`, leaving out the top-level body. What it
compiles is:

- the text before the first executable statement (the pragmas, imports and
  constants);
- the file-scope lexicals the subroutines close over, declared so they
  compile, with prefixed accessors (`t_get_…`, `t_set_…`) that tests drive
  them through;
- the text after the section separator, which is every subroutine.

**Two structural markers decide where the source is cut, and both are
asserted.** The top-level body must begin with `my $git_dir =
get_git_dir`, and the subroutines must follow a comment line of twenty or
more `#`. If a restructure breaks either, the harness dies naming the marker
rather than compiling something that silently tests nothing. `t/00-compile.t`
then checks that the subroutines the unit tests depend on are reachable
through the package. **Restructuring the script's top level means updating
the harness in the same change.**

`GitPerms::Test::Repo` builds throwaway repositories with the ambient git
configuration neutralised (no system config; `HOME` and `XDG_CONFIG_HOME`
inside the sandbox), so a developer's own git settings cannot change what a
test sees. Its command runner is a reimplementation rather than a call into
the script's own: a helper that shares the machinery under test cannot be
trusted to report on it. `GITPERMS_SCRIPT` points the harness at another
copy of `handle_metadata`, for a container tier.

**The zero-dependency invariant is a test.** `t/00-compile.t` fails if the
script imports any module that does not ship with the Perl running the
suite. A CPAN module creeping back into the imports is the one regression
that would undo the modernization.

## The Perl floor

The script declares `use 5.014`. **Nothing tests 5.14.** The `perl:5.14`
through `perl:5.20` images are published with schema-1 manifests, which
current Docker refuses to pull (checked 2026-12-06: `docker pull perl:5.20`
fails with `unsupported manifest media type`). So `perl:5.22` is the oldest
image the tier 2 matrix can use, and the matrix lists it first.

**5.22 is not a tested floor.** Tier 2 is a scaffold, so CI tests only the
Perl `ubuntu-latest` ships, which the `tier1` job records in its log. Run by
hand on 2026-12-06, the tier 1 suite in `perl:5.22` (the matrix's own
command) **fails** three test files, `t/09-setup-hooks.t`,
`t/12-post-rewrite-hook.t` and `t/15-setup-refspecs.t`. The image ships
git 2.11.0, and the failures traced point at git, not Perl: that git has no
`git worktree add --quiet`, and it words a push error differently from what
the tests expect. One failure was not traced to a cause: a rebased commit's
note is not carried across. Each Perl image brings its own git, so a version
matrix built from the `perl:*` images tests two variables at once. Separate
the two before the matrix is switched on.

The honest statement today: the floor that **passes** is the Perl CI runs.
5.22 is the oldest that **can** be run, and on that image the suite fails,
apparently because of its git.

## Coverage policy

**Coverage is read, never used as a pass threshold.** A percentage counts
lines executed, not behaviour that would go red if broken, and a threshold
invites tests written to move the number. Coverage is not measured today:
the usual Perl tool, `Devel::Cover`, is not core, and the suite takes no
dependency the tool does not. If it is measured, it runs in a container and
its report is read for gaps.

What must be covered, whatever a percentage says:

- the zero-dependency invariant, and that the harness still finds its
  subject;
- each recorded attribute (mode, owner, times, special bits, ext2 flags,
  SELinux context) round-tripping through save and restore, with its failure
  path;
- a missing or unreadable note, handled without the script dying;
- the hooks working from the main checkout and from a linked worktree;
- a note following its commit through amend, rebase and merge;
- the git configuration `setup` writes.

Every bug fix adds a test that fails before the fix.

[qa]: QA.md
