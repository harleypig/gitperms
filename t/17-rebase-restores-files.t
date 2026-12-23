#!/usr/bin/env perl

# The work tree after a rewrite, run for real through the installed hooks
# (#47). A rebase checks out every commit it replays, so it leaves the files
# at the modes a checkout gives; post-rewrite has to put back what HEAD's
# note records, or the next commit records the checkout's modes instead. An
# amend writes no file, but one that gives back the commit it replaced (same
# tree, parents, message and second) arrives with that commit's note already
# in place.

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
# path -> chmod from the note on HEAD of $dir, or undef when there is no
# usable note.

sub note_modes {

  my ( $repo, $dir ) = @_;

  my ( $out, undef, $status ) = git_in( $repo, '-C', $dir, 'notes', '--ref', 'gitperms', 'show', 'HEAD' );

  return if $status != 0;

  my $note = eval { JSON::PP->new->decode( $out ) }
    or return;

  my %mode;

  for my $md ( values %$note ) {
    for my $record ( values %$md ) {
      $mode{ $_ } = $record->{ chmod } for @{ $record->{ name } };
    }
  }

  return \%mode;

} ## end sub note_modes

#-------------------------------------------------------------------------------

sub mode_of {

  my ( $path ) = @_;

  return sprintf '%04o', ( stat $path )[2] & 07777;

}

#-------------------------------------------------------------------------------
# git in $dir, with GIT_EDITOR set so `rebase --continue` does not wait.

sub git_at {

  my ( $repo, $dir, @args ) = @_;

  return capture_in( $dir, { %{ $repo->{ env } }, GIT_EDITOR => 'true' }, 'git', @args );

}

#-------------------------------------------------------------------------------
# master holds `plain` (0600), then adds `second`; `side` is cut from the
# first commit and holds `sidefile` at 0700, a mode no checkout writes.

sub forked_history {

  my $repo = installed_repo();

  chmod 0600, write_file( $repo, 'plain', "plain\n" );
  commit_all( $repo, 'one' );

  git_in( $repo, 'branch', 'side' );

  write_file( $repo, 'second', "second\n" );
  commit_all( $repo, 'second' );

  return $repo;

}

#-------------------------------------------------------------------------------

sub commit_sidefile {

  my ( $repo, $dir ) = @_;

  my $file = File::Spec->catfile( $dir, 'sidefile' );

  open my $fh, '>', $file or die "create $file: $!";
  print { $fh } "side\n";
  close $fh or die "close $file: $!";

  chmod 0700, $file;

  git_at( $repo, $dir, 'add', 'sidefile' );
  git_at( $repo, $dir, 'commit', '--quiet', '-m', 'side' );

  return $file;

} ## end sub commit_sidefile

#-------------------------------------------------------------------------------
# Replace the installed post-commit hook with $body.

sub replace_post_commit {

  my ( $repo, $body ) = @_;

  my $hook = write_file( $repo, '.git/hooks/post-commit', "#!/bin/sh\n$body\n" );

  chmod 0755, $hook;

  return;

}

#-------------------------------------------------------------------------------
# Rebase `side`, holding sidefile, onto master from $dir and check the work
# tree and the next commit.

sub rebase_restores {

  my ( $repo, $dir ) = @_;

  my $sidefile = commit_sidefile( $repo, $dir );

  my ( undef, $err, $status ) = git_at( $repo, $dir, 'rebase', '--quiet', 'master' );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  is mode_of( $sidefile ), '0700', 'sidefile is back at 0700 with no --set run by hand';

  is mode_of( File::Spec->catfile( $dir, 'plain' ) ), '0600', 'and plain, untouched by the rebase, is still 0600';

  open my $fh, '>', File::Spec->catfile( $dir, 'later' ) or die "create later: $!";
  print { $fh } "later\n";
  close $fh or die "close later: $!";

  git_at( $repo, $dir, 'add', 'later' );
  git_at( $repo, $dir, 'commit', '--quiet', '-m', 'later' );

  is note_modes( $repo, $dir )->{ sidefile }, '0700', 'the next commit records sidefile at 0700';

  return;

} ## end sub rebase_restores

#-------------------------------------------------------------------------------

subtest 'a rebase leaves the files at the modes HEAD records' => sub {

  my $repo = forked_history();

  git_in( $repo, 'checkout', '--quiet', 'side' );

  rebase_restores( $repo, $repo->{ root } );

};

subtest 'in a linked worktree' => sub {

  my $repo = forked_history();

  my $linked = File::Spec->catdir( $repo->{ base }, 'linked' );

  git_in( $repo, 'worktree', 'add', '--quiet', $linked, 'side' );

  rebase_restores( $repo, $linked );

};

#-------------------------------------------------------------------------------
# post-rewrite runs once, when the rebase has finished. While it is stopped
# the work tree is the user's, and nothing restores over it.

subtest 'a rebase stopped for a conflict restores only once it finishes' => sub {

  my $repo = installed_repo();

  write_file( $repo, 'c', "base\n" );
  commit_all( $repo, 'one' );

  git_in( $repo, 'branch', 'side' );

  write_file( $repo, 'c', "master\n" );
  commit_all( $repo, 'master changes c' );

  git_in( $repo, 'checkout', '--quiet', 'side' );

  my $sidefile = commit_sidefile( $repo, $repo->{ root } );

  write_file( $repo, 'c', "side\n" );
  commit_all( $repo, 'side changes c' );

  my ( undef, $err, $status ) = git_at( $repo, $repo->{ root }, 'rebase', '--quiet', 'master' );

  isnt $status >> 8, 0, 'the rebase stopped on the conflict';

  isnt mode_of( $sidefile ), '0700', 'nothing has restored sidefile while the rebase is stopped';

  write_file( $repo, 'c', "resolved\n" );
  git_in( $repo, 'add', 'c' );

  ( undef, $err, $status ) = git_at( $repo, $repo->{ root }, 'rebase', '--continue' );

  is $status >> 8, 0, 'the rebase finished'
    or diag $err;

  is mode_of( $sidefile ), '0700', 'and then sidefile is back at 0700';

};

#-------------------------------------------------------------------------------
# git puts an autostash back after post-rewrite has run, so the content
# change is never under the restore. The mode the file ends at is git's.

subtest 'an autostashed change survives the restore' => sub {

  my $repo = forked_history();

  git_in( $repo, 'checkout', '--quiet', 'side' );

  my $sidefile = commit_sidefile( $repo, $repo->{ root } );
  my $plain    = File::Spec->catfile( $repo->{ root }, 'plain' );

  write_file( $repo, 'plain', "plain, edited\n" );

  my ( undef, $err, $status ) = git_at( $repo, $repo->{ root }, 'rebase', '--quiet', '--autostash', 'master' );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  open my $fh, '<', $plain or die "read plain: $!";
  my $content = do { local $/; <$fh> };
  close $fh;

  is $content, "plain, edited\n", 'the uncommitted edit is back';

  is mode_of( $sidefile ), '0700', 'and sidefile is restored';

};

#-------------------------------------------------------------------------------
# The sandbox pins every commit date, so an amend that changes no content
# and no message produces the very commit it replaced -- the same-second
# case, made certain.

subtest 'an amend that gives back the same commit records the new mode' => sub {

  my $repo = installed_repo();

  my $plain = write_file( $repo, 'plain', "plain\n" );

  chmod 0600, $plain;
  commit_all( $repo, 'one' );

  my ( $before ) = git_in( $repo, 'rev-parse', 'HEAD' );

  chmod 0640, $plain;

  my ( undef, $err, $status ) = git_in( $repo, 'commit', '--quiet', '--amend', '--no-edit' );

  my ( $after ) = git_in( $repo, 'rev-parse', 'HEAD' );

  is $after, $before, 'the amend gave back the same commit id';

  is $status >> 8, 0, 'the amend succeeded';

  is $err, q{}, 'and no hook complained';

  is note_modes( $repo, $repo->{ root } )->{ plain }, '0640', 'the note records the amended 0640';

  is mode_of( $plain ), '0640', 'and the file is left at 0640';

};

#-------------------------------------------------------------------------------
# The rebase-side twin of the case above: a commit replayed onto the parent
# it already had, in the same second, comes back with its own id. Its note
# holds the 0700 the work tree has just lost, and post-commit must not
# replace it with what the checkout wrote.

subtest 'a rebase that replays a commit unchanged keeps its note' => sub {

  my $repo = forked_history();

  git_in( $repo, 'checkout', '--quiet', 'side' );

  my $sidefile = commit_sidefile( $repo, $repo->{ root } );

  my ( $before ) = git_in( $repo, 'rev-parse', 'HEAD' );

  my ( undef, $err, $status ) = git_at( $repo, $repo->{ root }, 'rebase', '--quiet', '--force-rebase', 'HEAD~1' );

  my ( $after ) = git_in( $repo, 'rev-parse', 'HEAD' );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  is $after, $before, 'the replayed commit has the same id';

  unlike $err, qr/already has/, 'no hook complained about the note already there';

  is note_modes( $repo, $repo->{ root } )->{ sidefile }, '0700', 'the note still records 0700';

  is mode_of( $sidefile ), '0700', 'and sidefile is restored to it';

};

#-------------------------------------------------------------------------------
# A rebase that succeeded stays a success whatever HEAD's note holds: the
# restore says why it did nothing, and changes no file.

subtest 'a bad note on HEAD does not turn the rebase into a failure' => sub {

  my $repo = forked_history();

  git_in( $repo, 'checkout', '--quiet', 'side' );

  my $sidefile = commit_sidefile( $repo, $repo->{ root } );

  replace_post_commit( $repo, "git notes --ref gitperms add -f -m '{ not json' HEAD" );

  my ( undef, $err, $status ) = git_at( $repo, $repo->{ root }, 'rebase', '--quiet', 'master' );

  is $status >> 8, 0, 'the rebase succeeded';

  like $err, qr/not valid gitperms JSON/, 'the restore says the note is unusable';

  like $err, qr/no file was changed/, 'and that it changed nothing';

  is mode_of( $sidefile ), '0755', 'sidefile is left as the checkout wrote it';

};

subtest 'a missing note on HEAD does not turn the rebase into a failure' => sub {

  my $repo = forked_history();

  git_in( $repo, 'checkout', '--quiet', 'side' );

  my $sidefile = commit_sidefile( $repo, $repo->{ root } );

  replace_post_commit( $repo, 'exit 0' );

  my ( $out, $err, $status ) = git_at( $repo, $repo->{ root }, 'rebase', '--quiet', 'master' );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  is "$out$err", q{}, 'and says nothing: a missing note is not a failure';

  is mode_of( $sidefile ), '0755', 'sidefile is left as the checkout wrote it';

};

#-------------------------------------------------------------------------------
# With the dates pinned, undoing a commit and making it again gives the same
# commit id, its note still in place.

subtest 'a commit undone and made again records the new mode' => sub {

  my $repo = forked_history();

  my $second = File::Spec->catfile( $repo->{ root }, 'second' );

  my ( $before ) = git_in( $repo, 'rev-parse', 'HEAD' );

  git_in( $repo, 'reset', '--quiet', '--soft', 'HEAD~1' );

  chmod 0640, $second;

  my ( undef, $err, $status ) = git_in( $repo, 'commit', '--quiet', '-m', 'second' );

  my ( $after ) = git_in( $repo, 'rev-parse', 'HEAD' );

  is $status >> 8, 0,       'the commit succeeded';
  is $after,       $before, 'with the same id';
  is $err,         q{},     'and no hook complained';

  is note_modes( $repo, $repo->{ root } )->{ second }, '0640', 'the note records the new 0640';

};

#-------------------------------------------------------------------------------
# git replays a merge without the CHERRY_PICK_HEAD it sets for a pick.

subtest 'a rebase that replays a merge unchanged keeps its note' => sub {

  my $repo = forked_history();

  git_in( $repo, 'checkout', '--quiet', 'side' );

  commit_sidefile( $repo, $repo->{ root } );

  # --no-commit, so that `git commit` makes the merge and fires post-commit.
  git_in( $repo, qw( merge --quiet --no-ff --no-commit master ) );
  git_in( $repo, qw( commit --quiet -m merged ) );

  my ( $before ) = git_in( $repo, 'rev-parse', 'HEAD' );

  is note_modes( $repo, $repo->{ root } )->{ sidefile }, '0700', 'the merge records 0700';

  my ( undef, $err, $status ) = git_at( $repo, $repo->{ root }, qw( rebase --quiet --force-rebase --rebase-merges HEAD~2 ) );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  my ( $after ) = git_in( $repo, 'rev-parse', 'HEAD' );

  is $after, $before, 'the replayed merge has the same id';

  is note_modes( $repo, $repo->{ root } )->{ sidefile }, '0700', 'and its note still records 0700';

};

subtest 'a cherry-pick that gives back a commit keeps its note' => sub {

  my $repo = forked_history();

  git_in( $repo, 'checkout', '--quiet', 'side' );

  commit_sidefile( $repo, $repo->{ root } );

  my ( $before ) = git_in( $repo, 'rev-parse', 'HEAD' );

  git_in( $repo, 'reset', '--quiet', '--hard', 'HEAD~1' );

  my ( undef, $err, $status ) = git_in( $repo, 'cherry-pick', 'ORIG_HEAD' );

  is $status >> 8, 0, 'the cherry-pick succeeded'
    or diag $err;

  my ( $after ) = git_in( $repo, 'rev-parse', 'HEAD' );

  is $after, $before, 'with the same id';

  is note_modes( $repo, $repo->{ root } )->{ sidefile }, '0700', 'the note still records 0700, not what the checkout wrote';

};

done_testing();
