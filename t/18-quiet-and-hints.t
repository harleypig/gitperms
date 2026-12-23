#!/usr/bin/env perl

# What the script says (#47): --quiet silences the completion lines, a --save
# that would replace a note says so even under --quiet, and a recovery hint
# names a command that runs from where the user is -- a linked worktree,
# whose .git is a file, included.

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Spec ();

use GitPerms::Test::Harness ();
use GitPerms::Test::Repo    qw( capture_in git_available new_repo git_in write_file commit_all run_script note_for_head );

plan skip_all => 'git is not available'
  if ! git_available();

my $setup = File::Spec->catfile( ( File::Spec->splitpath( GitPerms::Test::Harness::script_path() ) )[1], 'setup' );

#-------------------------------------------------------------------------------

sub committed_repo {

  my $repo = new_repo();

  write_file( $repo, 'plain', "plain\n" );
  commit_all( $repo, 'one' );

  return $repo;

}

#-------------------------------------------------------------------------------
# A repository with the hooks installed and a linked worktree on its own
# branch. Returns the repository, the worktree, and the installed script.

sub linked_worktree {

  my $repo = new_repo();

  my ( $out, $err, $status ) = capture_in( $repo->{ base }, $repo->{ env }, '/bin/sh', $setup, $repo->{ root } );

  die "setup failed (status $status): $out$err"
    if $status != 0;

  write_file( $repo, 'plain', "plain\n" );
  commit_all( $repo, 'one' );

  my $linked = File::Spec->catdir( $repo->{ base }, 'linked' );

  git_in( $repo, 'worktree', 'add', '--quiet', '-b', 'linked', $linked );

  my $script = File::Spec->catfile( $repo->{ root }, '.git', 'hooks', 'handle_metadata' );

  return ( $repo, $linked, $script );

} ## end sub linked_worktree

#-------------------------------------------------------------------------------
# The command a hint tells the user to run: the indented line ending in
# $args. Run through the shell from $dir, as a pasted line would be.

sub run_hint {

  my ( $repo, $dir, $text, $args ) = @_;

  my ( $line ) = $text =~ /^[ ]+(\S.*\Q$args\E)$/m;

  return ( undef, "no hint ending in '$args' in:\n$text" )
    if ! defined $line;

  my ( $out, $err, $status ) = capture_in( $dir, $repo->{ env }, '/bin/sh', '-c', $line );

  return ( $status >> 8, "$line\n$out$err" );

}

#-------------------------------------------------------------------------------

subtest 'a hint path that needs quoting is quoted for the shell' => sub {

  my $quote = GitPerms::Test::Harness::load()->can( 'shell_quote' );

  is $quote->( '/plain/path-1.2+x' ), '/plain/path-1.2+x', 'a plain path is left alone';
  is $quote->( '/with space/x' ),     q{'/with space/x'},  'a space is quoted';
  is $quote->( q{/it's} ),            q{'/it'\''s'},       'and a single quote survives the quoting';

  my ( $out ) = capture_in( undef, {}, '/bin/sh', '-c', 'printf %s ' . $quote->( q{/a b/it's $HOME} ) );

  is $out, q{/a b/it's $HOME}, 'the shell reads back exactly the path';

};

subtest '--quiet silences the completion lines' => sub {

  my $repo = committed_repo();

  my $save = run_script( $repo, [ '--save', '--quiet' ] );

  is $save->{ exit },   0,   '--save --quiet exits 0';
  is $save->{ stdout }, q{}, 'and prints nothing';

  my $set = run_script( $repo, [ '--set', '--quiet' ] );

  is $set->{ exit },   0,   '--set --quiet exits 0';
  is $set->{ stdout }, q{}, 'and prints nothing';

  like run_script( $repo, ['--set'] )->{ stdout }, qr/Done setting/, 'without --quiet the line is still printed';

};

subtest '--save without --force over a note says so, even under --quiet' => sub {

  my $repo = committed_repo();

  run_script( $repo, [ '--save', '--quiet' ] );

  my $first = note_for_head( $repo );

  chmod 0600, File::Spec->catfile( $repo->{ root }, 'plain' );

  my $again = run_script( $repo, [ '--save', '--quiet' ] );

  is $again->{ exit }, 1, 'exits 1, as every refusal does';
  like $again->{ stderr },   qr/already has a gitperms note/, 'says the note is already there';
  like $again->{ stderr },   qr/--save --force/,              'and how to replace it';
  unlike $again->{ stdout }, qr/Done saving/,                 'without claiming to have saved';

  is note_for_head( $repo ), $first, 'the note is untouched';

};

subtest '--quiet says nothing of a missing note' => sub {

  my $repo = committed_repo();

  my $set = run_script( $repo, [ '--set', '--quiet' ] );

  is $set->{ exit },                     0,   '--set exits 0';
  is "$set->{ stdout }$set->{ stderr }", q{}, 'and prints nothing';

  my $create = run_script( $repo, [ '--set', '--create-on-missing', '--quiet' ] );

  is $create->{ exit },                        0,   '--create-on-missing exits 0';
  is "$create->{ stdout }$create->{ stderr }", q{}, 'and prints nothing';

  ok defined note_for_head( $repo ), 'having created the note';

};

subtest 'git rebase --apply, which writes no notes, is silent' => sub {

  my ( $repo ) = linked_worktree();

  git_in( $repo, qw( checkout --quiet -b side ) );
  write_file( $repo, 'side', "side\n" );
  commit_all( $repo, 'side' );

  git_in( $repo, qw( checkout --quiet master ) );
  write_file( $repo, 'second', "second\n" );
  commit_all( $repo, 'second' );

  git_in( $repo, qw( checkout --quiet side ) );

  my ( $out, $err, $status ) = git_in( $repo, qw( rebase --quiet --apply master ) );

  is $status >> 8, 0, 'the rebase succeeded';

  ok ! defined note_for_head( $repo ), 'the rebased commit has no note';

  is "$out$err", q{}, 'and no hook says anything';

};

#-------------------------------------------------------------------------------

subtest 'the missing-note hint runs from a linked worktree' => sub {

  my ( $repo, $linked, $script ) = linked_worktree();

  git_in( $repo, '-C', $linked, 'notes', '--ref', 'gitperms', 'remove', 'HEAD' );

  my ( $out ) = capture_in( $linked, $repo->{ env }, $script, '--set' );

  like $out, qr/does not have a note/, 'the hint is printed';

  unlike $out, qr{^\s+\.git/}m, 'it does not name a path under .git, which is a file here';

  my ( $exit, $ran ) = run_hint( $repo, $linked, $out, '--save' );

  is $exit, 0, 'the command it names runs from the worktree'
    or diag $ran;

  ok defined note_for_head( { %$repo, root => $linked } ), 'and creates the note';

  my ( $hook ) = $out =~ m{^\s+(/\S*post-checkout)$}m;

  my $hook_exists = defined $hook && -f $hook;

  ok $hook_exists, 'the hook it says to edit exists'
    or diag $out;

};

subtest 'the invalid-note hint runs from a linked worktree' => sub {

  my ( $repo, $linked, $script ) = linked_worktree();

  git_in( $repo, '-C', $linked, 'notes', '--ref', 'gitperms', 'add', '-f', '-m', '{ not json', 'HEAD' );

  my ( undef, $err, $status ) = capture_in( $linked, $repo->{ env }, $script, '--set', '--quiet' );

  isnt $status >> 8, 0, '--set refuses the note';

  unlike $err, qr{^\s+\.git/}m, 'the hint does not name a path under .git';

  my ( $exit, $ran ) = run_hint( $repo, $linked, $err, '--save --force' );

  is $exit, 0, 'the command it names runs from the worktree'
    or diag $ran;

  like note_for_head( { %$repo, root => $linked } ), qr/"plain"/, 'and replaces the note';

};

done_testing();
