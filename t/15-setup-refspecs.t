#!/usr/bin/env perl

# The remote refspecs `setup` writes, exercised against a real bare origin.
#
# Each sandbox holds a bare origin.git and two clones of it: `a`, with gitperms
# installed by setup, and `b`, a collaborator using plain git. A bare `git push`
# or `git fetch` from `a` is then judged by what origin (or `a`) holds
# afterwards. Exit status is asserted only where the failure is itself the
# behaviour under test: a forced update exits 0, so a status check alone would
# pass the data loss this file exists to catch.

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Spec ();

use GitPerms::Test::Harness ();
use GitPerms::Test::Repo    qw( capture_in git_available new_repo git_in write_file commit_all );

plan skip_all => 'git is not available'
  if ! git_available();

my $setup = File::Spec->catfile( ( File::Spec->splitpath( GitPerms::Test::Harness::script_path() ) )[1], 'setup' );

#-------------------------------------------------------------------------------
# A seed repository with a commit on master, a branch `other` and a tag `v1`,
# cloned bare into origin.git, then cloned again as `a` (setup run into it) and
# `b`. Returns { origin => <path>, a => <clone>, b => <clone> }; a clone is a
# hashref git_in() accepts.

sub sandbox {

  my $seed = new_repo( name => 'seed' );

  write_file( $seed, 'file', "one\n" );
  commit_all( $seed, 'initial' );
  git_in( $seed, 'branch', 'other' );
  git_in( $seed, 'tag',    'v1' );

  my $origin = File::Spec->catdir( $seed->{ base }, 'origin.git' );

  git_in( $seed, 'clone', '--quiet', '--bare', $seed->{ root }, $origin );

  my %box = ( origin => $origin );

  for my $name ( qw( a b ) ) {

    my $dir = File::Spec->catdir( $seed->{ base }, $name );

    my ( undef, $err, $status ) = git_in( $seed, 'clone', '--quiet', $origin, $dir );

    die "clone $name failed: $err"
      if $status != 0;

    $box{ $name } = { base => $seed->{ base }, root => $dir, home => $seed->{ home }, env => $seed->{ env } };

  }

  my ( $out, $err, $status ) = capture_in( $seed->{ base }, $seed->{ env }, '/bin/sh', $setup, $box{ a }{ root } );

  die "setup failed (status $status): $out$err"
    if $status != 0;

  return \%box;

} ## end sub sandbox

#-------------------------------------------------------------------------------
# The object a ref names in origin, or undef when origin has no such ref.

sub origin_rev {

  my ( $box, $ref ) = @_;

  my ( $out, undef, $status ) = git_in( $box->{ a }, '--git-dir', $box->{ origin }, 'rev-parse', '--verify', '--quiet', $ref );

  return if $status != 0;

  chomp $out;

  return $out;

}

#-------------------------------------------------------------------------------

sub rev {

  my ( $clone, $ref ) = @_;

  my ( $out ) = git_in( $clone, 'rev-parse', '--verify', $ref );

  chomp $out;

  return $out;

}

#-------------------------------------------------------------------------------
# The gitperms note on $commit, read from a clone, or from origin when $clone
# is undef. undef when there is none.

sub note_on {

  my ( $box, $clone, $commit ) = @_;

  my @where = defined $clone ? () : ( '--git-dir', $box->{ origin } );

  my ( $out, undef, $status ) = git_in( $clone || $box->{ a }, @where, 'notes', '--ref', 'gitperms', 'show', $commit );

  return if $status != 0;

  return $out;

}

#-------------------------------------------------------------------------------
# A new commit in a clone; in `a` post-commit also writes a note for it.

sub commit_in {

  my ( $clone, $file ) = @_;

  write_file( $clone, $file, "$file\n" );

  my ( undef, $err, $status ) = commit_all( $clone, "add $file" );

  die "commit of $file failed: $err"
    if $status != 0;

  return rev( $clone, 'HEAD' );

}

#-------------------------------------------------------------------------------

sub add_note {

  my ( $clone, $commit, $text ) = @_;

  my ( undef, $err, $status ) = git_in( $clone, 'notes', '--ref', 'gitperms', 'add', '-f', '-m', $text, $commit );

  die "notes add failed: $err"
    if $status != 0;

  return;

}

#-------------------------------------------------------------------------------

subtest 'setup writes exactly the chosen refspecs' => sub {

  my $box = sandbox();

  my ( $push )  = git_in( $box->{ a }, 'config', '--get-all', 'remote.origin.push' );
  my ( $fetch ) = git_in( $box->{ a }, 'config', '--get-all', 'remote.origin.fetch' );

  is $push, "HEAD\nrefs/notes/gitperms:refs/notes/gitperms\n", 'push: the current branch and the gitperms notes';

  is $fetch, "+refs/heads/*:refs/remotes/origin/*\nrefs/notes/gitperms:refs/notes/gitperms\n",
    'fetch: the clone default plus unforced gitperms notes';

  unlike "$push$fetch", qr/tags/, 'no tag refspec in either direction';

};

#-------------------------------------------------------------------------------
# A repository with the named remotes and setup run on it. Returns the remote
# settings setup added, setup's output, and the repository.

sub setup_with_remotes {

  my ( @remotes ) = @_;

  my $repo = new_repo();

  git_in( $repo, 'remote', 'add', $_, "/nowhere/$_" ) for @remotes;

  my ( $out, $err, $status ) = capture_in( $repo->{ base }, $repo->{ env }, '/bin/sh', $setup, $repo->{ root } );

  is $status >> 8, 0, 'setup succeeds'
    or diag "$out$err";

  my ( $config ) = git_in( $repo, 'config', '--get-regexp', '^remote[.].*[.](push|fetch)$' );

  return ( [ grep { ! /refs\/heads/ } split /\n/, $config ], $out, $repo );

} ## end sub setup_with_remotes

#-------------------------------------------------------------------------------

sub lines_for {

  my ( $remote ) = @_;

  my $notes = 'refs/notes/gitperms:refs/notes/gitperms';

  return [ "remote.$remote.push HEAD", "remote.$remote.push $notes", "remote.$remote.fetch $notes" ];

}

#-------------------------------------------------------------------------------

subtest 'a single remote is configured under its own name' => sub {

  my ( $config ) = setup_with_remotes( 'up.stream' );

  is_deeply $config, lines_for( 'up.stream' ), 'the three lines name the one remote';

};

subtest 'origin is chosen among several remotes' => sub {

  my ( $config ) = setup_with_remotes( qw( alpha origin zeta ) );

  is_deeply $config, lines_for( 'origin' ), 'the three lines name origin';

};

#-------------------------------------------------------------------------------
# `git remote` also lists a name that only has settings, such as a prune
# preference in global config. With no URL there is nothing to push to.

subtest 'a remote that only has settings in global config does not count' => sub {

  for my $case ( [ ['upstream'], lines_for( 'upstream' ) ], [ [], [] ] ) {

    my ( $remotes, $expected ) = @$case;

    my $repo = new_repo();

    # The sandbox env already sets GIT_CONFIG_NOSYSTEM.
    $repo->{ env }{ GIT_CONFIG_GLOBAL } = write_file( $repo, '.git/global-config', "[remote \"origin\"]\n\tprune = true\n" );

    git_in( $repo, 'remote', 'add', $_, "/nowhere/$_" ) for @$remotes;

    my ( $listed ) = git_in( $repo, 'remote' );

    like $listed, qr/^origin$/m, 'git remote lists origin';

    my ( $out, $err, $status ) = capture_in( $repo->{ base }, $repo->{ env }, '/bin/sh', $setup, $repo->{ root } );

    is $status >> 8, 0, 'setup succeeds'
      or diag "$out$err";

    my ( $config ) = git_in( $repo, qw( config --local --get-regexp ), '^remote[.].*[.](push|fetch)$' );

    is_deeply [ grep { ! m{refs/heads} } split /\n/, $config ], $expected,
      'with ' . @$remotes . ' real remotes, origin is not configured';

  } ## end for my $case ( [ [...]])
};

for my $remotes ( [], [qw( alpha beta )] ) {

  subtest 'no origin and ' . @$remotes . ' other remotes: nothing is guessed' => sub {

    my ( $config, $out, $repo ) = setup_with_remotes( @$remotes );

    is_deeply $config, [], 'no remote settings are written';

    like $out, qr/^  git config --add remote[.]<remote>[.]\Q$_\E$/m, "setup prints the $_ line to run"
      for 'push HEAD', map { "$_ refs/notes/gitperms:refs/notes/gitperms" } qw( push fetch );

    my ( undef, $err, $status ) = git_in( $repo, qw( remote add origin /nowhere/origin ) );

    is $status >> 8, 0, 'and a remote named origin can still be added'
      or diag $err;

  };
} ## end for my $remotes ( ...)

subtest 'a bare push does not force a stale branch onto origin' => sub {

  my $box = sandbox();

  # `a` keeps a local `other` that falls one commit behind once `b` pushes.
  git_in( $box->{ a }, 'branch', '--quiet', 'other', 'origin/other' );

  git_in( $box->{ b }, 'checkout', '--quiet', 'other' );

  my $ahead = commit_in( $box->{ b }, 'other-ahead' );

  git_in( $box->{ b }, 'push', '--quiet', 'origin', 'other' );

  commit_in( $box->{ a }, 'work' );

  my ( undef, $err ) = git_in( $box->{ a }, 'push' );

  is origin_rev( $box, 'refs/heads/other' ), $ahead, "origin's other still carries b's commit"
    or diag $err;

};

subtest 'a bare push publishes the current branch and its note' => sub {

  my $box = sandbox();

  my $head = commit_in( $box->{ a }, 'work' );

  my ( undef, $err, $status ) = git_in( $box->{ a }, 'push' );

  is $status >> 8, 0, 'the push exits 0'
    or diag $err;

  is origin_rev( $box, 'refs/heads/master' ), $head, "origin's master is a's new commit";

  like note_on( $box, undef, $head ), qr/"work"/, "origin holds post-commit's note for it";

};

subtest 'a bare push leaves a locally re-pointed tag alone on origin' => sub {

  my $box = sandbox();

  my $tagged = origin_rev( $box, 'refs/tags/v1' );

  commit_in( $box->{ a }, 'work' );

  git_in( $box->{ a }, 'tag', '-f', 'v1', 'HEAD' );

  my ( undef, $err ) = git_in( $box->{ a }, 'push' );

  is origin_rev( $box, 'refs/tags/v1' ), $tagged, "origin's v1 has not moved"
    or diag $err;

};

subtest 'a bare push from a branch with no upstream publishes it' => sub {

  # A stated cost of pushing HEAD, pinned so a change to it is deliberate.
  my $box = sandbox();

  git_in( $box->{ a }, 'checkout', '--quiet', '-b', 'topic' );

  my $head = commit_in( $box->{ a }, 'topic-work' );

  git_in( $box->{ a }, 'push' );

  is origin_rev( $box, 'refs/heads/topic' ), $head, 'origin has topic at a\'s commit';

};

subtest 'a bare push from a detached HEAD fails and changes nothing' => sub {

  my $box = sandbox();

  my $before = origin_rev( $box, 'refs/heads/master' );

  git_in( $box->{ a }, 'checkout', '--quiet', '--detach' );

  my $head = commit_in( $box->{ a }, 'detached-work' );

  my ( undef, $err, $status ) = git_in( $box->{ a }, 'push' );

  isnt $status >> 8, 0, 'the push exits non-zero';

  like $err, qr/not a full refname/, 'git names the reason'
    or diag $err;

  is origin_rev( $box, 'refs/heads/master' ), $before, "origin's master has not moved";

  is note_on( $box, undef, $head ), undef, 'and no note reached origin';

};

subtest 'a bare push with diverged notes is refused, not forced' => sub {

  my $box = sandbox();

  my $base = rev( $box->{ b }, 'HEAD' );

  add_note( $box->{ b }, $base, 'from b' );

  git_in( $box->{ b }, 'push', '--quiet', 'origin', 'refs/notes/gitperms' );

  my $head = commit_in( $box->{ a }, 'work' );

  my ( undef, $err, $status ) = git_in( $box->{ a }, 'push' );

  isnt $status >> 8, 0, 'the push exits non-zero';

  like $err, qr/rejected.*refs\/notes\/gitperms/, 'the notes ref is the one rejected'
    or diag $err;

  is note_on( $box, undef, $base ), "from b\n", "b's note is still on origin";

  is origin_rev( $box, 'refs/heads/master' ), $head, 'the branch itself was still pushed';

};

subtest 'a bare fetch brings in notes it can fast-forward' => sub {

  my $box = sandbox();

  my $base = rev( $box->{ b }, 'HEAD' );

  add_note( $box->{ b }, $base, 'from b' );

  git_in( $box->{ b }, 'push', '--quiet', 'origin', 'refs/notes/gitperms' );

  my ( undef, $err, $status ) = git_in( $box->{ a }, 'fetch', '--quiet' );

  is $status >> 8, 0, 'the fetch exits 0'
    or diag $err;

  is note_on( $box, $box->{ a }, $base ), "from b\n", "a now has b's note";

};

subtest 'a bare fetch does not overwrite an unpushed local note' => sub {

  my $box = sandbox();

  my $base = rev( $box->{ b }, 'HEAD' );

  add_note( $box->{ a }, $base, 'from a' );

  add_note( $box->{ b }, $base, 'from b' );

  git_in( $box->{ b }, 'push', '--quiet', 'origin', 'refs/notes/gitperms' );

  my ( undef, $err, $status ) = git_in( $box->{ a }, 'fetch' );

  is note_on( $box, $box->{ a }, $base ), "from a\n", "a's own note survived the fetch"
    or diag $err;

  isnt $status >> 8, 0, 'the fetch exits non-zero, so the divergence is not silent';

};

done_testing();
