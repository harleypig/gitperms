# Using gitperms

Once the hooks are in, there is nothing to run: commit as usual, and check out
as usual. This page covers running the tool by hand, what the hooks print,
which files are skipped, what happens when a note cannot be used, and why
access times are only approximate.

## Commands

To look at a commit's note:

```sh
git notes --ref=gitperms show HEAD
```

From the top level of the main checkout, restore the files from HEAD's note:

```sh
.git/hooks/handle_metadata --set
```

Or record a note by hand:

```sh
.git/hooks/handle_metadata --save --force
```

`--force` replaces a note that is already there; without it, `--save` on a
commit that has a note changes nothing and exits 1. `--help` lists the other
options.

In a linked worktree, where `.git` is a file, name the tool through git:

```sh
"$(git rev-parse --git-common-dir)/hooks/handle_metadata" --set
```

## What the hooks print

The hooks run the tool with `--quiet`, so a checkout prints nothing from
gitperms unless something fails. Run `--set` by hand to see each change it
makes and each record it skips or does not fully apply. A message that tells
you to run the tool names it by its full path, so you can run the command as
printed from any directory.

## Files that are skipped

Saving and restoring both skip a file with uncommitted changes to its content:
it is work in progress, and not gitperms' to record or overwrite. A file whose
only change is its mode is not skipped, since repairing that is what the tool
is for.

A file of yours whose mode stops you reading it is a special case. Git reports
it as modified whatever it holds, so gitperms skips it only when its size
differs from the committed copy's.

## When a note cannot be used

`--set` refuses all of a note it cannot use, changes no file and exits 1. That
covers a note that is not gitperms JSON, one over the [size limit][limit], and
one refused as a whole by the checks in [Trusting the notes][trusting].

The `post-checkout` and `post-merge` hooks print the same refusal but exit 0,
because by then the checkout or merge has already happened. `git checkout`,
`git merge` and `git pull` therefore still report success, so read their
output to see whether the metadata was restored. Hooks installed by `v0.1.0`
or earlier still make `git checkout` fail when the note cannot be used; to
replace them, see [Updating an earlier install][updating].

A commit with no note at all is not a failure: the hooks say nothing about it,
and `--set` prints a message, unless you pass `--quiet`, and exits 0.

## Access times are best-effort

When gitperms saves a note (`handle_metadata --save`, which the `post-commit`
hook runs), it records each tracked file's access time (atime) along with its
mode, owner, modification time (mtime) and the rest. When it restores from one
(`handle_metadata --set`), it puts back exactly the atime the note holds.

The recorded atime is usually not when the file was last read. It is typically
the moment the note was saved.

The reason is the order of the work. Before gitperms looks up any file's
metadata, it runs `git status` to find files with uncommitted changes, so it
can leave them alone. If git's cached information about a file is out of date,
git reads the file's contents to check whether it really changed, and reading
a file updates its atime. A file git reports as modified may be read once
more, when gitperms hashes it to compare with the committed copy. Only after
that does gitperms read the metadata it saves, so the atime it records is the
one gitperms itself just caused.

How the filesystem is mounted changes the picture again. On Linux, a
filesystem mounted `noatime` never updates access times, and one mounted
`relatime` (the kernel default since Linux 2.6.30) updates them only some of
the time; see mount(8). Depending on the system, the recorded atime may be the
time the note was saved, an older read, or a value that was never updated at
all.

Treat a restored atime as a hint, not as a record of when the file was last
read. gitperms does not try to correct for this. The mtime is not affected and
is recorded and restored as it was.

[limit]: trusting-notes.md#the-size-limit
[trusting]: trusting-notes.md
[updating]: updating-and-recovery.md#updating-an-earlier-install
