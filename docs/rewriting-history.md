# Amend, rebase and cherry-pick

An amend or a rebase makes new commits, and the `post-commit` hook writes a
fresh note for each from the files as they are on disk. During a rebase the
files have the modes git's checkout gives them (a 0700 file comes back 0755),
so the fresh note alone would lose what was recorded. The exception is
`git rebase --apply`, which does not run `post-commit`; the notes for its
commits are [made when the rebase finishes](#notes-under-git-rebase---apply).

The `post-rewrite` hook prevents that loss by carrying records over from the
old commits' notes. Git gives the hook each old commit and its replacement,
and the hook runs `handle_metadata --rewrite amend` or `--rewrite rebase`.

## Which record is kept

A note holds one record per file; hard-linked files share one record that
names each of their paths. A record from the old commit's note is carried
across when every path it names is unchanged, meaning the same mode and the
same object in both commits. A path whose content changed in the rewrite keeps
its fresh record. Which record wins depends on the rewrite:

- After an amend, the fresh record wins, because an amend does not touch your
  files and `post-commit` saw exactly what you have. A carried record only
  fills in a path the fresh note has nothing for.
- After a rebase, a record carried from the old commit replaces the fresh one.
- A rebased commit also takes a path's record from its parent, when that
  parent was rewritten earlier in the same rebase and the path is the same in
  both. This matters when you move a fixup ahead of commits that do not change
  its file. Their copies of the file then differ from their old copies, so
  their old records no longer match, and each takes the record from its
  rewritten parent instead.
- There is an exception to taking the parent's record. When the old commit had
  itself changed the path's record (0700 to 0750, say, which git cannot see)
  and the rebase left the file's content alone, the commit's own record wins.
- A permission you change at an `edit` stop and amend is kept, on that commit
  and on the commits replayed after it, even when a later fixup in the same
  rebase rewrites the file.

One change at an `edit` stop may not be kept: setting a file to exactly the
mode a checkout gives it (0755, say). gitperms cannot always tell that from
the checkout's own work, and may put the recorded mode back. Set that mode
after the rebase finishes, and amend.

## Notes under git rebase --apply

`git rebase --apply` does not run `post-commit`, so its new commits have no
fresh notes. When the rebase finishes, the `post-rewrite` hook makes a note
for each one from two others:

1. It starts from the note of the commit the new one now follows, and keeps
   the records whose paths are unchanged between those two commits.
2. It adds the old commit's records for paths that are unchanged between the
   old commit and the new one. Where both notes have a record, the old
   commit's wins.

A path that neither note describes gets no record. The usual case is a file
merged from edits on both sides. It stays at the mode the checkout gave it,
and your next commit records that mode, so set the mode you want before you
commit.

If the old commit had no note, the new commit gets none either.

A permission you change at a conflict stop and amend is kept, on that commit
and on the commits replayed after it, as it is at an `edit` stop. Here too, a
file set to exactly the mode a checkout gives it (0755, say) may not keep that
mode.

## Your files after a rebase

When a rebase finishes, the `post-rewrite` hook also restores the files from
the new HEAD's note, so your next commit does not record the checkout's modes.
This restore does not happen at an `edit` stop or a conflict stop, where the
files hold the checkout's modes until the rebase finishes. Hooks from before
`v0.1.0` do not do this; see [Updating an earlier install][updating].

The restore does not cover a file that `--autostash` set aside. It comes back
at git's default mode, and `--set` skips it while its changes are uncommitted.
Set its mode back by hand before you commit it.

## When git takes a restored file for an edited one

Restoring a file changes its times or mode, and git can then take it for a
file you edited, although `git status` shows nothing to commit.

**During a rebase**, the `post-index-change` hook prevents this. Without the
hook, a rebase can stop with "Your local changes to the following files would
be overwritten by merge" when it replays a commit that changes a restored
file. You can still see this if your install lacks the hook (see [Updating an
earlier install][updating]) or your git is older than 2.22, which does not run
that hook. If a rebase stops this way, refresh git's index and carry on:

```sh
git update-index --refresh
git rebase --continue
```

**`git reset --keep` straight after a checkout** can fail with "Entry
'app.conf' not uptodate. Cannot merge.", with the name of one of your files in
place of `app.conf`. The hook does not cover this. Refresh the index with the
command below, then run the reset again:

```sh
git update-index --refresh
```

## Cherry-pick

`git cherry-pick` does not carry notes. The new commit's note records the
files the pick wrote at the modes a checkout gives them, not at the modes in
the picked commit's note. Set those modes by hand and amend.

[updating]: updating-and-recovery.md#updating-an-earlier-install
