# Amend, rebase and cherry-pick

An amend or a rebase makes new commits, and the `post-commit` hook writes a
fresh note for each from the files as they are on disk. The exception is
`git rebase --apply`, which [writes no notes](#your-files-after-a-rebase).
During a rebase the files have the modes git's checkout gives them (a 0700
file comes back 0755), so the fresh note alone would lose what was recorded.

The `post-rewrite` hook fixes that by carrying records over from the old
commits' notes. Git gives the hook each old commit and its replacement, and
the hook runs `handle_metadata --rewrite amend` or `--rewrite rebase`.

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

## Your files after a rebase

When a rebase finishes, the `post-rewrite` hook also restores the files from
the new HEAD's note, so your next commit does not record the checkout's modes.
This restore does not happen at an `edit` stop or a conflict stop, where the
files hold the checkout's modes until the rebase finishes. Hooks from before
`v0.1.0` do not do this; see [Updating an earlier install][updating]. The
restore does not cover two cases:

- `git rebase --apply` writes no notes for the commits it rebases, so there is
  nothing to restore from. The hooks say nothing about it; `--set` run by hand
  says the commit has no note.
- A file that `--autostash` set aside comes back at git's default mode, and
  `--set` skips it while its changes are uncommitted. Set its mode back by
  hand before you commit it.

## Cherry-pick

`git cherry-pick`, like `git rebase --apply`, does not carry notes. The new
commit's note records the files the pick wrote at the modes a checkout gives
them, not at the modes in the picked commit's note. Set those modes by hand
and amend.

[updating]: updating-and-recovery.md#updating-an-earlier-install
