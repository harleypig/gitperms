#!/usr/bin/env perl

# A checkout or merge onto a commit whose note cannot be used (#51 - hooks
# warn and exit 0). git has already switched or merged when the hook runs,
# and `git checkout` exits with the hook's status, so the hooks must say what
# is wrong and still succeed. --set run by hand keeps its failing status, and
# so does a hook that cannot run handle_metadata at all. A commit with no
# note is not a failure, so the hooks say nothing of one.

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

# git merge ignores post-merge's status, so only running the hook itself
# shows what it exits with.
my @HOOKS = qw( post-checkout post-merge );

# label, how to spoil the note on side, what the hooks print, and what --set
# exits with by hand. A missing note is not a refusal, so the hooks print
# nothing and --set exits 0 for it.
my @STATES = (
  [ 'a note that is not JSON',    [ qw( notes --ref gitperms add -f -m ), '{ not json', 'side' ], qr/not valid gitperms JSON/, 1 ],
  [ 'a note over the size limit', [qw( config gitperms.maxNoteBytes 10 )],                        qr/over the 10-byte limit/,  1 ],
  [ 'a commit that has no note',  [qw( notes --ref gitperms remove side )],                       qr/\A\z/,                    0 ],
);

#-------------------------------------------------------------------------------
# A repository with the hooks installed, on master. `side` is one commit
# ahead and adds `sidefile`, recorded at 0700, a mode no checkout writes.

sub side_ahead {

  my $repo = new_repo();

  my ( $out, $err, $status )
    = capture_in( $repo->{ base }, $repo->{ env }, '/bin/sh', $setup, $repo->{ root } );

  die "setup failed (status $status): $out$err"
    if $status != 0;

  write_file( $repo, 'plain', "plain\n" );
  commit_all( $repo, 'one' );

  git_in( $repo, qw( checkout --quiet -b side ) );

  chmod 0700, write_file( $repo, 'sidefile', "side\n" );
  commit_all( $repo, 'side' );

  git_in( $repo, qw( checkout --quiet master ) );

  return $repo;

} ## end sub side_ahead

#-------------------------------------------------------------------------------
# Run a file setup installed. Returns ( $stdout, $stderr, $? ).

sub run_installed {

  my ( $repo, $name, @args ) = @_;

  return capture_in( $repo->{ root }, $repo->{ env }, File::Spec->catfile( $repo->{ root }, '.git', 'hooks', $name ), @args );

}

#-------------------------------------------------------------------------------

sub sidefile_mode {

  my ( $repo ) = @_;

  return sprintf '%04o', ( stat File::Spec->catfile( $repo->{ root }, 'sidefile' ) )[2] & 07777;

}

#-------------------------------------------------------------------------------

for my $state ( @STATES ) {

  my ( $label, $spoil, $warning, $by_hand ) = @$state;

  my $prints = $by_hand ? 'and prints the warning' : 'and prints nothing';

  subtest $label => sub {

    my $repo = side_ahead();

    my ( undef, $spoil_err, $spoiled ) = git_in( $repo, @$spoil );

    is $spoiled, 0, 'the note is spoiled'
      or diag $spoil_err;

    # git hands a hook's stdout to its own stderr.
    my ( undef, $err, $status ) = git_in( $repo, qw( checkout --quiet side ) );

    is $status >> 8, 0, 'git checkout exits 0';
    like $err, $warning, $prints;
    is sidefile_mode( $repo ), '0755', 'sidefile is left as the checkout wrote it';

    for my $hook ( @HOOKS ) {

      my ( $out, $hook_err, $hook_status ) = run_installed( $repo, $hook );

      is $hook_status >> 8, 0, "the $hook hook exits 0";
      like "$out$hook_err", $warning, $prints;

    }

    my ( undef, undef, $set_status ) = run_installed( $repo, 'handle_metadata', '--set' );

    is $set_status >> 8, $by_hand, "--set by hand exits $by_hand";

    git_in( $repo, qw( checkout --quiet master ) );

    ( undef, $err, $status ) = git_in( $repo, qw( merge --quiet side ) );

    is $status >> 8, 0, 'git merge exits 0';
    like $err, $warning, $prints;

  };
} ## end for my $state ( @STATES)

#-------------------------------------------------------------------------------

subtest 'a usable note is still restored' => sub {

  my $repo = side_ahead();

  my ( undef, $err, $status ) = git_in( $repo, qw( checkout --quiet side ) );

  is $status >> 8,           0,      'git checkout exits 0';
  is $err,                   q{},    'and prints nothing';
  is sidefile_mode( $repo ), '0700', 'sidefile is back at 0700';

};

subtest 'a hook that cannot run handle_metadata still fails' => sub {

  my $repo = side_ahead();

  unlink File::Spec->catfile( $repo->{ root }, '.git', 'hooks', 'handle_metadata' )
    or die "unlink handle_metadata: $!";

  my ( undef, undef, $status ) = git_in( $repo, qw( checkout --quiet side ) );

  isnt $status >> 8, 0, 'git checkout exits non-zero';

  for my $hook ( @HOOKS ) {

    ( undef, undef, $status ) = run_installed( $repo, $hook );

    isnt $status >> 8, 0, "the $hook hook exits non-zero";

  }
};

done_testing();
