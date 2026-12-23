# Installing gitperms

The [`README`][readme] has the requirements and the short version. This page
covers which version to use, when `setup` refuses, adding gitperms to hooks
you already have, and what `setup` changes in your repository.

## Choosing a version

Releases are tagged `vX.Y.Z`, starting at `v0.1.0`. The `v0` line is
pre-stable: until `1.0.0`, any release can change the note format,
`handle_metadata`'s options or the hooks in a way that breaks what you have,
and such a release raises only the middle number. Read what changed before
moving to a new `0.y` release, and pin an exact tag rather than a range.

Notes are stored as JSON. An earlier version of gitperms, kept on the
[`legacy` branch][legacy], wrote them as YAML. Those notes are not read, and
there is no conversion: checking out a commit whose note is YAML prints a JSON
error and restores nothing.

## Running setup

Run `setup` against the top of a working tree of the repository you want to
track, either the main checkout or a linked worktree:

```sh
/path/to/gitperms/setup /path/to/your/repo
```

`setup` copies what it needs into the repository, so your gitperms clone is
not needed after that. It refuses to run, and changes nothing, when:

- the path is not the top of a working tree (a subdirectory, say);
- `core.hooksPath` points outside the working tree, where other repositories
  may share it (unset it, or point it inside, for this repository);
- a `post-commit`, `post-checkout`, `post-merge`, `post-rewrite` or
  `post-index-change` hook already exists.

It warns, but still installs, when `core.hooksPath` names a directory with
files git tracks. The hooks it puts there can then be committed. If they are,
a clone whose `core.hooksPath` points at that directory gets the hooks but not
the tool. `setup` refuses to run there because the hooks already exist, and
the hooks fail until you copy `handle_metadata` into that clone's `.git/hooks`
by hand.

## Adding gitperms to hooks you already have

When hooks already exist, add gitperms to them by hand. Each gitperms hook is
a short script, and all but `post-index-change` call `handle_metadata`.
[Step 1 of the update procedure][step1] shows where each file goes, but its
`cp` and `ln` replace existing hooks, so copy each gitperms hook's lines to
the end of your own hook of the same name instead. Some of them exit the
script, so anything after them might not run.

Copy `handle_metadata` itself into the main repository's `.git/hooks`, and
keep it executable. It goes there even when `core.hooksPath` is set, because
that is where the hooks look for it. Then add the three config lines shown
under [The remote settings](#the-remote-settings), with your remote's name in
place of `origin`.

## What setup changes

### The hooks

`setup` installs these hooks in the directory git runs hooks from: the
repository's `.git/hooks`, shared by all its linked worktrees, or
`core.hooksPath` if that is set.

| Hook | What it does |
|------|--------------|
| `post-commit` | records a note for each new commit (`--save`) |
| `post-checkout` | restores the files from the note (`--set`) |
| `post-merge` | a link to `post-checkout` |
| `post-rewrite` | carries notes through an amend or a rebase (`--rewrite`) |
| `post-index-change` | refreshes git's index during a rebase, so the restored files are not [taken for edited ones][stops] |

The tool itself, `handle_metadata`, always goes in the main repository's
`.git/hooks`, where the hooks look for it. The hooks run in the main checkout
and in every linked worktree.

### The remote settings

In the repository's config, `setup` adds three lines for the remote `origin`,
or for the only remote if that has another name. For `origin`, these commands
add the same lines:

```sh
git config --add remote.origin.push  HEAD
git config --add remote.origin.push  refs/notes/gitperms:refs/notes/gitperms
git config --add remote.origin.fetch refs/notes/gitperms:refs/notes/gitperms
```

With no remote, or with several and none called `origin`, it adds nothing and
prints the three commands for you to run with your remote's name.

With those lines, a plain `git push` sends the branch you are on together with
the notes, and a plain `git fetch` brings in other people's notes. Nothing is
forced: none of the values starts with `+`, so neither command can overwrite a
branch, a tag or a note that someone else wrote. These settings have costs you
should know about:

- A plain `git push` publishes the branch you are on even when it has no
  upstream yet. Git's default would refuse.
- A plain `git push` from a detached HEAD fails with "not a full refname" and
  pushes nothing.
- A plain push does not send tags. Use `git push --tags` or
  `git push --follow-tags`. Fetch picks tags up the way git normally does.
- When your notes and the remote's have diverged, push and fetch both exit 1
  until you [merge them][refused]. The branch itself is still pushed; only the
  notes are refused.

Only `refs/notes/gitperms` travels. These lines do not push or fetch any other
notes namespace.

[legacy]: https://github.com/harleypig/gitperms/tree/legacy
[readme]: ../README.md
[refused]: updating-and-recovery.md#when-push-or-fetch-refuses-the-notes
[stops]: rewriting-history.md#when-git-takes-a-restored-file-for-an-edited-one
[step1]: updating-and-recovery.md#step-1-the-hooks-and-the-tool
