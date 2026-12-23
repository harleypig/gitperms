# Trusting the notes

A note you fetch is a set of instructions your machine carries out at the next
checkout, merge or `--set`. Anyone who can push `refs/notes/gitperms` to the
remote can change the note on any commit, including commits you already have,
and the branch protection most hosts offer covers branches, not notes.

So fetch gitperms notes only from a remote where you trust everyone with push
access.

Root raises the stakes. Never run a checkout, pull or `--set` as root in a
clone whose notes come from a remote you do not control. Never do it in a
working tree another local user can write to, either: while `--set` runs, that
user can redirect a change by swapping a parent directory.

## What is checked

`--set` checks each note before it applies anything:

- It refuses the whole note when a record names an absolute path or a path
  with a `..` or `.git` component, when two records name the same path, when a
  field is malformed, or when the note is over [the size
  limit](#the-size-limit).
- It applies a record only to a path HEAD tracks, only when the file on disk
  is the type the note records, and never through a symbolic link. It skips
  any other record, with a warning unless you pass `--quiet`.
- It never creates device files or fifos.
- It applies none of [the privileged fields](#the-privileged-fields) unless
  you turn them on.

That limits what a note can do; it does not make a note harmless. A note can
still set any tracked file or directory to any ordinary mode, such as writable
by everyone or readable by no one, and to any access and modification times.
It can also hard-link tracked files whose content is identical, after which
editing one changes the other.

## The privileged fields

The privileged fields are the setuid, setgid and sticky bits, owner and group,
and attribute flags. `--save` records them in every repository, and `--set`
applies them only where you turn them on:

```sh
git config --local gitperms.restorePrivileged true
```

This true-or-false setting counts only in the repository's own config:
`.git/config`, or the per-worktree config where git's `worktreeConfig`
extension is on. gitperms ignores it in global or system config, from `-c` or
the environment, and in files the repository's config includes. If it finds
the setting only in one of those places, a run without `--quiet` says so. A
fetch never writes the repository's config, so no note can turn it on.

Turning it on says you trust everyone who can push notes to the repository's
remote to set those fields on your files. Even then, giving a file to another
owner needs root; without it gitperms warns and carries on with the rest.

With the setting off, `--set` leaves a file's setuid, setgid and sticky bits
as they are and takes only the ordinary permission bits from the note, and it
does not change owner, group or attribute flags. A note can neither add those
bits nor remove them. A clone without the setting can still lose them over
time: when git rewrites a file, its setuid, setgid and sticky bits are gone,
`--set` does not put them back, and your next commit records the file without
them.

## Reading a note before it is applied

Fetch without checking out and show the note; for example, for the remote's
`master` branch:

```sh
git fetch
git notes --ref=gitperms show origin/master
```

## Stopping the fetch

To stop fetching notes, remove the remote's notes line, using your remote's
name if it is not `origin`:

```sh
git config --unset remote.origin.fetch '^refs/notes/gitperms:'
```

## The size limit

The limit is 16 MiB, which holds about 30,000 tracked files. `--save` warns
when it writes a note over the limit. To read larger notes in a clone, raise
the limit; git's `k`, `m` and `g` suffixes work, and this setting counts in
any config scope:

```sh
git config gitperms.maxNoteBytes 64m
```
