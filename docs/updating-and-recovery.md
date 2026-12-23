# Updating an install and recovering diverged notes

This page has two procedures for a repository that already has gitperms
installed:

- [Updating an earlier install](#updating-an-earlier-install), when you move
  to a newer gitperms.
- [When push or fetch refuses the notes][refused], when your notes and the
  remote's have diverged.

[Installing gitperms][installing] covers the first install, and
[Using gitperms][using] covers day-to-day use. Run every command on this page
from the top level of the main checkout of the repository you track, not from
a linked worktree. Where a command says `/path/to/gitperms`, use the path of
your gitperms clone. Where one names the remote `origin`, use your remote's
name if it has another, except in
[the check for that case](#a-remote-that-is-not-called-origin).

## Updating an earlier install

Running `setup` again does not update an install, because it refuses once the
hooks exist. Bring your gitperms clone to the release you want, then do step 1
every time, and the fixes in step 2 only if its checks call for them.

### Step 1: the hooks and the tool

Compare what is installed with your clone. This prints a line for each file
that differs or is missing, and nothing when the install matches the clone:

```sh
hooks=$(git rev-parse --git-path hooks)
for f in post-commit post-checkout post-merge post-rewrite \
   post-index-change; do
  cmp /path/to/gitperms/$f "$hooks"/$f
done
cmp /path/to/gitperms/handle_metadata .git/hooks/handle_metadata
```

If it prints anything, update. Five differences matter most:

- **Hooks from `v0.1.0` or earlier** make `git checkout` exit with a failure
  when a commit's note cannot be used, although the branch has switched. Newer
  hooks print the refusal and let the checkout succeed.
- **A `post-rewrite` hook that is missing, or from before `v0.1.0`,** can
  leave files at the modes a rebase's checkout gave them, and your next commit
  then records those modes.
- **A `handle_metadata` from before `v0.1.0`** can apply the privileged fields
  from any note without being asked. If your repository relies on those fields
  being restored, turn on `gitperms.restorePrivileged` in each clone; see
  [The privileged fields][privileged].
- **A `handle_metadata` from `v0.1.1` or earlier** leaves a file alone when
  its mode stops you reading it, loses a mode you set at a rebase's `edit`
  stop if a later fixup rewrites the file, and writes no notes for the commits
  that `git rebase --apply` makes. Newer versions handle all three.
- **A missing `post-index-change` hook**, as in every install from `v0.1.1` or
  earlier, can make a rebase stop because git
  [takes a restored file for an edited one][stops].

Copy in all five hooks (`post-merge` is a link to `post-checkout`) and the
tool. The hooks go in the directory git runs hooks from, which is `.git/hooks`
unless `core.hooksPath` is set; `handle_metadata` always goes in `.git/hooks`.

**If you added gitperms to hooks of your own, do not run the first `cp` or the
`ln`, which replace them.** Copy the changed gitperms lines into your hooks
instead. The comparison above always lists those hooks, so read them against
the clone's.

**However you installed gitperms, first look for a `post-index-change` hook of
your own.** `setup` in `v0.1.1` and earlier did not check for one, and the
first `cp` below replaces it. If you have one, leave `post-index-change` out
of that `cp`, and add the lines of the gitperms hook to the end of yours. They
finish with `exit 0`, so anything after them would not run.

```sh
hooks=$(git rev-parse --git-path hooks)
cp /path/to/gitperms/post-commit /path/to/gitperms/post-checkout \
   /path/to/gitperms/post-rewrite /path/to/gitperms/post-index-change \
   "$hooks"/
ln -sf post-checkout "$hooks"/post-merge
cp /path/to/gitperms/handle_metadata .git/hooks/
chmod 0755 "$hooks"/post-commit "$hooks"/post-checkout \
   "$hooks"/post-rewrite "$hooks"/post-index-change \
   .git/hooks/handle_metadata
```

Run the comparison again; it should print nothing, except for any hooks you
merged by hand.

### Step 2: the remote settings

There are two checks: one for a remote with another name, one for old forced
settings.

#### A remote that is not called `origin`

The `setup` in `v0.1.1` and earlier wrote its settings for `origin` even when
the repository had no such remote, so notes were never pushed to or fetched
from the real one. Look at what is set for `origin`:

```sh
git config --local --get-regexp '^remote\.origin\.'
```

If it prints nothing, or prints a `remote.origin.url` line, go on to the next
check. If it prints lines but no `remote.origin.url`, `origin` is not a real
remote. Remove those lines and add the settings under your remote's name, here
`upstream`:

```sh
git config --remove-section remote.origin
git config --add remote.upstream.push  HEAD
git config --add remote.upstream.push  refs/notes/gitperms:refs/notes/gitperms
git config --add remote.upstream.fetch refs/notes/gitperms:refs/notes/gitperms
```

Run the check again; it should print nothing. That finishes step 2, because
any old forced settings went with the section.

#### Old forced settings

Early versions of `setup`, all from before `v0.1.0`, forced every push and
fetch: a plain `git push` force-pushed every local branch and tag, and a plain
`git fetch` could overwrite notes you had not pushed. The install needs this
fix if either of these prints a line starting with `+refs/tags/` or
`+refs/notes/` (or, for push, `+refs/heads/`):

```sh
git config --get-all remote.origin.push
git config --get-all remote.origin.fetch
```

Replace the old settings. The first command removes every push line for
`origin`, so first copy any of your own that you want to keep from the output
above, and add them back afterwards. The second removes only the old tag and
notes fetch lines and keeps git's own:

```sh
git config --unset-all remote.origin.push
git config --unset-all remote.origin.fetch '^\+refs/(tags|notes)/'
git config --add remote.origin.push  HEAD
git config --add remote.origin.push  refs/notes/gitperms:refs/notes/gitperms
git config --add remote.origin.fetch refs/notes/gitperms:refs/notes/gitperms
```

Run the two `--get-all` commands again: push should show `HEAD` and the notes
line, and fetch should show git's `+refs/heads/*` line and the notes line,
with no other `+`.

## When push or fetch refuses the notes

If someone pushed notes you have not fetched while you made notes of your own,
the two have diverged. Push says "rejected ... refs/notes/gitperms (fetch
first)", fetch says "rejected ... (non-fast-forward)", and both exit 1.
Nothing is overwritten; you merge them.

Fetch the remote notes into a ref of their own (the empty `--refmap=` stops
git from also trying the refused update), then merge:

```sh
git fetch --refmap= origin refs/notes/gitperms:refs/notes/gitperms-origin
git notes --ref=gitperms merge refs/notes/gitperms-origin
```

If the two sides noted different commits, the merge finishes on its own; go to
[Clean up and push](#clean-up-and-push). If both noted the same commit, it
stops with a conflict for each such commit. Either
[settle every conflict the same way](#settle-every-conflict-the-same-way), or
[resolve each one by hand](#resolve-by-hand).

### Settle every conflict the same way

Abort the stopped merge, then run it again with a strategy:

```sh
git notes --ref=gitperms merge --abort
```

For every commit both sides noted, `ours` keeps your note and `theirs` takes
the remote's; the other notes merge as before. Run one of these, not both:

```sh
git notes --ref=gitperms merge -s ours refs/notes/gitperms-origin
```

```sh
git notes --ref=gitperms merge -s theirs refs/notes/gitperms-origin
```

Do not use the `union` or `cat_sort_uniq` strategies, and do not set
`notes.mergeStrategy` to either. They join the two notes line by line, which
is fine for text and wrong for a JSON note: the result is not valid JSON, and
every checkout of that commit then fails to restore anything.

Then go to [Clean up and push](#clean-up-and-push).

### Resolve by hand

Edit each file git names under `.git/NOTES_MERGE_WORKTREE` into one valid JSON
note, then run:

```sh
git notes --ref=gitperms merge --commit
```

### Clean up and push

Whichever way the merge finished, delete the extra ref and push:

```sh
git update-ref -d refs/notes/gitperms-origin
git push
```

[installing]: installing.md
[privileged]: trusting-notes.md#the-privileged-fields
[refused]: #when-push-or-fetch-refuses-the-notes
[stops]: rewriting-history.md#when-git-takes-a-restored-file-for-an-edited-one
[using]: using.md
