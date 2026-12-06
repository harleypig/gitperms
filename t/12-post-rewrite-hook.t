#!/usr/bin/env perl

# The post-rewrite hook, run for real: setup installs it, git fires it after
# `commit --amend` and `rebase`, and the note on the rewritten commit is what
# is checked -- then handle_metadata --set has to accept that note and apply
# it. These are the two scenarios the probe on issue #26 used.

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
# Run the installed handle_metadata --set from $dir, as post-checkout would.

sub set_in {

  my ( $repo, $dir ) = @_;

  my ( $hook ) = git_in( $repo, '-C', $dir, 'rev-parse', '--git-common-dir' );
  chomp $hook;

  $hook = File::Spec->rel2abs( File::Spec->catfile( $hook, 'hooks', 'handle_metadata' ), $dir );

  my ( undef, $err, $status ) = capture_in( $dir, $repo->{ env }, $hook, '--set', '--quiet' );

  return ( $status >> 8, $err );

}

#-------------------------------------------------------------------------------
# The rebase scenario: master holds `plain`, then adds `second`; a branch cut
# before `second` commits `sidefile` at 0700, a mode a checkout cannot
# represent, and is rebased onto master. Runs in $dir, the main work tree or a
# linked one.

sub rebase_scenario {

  my ( $repo, $dir ) = @_;

  my $file = File::Spec->catfile( $dir, 'sidefile' );

  open my $fh, '>', $file or die "create $file: $!";
  print { $fh } "side\n";
  close $fh or die "close $file: $!";

  chmod 0700, $file;

  git_in( $repo, '-C', $dir, 'add', 'sidefile' );
  git_in( $repo, '-C', $dir, 'commit', '--quiet', '-m', 'side' );

  return git_in( $repo, '-C', $dir, 'rebase', '--quiet', 'master' );

} ## end sub rebase_scenario

#-------------------------------------------------------------------------------
# master with `plain` (0600) and then `second`, plus a branch `side` cut from
# the first commit.

sub two_line_history {

  my $repo = installed_repo();

  chmod 0600, write_file( $repo, 'plain', "plain\n" );
  commit_all( $repo, 'one' );

  git_in( $repo, 'branch', 'side' );

  write_file( $repo, 'second', "second\n" );
  commit_all( $repo, 'second' );

  return $repo;

}

#-------------------------------------------------------------------------------

subtest 'setup installs post-rewrite, and refuses over an existing one' => sub {

  my $repo = installed_repo();

  ok -x File::Spec->catfile( $repo->{ root }, '.git', 'hooks', 'post-rewrite' ), 'post-rewrite is installed and executable';

  my $fresh = new_repo();

  write_file( $fresh, '.git/hooks/post-rewrite', "#!/bin/sh\n" );

  my ( $out, undef, $status ) = capture_in( $fresh->{ base }, $fresh->{ env }, '/bin/sh', $setup, $fresh->{ root } );

  isnt $status, 0, 'setup refuses when a post-rewrite hook is already there';
  like $out, qr/rewrite/, 'and names it among the hooks it checks';

  ok ! -e File::Spec->catfile( $fresh->{ root }, '.git', 'hooks', 'post-commit' ), 'installing nothing';

};

subtest 'amend after a chmod: the note says the new mode' => sub {

  my $repo = installed_repo();

  my $plain = write_file( $repo, 'plain', "plain\n" );

  chmod 0600, $plain;
  commit_all( $repo, 'one' );

  chmod 0640, $plain;

  my ( undef, $err ) = git_in( $repo, 'commit', '--quiet', '--amend', '-m', 'one, amended' );

  is_deeply note_modes( $repo, $repo->{ root } ), { plain => '0640' }, 'the amend kept its own mode change'
    or diag $err;

  chmod 0644, $plain;

  my ( $exit, $set_err ) = set_in( $repo, $repo->{ root } );

  is $exit, 0, '--set accepts the note'
    or diag $set_err;

  is mode_of( $plain ), '0640', 'and restores 0640';

};

subtest 'rebase: the 0700 survives and the added file is covered' => sub {

  my $repo = two_line_history();

  git_in( $repo, 'checkout', '--quiet', 'side' );

  my ( undef, $err, $status ) = rebase_scenario( $repo, $repo->{ root } );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  is_deeply note_modes( $repo, $repo->{ root } ), { plain => '0600', second => '0644', sidefile => '0700' },
    'the rebased commit records sidefile at 0700 and covers second'
    or diag $err;

  my $sidefile = File::Spec->catfile( $repo->{ root }, 'sidefile' );

  chmod 0755, $sidefile;

  my ( $exit, $set_err ) = set_in( $repo, $repo->{ root } );

  is $exit, 0, '--set accepts the note'
    or diag $set_err;

  is mode_of( $sidefile ), '0700', 'and restores 0700';

};

subtest 'rebase in a linked worktree' => sub {

  my $repo = two_line_history();

  my $linked = File::Spec->catdir( $repo->{ base }, 'linked' );

  git_in( $repo, 'worktree', 'add', '--quiet', $linked, 'side' );

  my ( undef, $err, $status ) = rebase_scenario( $repo, $linked );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  unlike $err, qr/not found/, 'and no hook complained of a missing path';

  is_deeply note_modes( $repo, $linked ), { plain => '0600', second => '0644', sidefile => '0700' },
    'the rebased commit records sidefile at 0700 and covers second';

};

done_testing();
