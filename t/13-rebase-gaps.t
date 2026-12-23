#!/usr/bin/env perl

# The interactive-rebase cases the post-rewrite merge of t/12 does not reach,
# run for real through the installed hooks (#37): a commit reordered behind a
# fixup, a permission changed at an `edit` stop, and the case that keeps the
# fix for the first two from overwriting a commit's own change.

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
# path -> chmod from the note on $rev, or undef when there is no usable note.

sub note_modes {

  my ( $repo, $rev ) = @_;

  my ( $out, undef, $status ) = git_in( $repo, 'notes', '--ref', 'gitperms', 'show', $rev );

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
# git in the work tree, with $editor as the rebase todo-list editor.

sub git_seq {

  my ( $repo, $editor, @args ) = @_;

  return capture_in( $repo->{ root }, { %{ $repo->{ env } }, GIT_SEQUENCE_EDITOR => $editor }, 'git', @args );

}

#-------------------------------------------------------------------------------
# master holds `base`, then adds `second`; `side` is cut from the first commit
# and checked out.

sub forked_history {

  my $repo = installed_repo();

  write_file( $repo, 'base', "base\n" );
  commit_all( $repo, 'base' );

  git_in( $repo, 'branch', 'side' );

  write_file( $repo, 'second', "second\n" );
  commit_all( $repo, 'second' );

  git_in( $repo, 'checkout', '--quiet', 'side' );

  return $repo;

}

#-------------------------------------------------------------------------------

subtest 'a commit reordered behind a fixup keeps the mode it inherits' => sub {

  my $repo = forked_history();

  chmod 0700, write_file( $repo, 'sidefile', "side\n" );
  commit_all( $repo, 'side' );

  chmod 0600, write_file( $repo, 'fix', "fix\n" );
  commit_all( $repo, 'add fix' );

  write_file( $repo, 'sidefile', "side, fixed\n" );
  commit_all( $repo, 'fixup! side' );

  my ( undef, $err, $status ) = git_seq( $repo, 'true', 'rebase', '--quiet', '-i', '--autosquash', 'master' );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  is note_modes( $repo, 'HEAD~1' )->{ sidefile }, '0700', 'the squashed commit keeps 0700';

  is_deeply note_modes( $repo, 'HEAD' ), { base => '0644', second => '0644', sidefile => '0700', fix => '0600' },
    'the commit moved behind the fixup records sidefile at 0700 too'
    or diag $err;

};

#-------------------------------------------------------------------------------
# git applies a fixup with an amend of its own, which fires post-rewrite as an
# amend too. A file the fixup leaves alone was not changed by hand.

subtest 'a fixup git applies itself is not taken for a change by hand' => sub {

  my $repo = forked_history();

  chmod 0700, write_file( $repo, 'sidefile', "side\n" );
  write_file( $repo, 'other', "other\n" );
  commit_all( $repo, 'side' );

  write_file( $repo, 'other', "other, fixed\n" );
  commit_all( $repo, 'fixup! side' );

  my ( undef, $err, $status ) = git_seq( $repo, 'true', 'rebase', '--quiet', '-i', '--autosquash', 'master' );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  is note_modes( $repo, 'HEAD' )->{ sidefile }, '0700', 'the squashed commit keeps 0700';

};

#-------------------------------------------------------------------------------

subtest 'a mode changed at an edit stop and amended is kept' => sub {

  my $repo = forked_history();

  my $f = write_file( $repo, 'f', "f\n" );

  chmod 0700, $f;
  commit_all( $repo, 'add f' );

  write_file( $repo, 'g', "g\n" );
  commit_all( $repo, 'add g' );

  my ( undef, $err, $status ) = git_seq( $repo, q{sed -i -e '1s/^pick/edit/'}, 'rebase', '--quiet', '-i', 'master' );

  is $status >> 8, 0, 'the rebase stopped for the edit'
    or diag $err;

  chmod 0750, $f;

  ( undef, $err, $status ) = git_in( $repo, 'commit', '--quiet', '--amend', '-m', 'add f, at 0750' );

  is $status >> 8, 0, 'the amend succeeded'
    or diag $err;

  ( undef, $err, $status ) = git_in( $repo, 'rebase', '--continue' );

  is $status >> 8, 0, 'the rebase finished'
    or diag $err;

  is note_modes( $repo, 'HEAD~1' )->{ f }, '0750', 'the edited commit records the amended 0750';

  is_deeply note_modes( $repo, 'HEAD' ), { base => '0644', second => '0644', f => '0750', g => '0644' },
    'and the commit replayed after it records 0750 as well';

};

#-------------------------------------------------------------------------------

subtest "a later commit's own mode change survives the rebase" => sub {

  my $repo = forked_history();

  my $f = write_file( $repo, 'f', "f\n" );

  chmod 0700, $f;
  commit_all( $repo, 'add f' );

  # 0700 -> 0750 is invisible to git, so only the note holds it.
  chmod 0750, $f;
  write_file( $repo, 'g', "g\n" );
  commit_all( $repo, 'add g, f to 0750' );

  my ( undef, $err, $status ) = git_in( $repo, 'rebase', '--quiet', 'master' );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  is note_modes( $repo, 'HEAD~1' )->{ f }, '0700', 'the first commit keeps 0700';

  is note_modes( $repo, 'HEAD' )->{ f }, '0750', 'the second keeps its own 0750, not its parent\'s 0700';

};

#-------------------------------------------------------------------------------
# The fixup rewrites f, at the mode a checkout gives, after the change by
# hand.

subtest 'a mode changed at an edit stop survives a later fixup of that file' => sub {

  my $repo = forked_history();

  my $f = write_file( $repo, 'f', "f\n" );

  chmod 0700, $f;
  commit_all( $repo, 'add f' );

  write_file( $repo, 'g', "g\n" );
  commit_all( $repo, 'add g' );

  write_file( $repo, 'f', "f, fixed\n" );
  commit_all( $repo, 'fixup! add f' );

  my ( undef, $err, $status ) = git_seq( $repo, q{sed -i -e '1s/^pick/edit/'}, qw( rebase --quiet -i --autosquash master ) );

  is $status >> 8, 0, 'the rebase stopped for the edit'
    or diag $err;

  chmod 0750, $f;

  git_in( $repo, 'commit', '--quiet', '--amend', '-m', 'add f, at 0750' );

  ( undef, $err, $status )
    = capture_in( $repo->{ root }, { %{ $repo->{ env } }, GIT_EDITOR => 'true' }, qw( git rebase --continue ) );

  is $status >> 8, 0, 'the rebase finished'
    or diag $err;

  my ( $content ) = git_in( $repo, 'show', 'HEAD~1:f' );

  is $content, "f, fixed\n", 'the fixup was applied to the edited commit';

  is note_modes( $repo, 'HEAD~1' )->{ f }, '0750', 'which records the 0750 set by hand';
  is note_modes( $repo, 'HEAD' )->{ f },   '0750', 'as does the commit replayed after it';

  is sprintf( '%04o', ( stat $f )[2] & 07777 ), '0750', 'and the file is left at 0750';

};

#-------------------------------------------------------------------------------
# When a branch is rebased onto the parent it already has, git fast-forwards
# to the commit to edit: its original note is in place, over files just
# checked out.

subtest 'an amend at a fast-forwarded edit stop keeps the modes nobody changed' => sub {

  my $repo = forked_history();

  my $f = write_file( $repo, 'f', "f\n" );
  my $g = write_file( $repo, 'g', "g\n" );

  chmod 0700, $f, $g;
  commit_all( $repo, 'add f and g' );

  write_file( $repo, 'h', "h\n" );
  commit_all( $repo, 'add h' );

  git_seq( $repo, q{sed -i -e '1s/^pick/edit/'}, qw( rebase --quiet -i HEAD~2 ) );

  chmod 0750, $f;

  git_in( $repo, 'commit', '--quiet', '--amend', '-m', 'add f and g, f at 0750' );

  my ( undef, $err, $status ) = git_in( $repo, 'rebase', '--continue' );

  is $status >> 8, 0, 'the rebase finished'
    or diag $err;

  for my $rev ( qw( HEAD~1 HEAD ) ) {

    my $modes = note_modes( $repo, $rev );

    is $modes->{ f }, '0750', "$rev records f at the 0750 set by hand";
    is $modes->{ g }, '0700', "and g at its original 0700";

  }
};

done_testing();
