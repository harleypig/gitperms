#!/usr/bin/env perl

# When post-checkout restores recorded times and modes, that must not make a
# rebase stop on a clean tree (#73). git loads the index before it runs that
# hook, writes the same entries back afterwards, and then refuses to replay a
# commit over a file whose times no longer match them. post-index-change
# refreshes the index after that write.
#
# Every file is dated well before the test runs, so the restore always moves
# its times and no result depends on how fast the test is.

## no critic qw( ValuesAndExpressions::ProhibitLeadingZeros Lax::ProhibitLeadingZeros::ExceptChmod )

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Spec ();
use JSON::PP   ();

use GitPerms::Test::Harness ();
use GitPerms::Test::Repo    qw( capture_in git_available new_repo git_in write_file commit_all );

plan skip_all => 'git is not available'
  if ! git_available();

my ( $git_version ) = capture_in( undef, {}, 'git', '--version' );
my ( $major, $minor ) = $git_version =~ /(\d+)[.](\d+)/;

plan skip_all => 'git before 2.22 has no post-index-change hook'
  if $major < 2 || ( $major == 2 && $minor < 22 );

my $OLD = 1_600_000_000;

my $setup = File::Spec->catfile( ( File::Spec->splitpath( GitPerms::Test::Harness::script_path() ) )[1], 'setup' );

#-------------------------------------------------------------------------------

sub installed_repo {

  my $repo = new_repo();

  my ( $out, $err, $status ) = capture_in( $repo->{ base }, $repo->{ env }, '/bin/sh', $setup, $repo->{ root } );

  die "setup failed (status $status): $out$err"
    if $status != 0;

  return $repo;

}

#-------------------------------------------------------------------------------
# Write $name with $content and $mode, dated $OLD, and commit it.

sub commit_file {

  my ( $repo, $name, $mode, $content, @commit_args ) = @_;

  my $path = write_file( $repo, $name, $content );

  chmod $mode, $path;
  utime $OLD, $OLD, $path;

  git_in( $repo, 'add', $name );
  git_in( $repo, 'commit', '--quiet', ( @commit_args ? @commit_args : ( '-m', "$name $content" ) ) );

  return;

}

#-------------------------------------------------------------------------------
# git in $dir. $todo is perl code run on each line of the rebase's todo list.

sub git_at {

  my ( $repo, $dir, $todo, @args ) = @_;

  my %env = ( %{ $repo->{ env } }, GIT_EDITOR => 'true', GIT_SEQUENCE_EDITOR => defined $todo ? "'$^X' -pi -e '$todo'" : 'true' );

  return capture_in( $dir, \%env, 'git', @args );

}

#-------------------------------------------------------------------------------

sub mode_of {

  my ( $dir, $name ) = @_;

  return sprintf '%04o', ( stat File::Spec->catfile( $dir, $name ) )[2] & 07777;

}

#-------------------------------------------------------------------------------

sub note_modes {

  my ( $repo, $dir, $commit ) = @_;

  my ( $out ) = git_in( $repo, '-C', $dir, 'notes', '--ref', 'gitperms', 'show', $commit );

  my $note = eval { JSON::PP->new->decode( $out ) } || {};

  my %mode;

  for my $md ( values %$note ) {
    for my $record ( values %$md ) {
      $mode{ $_ } = $record->{ chmod } for @{ $record->{ name } };
    }
  }

  return \%mode;

} ## end sub note_modes

#-------------------------------------------------------------------------------
# Run a rebase in $dir and check that it finished, on a clean tree, with
# `keep` at its recorded mode (0700) and mtime on disk, and at 0700 in HEAD's
# note.

sub rebase_completes {

  my ( $repo, $dir, $todo, @args ) = @_;

  my ( undef, $err, $status ) = git_at( $repo, $dir, $todo, 'rebase', '--quiet', @args );

  is $status >> 8, 0, 'the rebase finished'
    or diag $err;

  unlike $err, qr/would be overwritten/, 'and did not take a clean file for an edited one';

  my ( $state ) = git_in( $repo, '-C', $dir, 'status', '--porcelain' );

  is $state, q{}, 'the tree is clean';

  is mode_of( $dir, 'keep' ), '0700', 'keep is at its recorded mode';

  is( ( stat File::Spec->catfile( $dir, 'keep' ) )[9], $OLD, 'and its recorded mtime' );

  is note_modes( $repo, $dir, 'HEAD' )->{ keep }, '0700', q{HEAD's note records keep at 0700};

  return;

} ## end sub rebase_completes

#-------------------------------------------------------------------------------
# base, one (adds file), two (adds other), and a fixup of one.

sub fixup_history {

  my $repo = installed_repo();

  commit_file( $repo, 'keep',  0700, "keep\n" );
  commit_file( $repo, 'file',  0600, "one\n" );
  commit_file( $repo, 'other', 0600, "two\n" );
  commit_file( $repo, 'file',  0600, "one\nfixed\n", '--fixup=HEAD~1' );

  return $repo;

}

#-------------------------------------------------------------------------------
# `side` edits the last line of file; master moves on by a commit of its own
# to $upstream. The ordinary rebase onto a branch that has moved.

sub diverged_history {

  my ( $upstream, $content ) = @_;

  my $repo = installed_repo();

  commit_file( $repo, 'keep', 0700, "keep\n" );
  commit_file( $repo, 'file', 0600, join q{}, map { "$_\n" } 1 .. 9 );

  git_in( $repo, 'branch', 'side' );

  commit_file( $repo, $upstream, 0600, $content );

  git_in( $repo, 'checkout', '--quiet', 'side' );

  commit_file( $repo, 'file', 0600, join q{}, map { "$_\n" } 1 .. 8, 'side' );

  return $repo;

} ## end sub diverged_history

#-------------------------------------------------------------------------------

subtest 'autosquash: a first commit left in place, then a fixup to its file' => sub {

  my $repo = fixup_history();

  rebase_completes( $repo, $repo->{ root }, undef, '-i', '--autosquash', 'HEAD~3' );

  is mode_of( $repo->{ root }, 'other' ), '0600', 'other is back at 0600';

  is note_modes( $repo, $repo->{ root }, 'HEAD~1' )->{ keep }, '0700', 'and the fixed-up commit records keep at 0700 too';

};

subtest 'a commit marked fixup by hand, nothing reordered' => sub {

  my $repo = installed_repo();

  commit_file( $repo, 'keep',  0700, "keep\n" );
  commit_file( $repo, 'file',  0600, "one\n" );
  commit_file( $repo, 'file',  0600, "one\ntwo\n" );
  commit_file( $repo, 'other', 0600, "three\n" );

  rebase_completes( $repo, $repo->{ root }, 's/^pick/fixup/ if $. == 2', '-i', 'HEAD~3' );

  my ( $count ) = git_in( $repo, 'rev-list', '--count', 'HEAD' );

  is $count + 0, 3, 'the two commits are one';

};

subtest 'an ordinary rebase onto a branch that has moved' => sub {

  my $repo = diverged_history( 'upstream', "upstream\n" );

  rebase_completes( $repo, $repo->{ root }, undef, 'master' );

  is mode_of( $repo->{ root }, 'file' ), '0600', 'the file the commit edits is back at 0600';

  is mode_of( $repo->{ root }, 'upstream' ), '0600', 'and so is the one that came from upstream';

  is note_modes( $repo, $repo->{ root }, 'HEAD' )->{ upstream }, '0600', 'which the new commit records at 0600';

};

subtest 'the same, where upstream edits the same file' => sub {

  my $repo = diverged_history( 'file', join q{}, map { "$_\n" } 'master', 2 .. 9 );

  rebase_completes( $repo, $repo->{ root }, undef, 'master' );

};

subtest 'in a linked worktree' => sub {

  my $repo = diverged_history( 'upstream', "upstream\n" );

  my $linked = File::Spec->catdir( $repo->{ base }, 'linked' );

  git_in( $repo, 'checkout', '--quiet', 'master' );
  git_in( $repo, 'worktree', 'add', $linked, 'side' );

  rebase_completes( $repo, $linked, undef, 'master' );

};

#-------------------------------------------------------------------------------
# --rebase-merges starts with a reset, which writes the loaded index once
# more after the first command has begun.

subtest 'a rebase that keeps merges' => sub {

  my $repo = diverged_history( 'upstream', "upstream\n" );

  git_in( $repo, 'checkout', '--quiet', '-b', 'topic' );
  commit_file( $repo, 'topic', 0600, "topic\n" );
  git_in( $repo, 'checkout', '--quiet', 'side' );
  commit_file( $repo, 'more', 0600, "more\n" );
  git_in( $repo, 'merge', '--quiet', '--no-edit', 'topic' );
  commit_file( $repo, 'last', 0600, "last\n" );

  rebase_completes( $repo, $repo->{ root }, undef, '--rebase-merges', 'master' );

};

#-------------------------------------------------------------------------------
# Before one of its writes, git checks that the index file on disk still has
# the checksum it had when git loaded it. index.skipHash, which
# feature.manyFiles turns on, makes that check always pass.

subtest 'with index.skipHash' => sub {

  my $repo = diverged_history( 'upstream', "upstream\n" );

  git_in( $repo, 'config', 'index.skipHash', 'true' );

  rebase_completes( $repo, $repo->{ root }, undef, 'master' );

};

#-------------------------------------------------------------------------------

subtest 'a file really edited still stops the rebase from starting' => sub {

  my $repo = diverged_history( 'upstream', "upstream\n" );

  write_file( $repo, 'file', "edited\n" );

  my ( undef, $err, $status ) = git_at( $repo, $repo->{ root }, undef, 'rebase', '--quiet', 'master' );

  isnt $status >> 8, 0, 'git refuses';

  like $err, qr/unstaged changes/, 'because of the edit';

};

subtest 'post-index-change outside a rebase, and with the index locked' => sub {

  my $repo = installed_repo();

  commit_file( $repo, 'file', 0600, "one\n" );

  my $file  = File::Spec->catfile( $repo->{ root }, 'file' );
  my $index = File::Spec->catfile( $repo->{ root }, '.git', 'index' );
  my $lock  = "$index.lock";
  my $state = File::Spec->catdir( $repo->{ root }, '.git', 'rebase-merge' );

  my $hook  = sub { capture_in( $repo->{ root }, $repo->{ env }, '.git/hooks/post-index-change', 1, 0 ) };
  my $stale = sub { ( git_in( $repo, 'diff-files', '--name-only' ) )[0] };

  utime $OLD + 1, $OLD + 1, $file;

  is $stale->(), "file\n", 'the index no longer matches the file';

  my ( $out, $err, $status ) = $hook->();

  is "$status$out$err", '0', 'with no rebase in progress the hook succeeds and says nothing';

  is $stale->(), "file\n", 'and leaves the index alone';

  mkdir $state or die "mkdir $state: $!";
  open my $fh, '>', $lock or die "create $lock: $!";
  close $fh;

  ( $out, $err, $status ) = $hook->();

  is "$status$out$err", '0', 'with the index locked by another command it succeeds and says nothing';

  ok -e $lock, 'and the other command still holds its lock';

  unlink $lock;

  my $trace = File::Spec->catfile( $repo->{ base }, 'trace' );

  capture_in( $repo->{ root }, { %{ $repo->{ env } }, GIT_TRACE => $trace }, '.git/hooks/post-index-change', 1, 0 );

  is $stale->(), q{}, 'once unlocked it refreshes the index';

  open my $in, '<', $trace or die "read $trace: $!";
  my $traced = do { local $/; <$in> };
  close $in;

  like $traced, qr/update-index/, 'the trace saw the refresh';

  unlike $traced, qr/post-index-change/, 'which does not run the hook again';

};

done_testing();
