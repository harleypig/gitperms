#!/usr/bin/env perl

# `setup` and the git hooks it installs, run for real: setup copies the hooks
# into a throwaway repository, and git itself fires them. Nothing here calls
# handle_metadata directly -- what is under test is that the hooks find it.
#
# A hook that cannot find the script fails quietly: post-commit and post-merge
# cannot change git's exit status, so a commit "succeeds" with no note. The
# checks therefore look at the result (a note, a restored mode), never only at
# git's exit status.

## no critic qw( ValuesAndExpressions::ProhibitLeadingZeros Lax::ProhibitLeadingZeros::ExceptChmod )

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
# A repository with gitperms installed and one commit whose note records a
# 0600 file -- a mode git cannot represent, so only a working hook restores it.

sub installed_repo {

  my $repo = new_repo();

  my ( $out, $err, $status ) = capture_in( $repo->{ base }, $repo->{ env }, '/bin/sh', $setup, $repo->{ root } );

  die "setup failed (status $status): $out$err"
    if $status != 0;

  chmod 0600, write_file( $repo, 'secret', "secret\n" );

  my ( undef, $commit_err ) = commit_all( $repo, 'initial' );

  die "no note after the first commit; post-commit is broken in a plain clone: $commit_err"
    if ! defined note_in( $repo, $repo->{ root } );

  return $repo;

} ## end sub installed_repo

#-------------------------------------------------------------------------------

sub note_in {

  my ( $repo, $dir ) = @_;

  my ( $out, undef, $status ) = git_in( $repo, '-C', $dir, 'notes', '--ref', 'gitperms', 'show', 'HEAD' );

  return if $status != 0;

  return $out;

}

#-------------------------------------------------------------------------------

sub mode_of {

  my ( $path ) = @_;

  return sprintf '%04o', ( stat $path )[2] & 07777;

}

#-------------------------------------------------------------------------------

sub add_worktree {

  my ( $repo ) = @_;

  my $linked = File::Spec->catdir( $repo->{ base }, 'linked' );

  my ( undef, $err, $status ) = git_in( $repo, 'worktree', 'add', '--quiet', '-b', 'side', $linked );

  return ( $linked, $err, $status );

}

#-------------------------------------------------------------------------------
# Runs setup on $dest from $cwd. Returns ( $out, $err, $exit ).

sub run_setup {

  my ( $repo, $cwd, $dest ) = @_;

  my ( $out, $err, $status ) = capture_in( $cwd, $repo->{ env }, '/bin/sh', $setup, $dest );

  return ( $out, $err, $status >> 8 );

}

#-------------------------------------------------------------------------------
# Commits a new 0600 file from $dir and returns the note left on HEAD there.

sub commit_secret_in {

  my ( $repo, $dir, $name ) = @_;

  my $file = File::Spec->catfile( $dir, $name );

  open my $fh, '>', $file or die "create $file: $!";
  print { $fh } "$name\n";
  close $fh or die "close $file: $!";

  chmod 0600, $file;

  git_in( $repo, '-C', $dir, 'add', $name );
  git_in( $repo, '-C', $dir, 'commit', '--quiet', '-m', "add $name" );

  return note_in( $repo, $dir );

} ## end sub commit_secret_in

#-------------------------------------------------------------------------------

subtest 'setup installs the hooks and the script' => sub {

  my $repo = installed_repo();

  my $hooks = File::Spec->catdir( $repo->{ root }, '.git', 'hooks' );

  for my $name ( qw( post-commit post-checkout post-merge post-rewrite post-index-change handle_metadata ) ) {
    ok -x File::Spec->catfile( $hooks, $name ), "$name is installed and executable";
  }

};

subtest 'setup refuses a repository that has a post-index-change hook' => sub {

  my $repo = new_repo();
  my $hook = write_file( $repo, '.git/hooks/post-index-change', "theirs\n" );

  my ( $out, undef, $exit ) = run_setup( $repo, $repo->{ base }, $repo->{ root } );

  isnt $exit, 0, 'setup refuses';

  like $out, qr/hooks already exist/, 'and says why';

  is -s $hook, length "theirs\n", 'the hook is as it was';

  ok ! -e File::Spec->catfile( $repo->{ root }, '.git', 'hooks', 'post-commit' ), 'and nothing was installed';

};

subtest 'a commit in the main work tree is recorded' => sub {

  my $repo = installed_repo();

  like note_in( $repo, $repo->{ root } ), qr/"secret"/, 'post-commit wrote a note naming the file';

};

subtest 'git worktree add, where .git is a file' => sub {

  my $repo = installed_repo();

  my ( $linked, $err, $status ) = add_worktree( $repo );

  is $status >> 8, 0, 'git worktree add exits 0 -- post-checkout found handle_metadata'
    or diag $err;

  unlike $err, qr/not found/, 'and no hook complained of a missing path';

  ok -f File::Spec->catfile( $linked, '.git' ), 'the linked worktree has a .git file, not a directory';

  is mode_of( File::Spec->catfile( $linked, 'secret' ) ), '0600', 'the recorded 0600 mode was restored in the worktree';

};

subtest 'a commit in a linked worktree is recorded' => sub {

  my $repo = installed_repo();

  my ( $linked ) = add_worktree( $repo );

  my $file = File::Spec->catfile( $linked, 'added' );

  open my $fh, '>', $file or die "create $file: $!";
  print { $fh } "added\n";
  close $fh or die "close $file: $!";

  git_in( $repo, '-C', $linked, 'add', 'added' );

  my ( undef, $err ) = git_in( $repo, '-C', $linked, 'commit', '--quiet', '-m', 'in the worktree' );

  like note_in( $repo, $linked ), qr/"added"/, 'post-commit wrote a note for the worktree commit'
    or diag $err;

};

subtest 'a merge in a linked worktree restores modes' => sub {

  my $repo = installed_repo();

  my ( $linked ) = add_worktree( $repo );

  # A second 0600 file on master, then fast-forward the worktree's branch to
  # it. git writes the new file at its default mode; only post-merge running
  # --set brings it back to 0600.
  chmod 0600, write_file( $repo, 'later', "later\n" );

  commit_all( $repo, 'add later' );

  my ( undef, $err, $status ) = git_in( $repo, '-C', $linked, 'merge', '--quiet', '--ff-only', 'master' );

  is $status >> 8, 0, 'the merge itself succeeded'
    or diag $err;

  unlike $err, qr/not found/, 'and no hook complained of a missing path';

  is mode_of( File::Spec->catfile( $linked, 'later' ) ), '0600', 'post-merge restored the recorded 0600 mode';

};

subtest 'setup run on a linked worktree installs into the shared hooks' => sub {

  my $repo = new_repo();

  write_file( $repo, 'seed', "seed\n" );
  commit_all( $repo, 'seed' );

  my ( $linked ) = add_worktree( $repo );

  my ( $out, $err, $exit ) = run_setup( $repo, $repo->{ base }, $linked );

  is $exit, 0, 'setup accepts a linked worktree, where .git is a file'
    or diag "$out$err";

  my $hooks = File::Spec->catdir( $repo->{ root }, '.git', 'hooks' );

  for my $name ( qw( post-commit post-checkout post-merge post-rewrite post-index-change handle_metadata ) ) {
    ok -x File::Spec->catfile( $hooks, $name ), "$name is in the main repository's hooks";
  }

  like commit_secret_in( $repo, $linked, 'wt-secret' ), qr/"wt-secret"/, 'a commit in the linked worktree is recorded';

};

subtest 'setup installs the hooks into core.hooksPath when it is set' => sub {

  my $repo = new_repo();

  my $custom = File::Spec->catdir( $repo->{ root }, 'githooks' );

  mkdir $custom or die "mkdir $custom: $!";

  # Relative, as git takes it: from the top of the work tree.
  git_in( $repo, 'config', 'core.hooksPath', 'githooks' );

  my ( $out, $err, $exit ) = run_setup( $repo, $repo->{ base }, $repo->{ root } );

  is $exit, 0, 'setup succeeds'
    or diag "$out$err";

  for my $name ( qw( post-commit post-checkout post-merge post-rewrite post-index-change ) ) {
    ok -x File::Spec->catfile( $custom, $name ), "$name is in core.hooksPath";
  }

  ok ! -e File::Spec->catfile( $repo->{ root }, '.git', 'hooks', 'post-commit' ),
    'and not in .git/hooks, which git would never run';

  # The hooks look for the script in the common directory, whatever
  # core.hooksPath says.
  ok -x File::Spec->catfile( $repo->{ root }, '.git', 'hooks', 'handle_metadata' ),
    'handle_metadata is where the hooks look for it';

  like commit_secret_in( $repo, $repo->{ root }, 'secret' ), qr/"secret"/, 'a commit is recorded through the relocated hooks';

};

subtest 'setup refuses a directory that is not the top of a work tree' => sub {

  my $repo = new_repo();

  my $sub = File::Spec->catdir( $repo->{ root }, 'sub' );

  mkdir $sub or die "mkdir $sub: $!";

  my ( $out, undef, $exit ) = run_setup( $repo, $repo->{ base }, $sub );

  isnt $exit, 0, 'a subdirectory of a work tree is refused';

  like $out, qr/not the top of a git work tree/, 'and setup says why';

  ok ! -e File::Spec->catfile( $repo->{ root }, '.git', 'hooks', 'post-commit' ),
    'nothing was installed into the enclosing repository';

  my $plain = File::Spec->catdir( $repo->{ base }, 'plain' );

  mkdir $plain or die "mkdir $plain: $!";

  ( undef, undef, $exit ) = run_setup( $repo, $repo->{ base }, $plain );

  isnt $exit, 0, 'a directory in no repository is refused';

};

subtest 'setup stops when it cannot enter the target' => sub {

  plan skip_all => 'running as root, which ignores directory permissions'
    if $> == 0;

  # The caller stands in one repository and names another it cannot enter.
  my $caller = new_repo( name => 'caller' );
  my $target = new_repo( name => 'target' );

  chmod 0600, $target->{ root };

  my ( undef, undef, $exit ) = run_setup( $caller, $caller->{ root }, $target->{ root } );

  chmod 0755, $target->{ root };

  isnt $exit, 0, 'setup exits non-zero';

  ok ! -e File::Spec->catfile( $caller->{ root }, '.git', 'hooks', 'post-commit' ), "no hooks went into the caller's repository";

  my ( $push ) = git_in( $caller, 'config', '--get-all', 'remote.origin.push' );

  is $push, '', "and the caller's config was not touched";

};

subtest 'setup refuses a core.hooksPath outside the work tree' => sub {

  my $repo = new_repo();

  # Outside the work tree, as a hooks directory several repositories share
  # would be.
  my $shared = File::Spec->catdir( $repo->{ base }, 'shared-hooks' );

  mkdir $shared or die "mkdir $shared: $!";

  git_in( $repo, 'config', 'core.hooksPath', $shared );

  my ( $out, $err, $exit ) = run_setup( $repo, $repo->{ base }, $repo->{ root } );

  isnt $exit, 0, 'setup exits non-zero';

  like $out, qr/\Q$shared\E.*outside/s, 'and names the path it refused';

  opendir my $dh, $shared or die "opendir $shared: $!";
  my @installed = grep { ! /\A\.\.?\z/ } readdir $dh;
  closedir $dh;

  is_deeply \@installed, [], 'nothing was installed into the shared directory';

  my ( $push ) = git_in( $repo, 'config', '--get-all', 'remote.origin.push' );

  is $push, '', 'and the config was not touched';

};

subtest 'setup warns when core.hooksPath is a tracked directory' => sub {

  my $repo = new_repo();

  # The leading dash is a legal name that cp, ln and chmod would read as an
  # option.
  write_file( $repo, '-hooks/README', "hooks\n" );
  git_in( $repo, 'add',    '--',             '-hooks/README' );
  git_in( $repo, 'commit', '--quiet',        '-m', 'hooks' );
  git_in( $repo, 'config', 'core.hooksPath', '-hooks' );

  my ( $out, $err, $exit ) = run_setup( $repo, $repo->{ base }, $repo->{ root } );

  is $exit, 0, 'setup still succeeds'
    or diag "$out$err";

  like $err, qr/Warning: -hooks holds files git tracks/, 'and says the hooks can be committed';

  # Commit them and clone: the warning says what that clone then meets.
  git_in( $repo, 'add', '--all', '.' );
  git_in( $repo, 'commit', '--quiet', '-m', 'commit the hooks' );

  my $root = File::Spec->catdir( $repo->{ base }, 'clone' );

  git_in( $repo, 'clone', '--quiet', $repo->{ root }, $root );
  git_in( $repo, '-C', $root, 'config', 'core.hooksPath', '-hooks' );

  my ( undef, undef, $clone_exit ) = run_setup( $repo, $repo->{ base }, $root );

  isnt $clone_exit, 0, 'setup refuses a clone that has the committed hooks';

  like $err, qr/setup refuses to run.*handle_metadata is copied/s, 'as the warning says, with the way out';

  for my $name ( qw( post-commit post-checkout post-merge post-rewrite post-index-change ) ) {
    ok -x File::Spec->catfile( $repo->{ root }, '-hooks', $name ), "$name is installed";
  }

  my $plain = new_repo();

  ( undef, $err ) = run_setup( $plain, $plain->{ base }, $plain->{ root } );

  is $err, q{}, 'no warning for the ordinary .git/hooks';

};

done_testing();
