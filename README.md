# gitperms

Git records a file's content and whether it is executable, and nothing else.
gitperms records the rest of each tracked file's metadata in a git note on
every commit, and puts it back when you check that commit out.

## Why

Use gitperms when files in a repository need permissions that git would lose.
It records and restores:

- the ordinary permission bits (read, write and execute)
- access and modification times ([access times are best-effort][atime])
- hard links between tracked files with the same content
- the SELinux context, restored with restorecon(8) when SELinux is enforcing

It also records setuid, setgid and sticky bits, owner and group, and
ext2-style attribute flags (the ones chattr(1) sets). It puts those back only
in a repository [whose own config turns that on][privileged].

## Install

gitperms runs on Linux and needs git 2.18 or later and Perl 5.14 or later,
with no modules beyond those Perl ships with. Clone it anywhere, check out the
newest release, read `setup` (it is short), and run it on the repository you
want to track:

```sh
git clone https://github.com/harleypig/gitperms
git -C gitperms checkout "$(git -C gitperms tag -l 'v*' --sort=-v:refname | head -n 1)"
gitperms/setup /path/to/your/repo
```

gitperms is pre-stable: any `v0` release can break what you have, so [stay on
an exact tag][version].

`setup` installs git hooks and adds push and fetch settings, which change what
a plain `git push` sends. [Installing gitperms][installing] lists both, and
says what to do if you already have hooks.

## Use

Commit and check out as usual; the hooks do the work. Here a file keeps its
0640 mode after git deletes it and writes it again:

```console
$ chmod 640 app.conf
$ git add app.conf
$ git commit -q -m 'Add app.conf'
$ git checkout -q HEAD~1
$ git checkout -q -
$ stat -c '%a %n' app.conf
640 app.conf
```

To restore the files by hand, run the tool from the top level of the main
checkout. It prints what it sets on each file; these are the lines for
`app.conf`:

```console
$ .git/hooks/handle_metadata --set
chmod 0640, app.conf
touch -a 1798009243 -m 1798009243 app.conf
Done setting ...
```

`handle_metadata --help` lists the options, and [Using gitperms][using]
covers running the tool by hand.

The notes live under `refs/notes/gitperms` and travel with the repository when
you push and fetch. **Fetch them only from a remote where you trust everyone
with push access**: a note can change the mode of any tracked file. See
[Trusting the notes][trusting].

## Documentation

- [Installing gitperms][installing]: choosing a version, what `setup` changes,
  and adding gitperms to hooks you already have.
- [Using gitperms][using]: the commands, which files are skipped, and what
  happens when a note cannot be used.
- [Amend, rebase and cherry-pick][rewriting]: what happens to the notes, and
  the cases that are not covered.
- [Trusting the notes][trusting]: what a fetched note can do, and the settings
  that limit it.
- [Updating an install and recovering diverged notes][updating]: moving to a
  newer gitperms, and merging notes that have diverged from the remote's.

## Contributing

Comments and submissions are welcome in the [issues][issues].

## License

MIT; see [`LICENSE`](LICENSE).

[atime]: docs/using.md#access-times-are-best-effort
[installing]: docs/installing.md
[issues]: https://github.com/harleypig/gitperms/issues
[privileged]: docs/trusting-notes.md#the-privileged-fields
[rewriting]: docs/rewriting-history.md
[trusting]: docs/trusting-notes.md
[updating]: docs/updating-and-recovery.md
[using]: docs/using.md
[version]: docs/installing.md#choosing-a-version
