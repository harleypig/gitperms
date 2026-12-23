#!/usr/bin/env perl

# The interactive-rebase cases the post-rewrite merge of t/12 does not reach,
# run for real through the installed hooks (#37): a commit reordered behind a
# fixup, a permission changed at an `edit` stop, and the case that keeps the
# fix for the first two from overwriting a commit's own change. Then
# `git rebase --apply`, which commits without running post-commit.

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

#-------------------------------------------------------------------------------
# `git rebase --apply` runs no post-commit hook, so the rebased commits come to
# post-rewrite with no note at all.

sub rebase_apply {

  my ( $repo, @args ) = @_;

  return capture_in( $repo->{ root }, { %{ $repo->{ env } }, GIT_EDITOR => 'true' }, qw( git rebase --quiet ), @args );

}

sub file_mode {

  my ( $repo, $name ) = @_;

  return sprintf '%04o', ( stat File::Spec->catfile( $repo->{ root }, $name ) )[2] & 07777;

}

subtest "rebase --apply: a mode no checkout gives is kept, and so are the target branch's modes" => sub {

  my $repo = installed_repo();

  write_file( $repo, 'base', "base\n" );
  commit_all( $repo, 'base' );

  git_in( $repo, 'branch', 'side' );

  chmod 0600, write_file( $repo, 'second', "second\n" );
  write_file( $repo, 'base', "base, changed upstream\n" );
  chmod 0640, File::Spec->catfile( $repo->{ root }, 'base' );
  commit_all( $repo, 'second' );

  git_in( $repo, 'checkout', '--quiet', 'side' );

  chmod 0700, write_file( $repo, 'sidefile', "side\n" );
  commit_all( $repo, 'side' );

  write_file( $repo, 'later', "later\n" );
  commit_all( $repo, 'later' );

  my ( $out, $err, $status ) = rebase_apply( $repo, qw( --apply master ) );

  is $status >> 8, 0,   'the rebase succeeded';
  is "$out$err",   q{}, 'and nothing is said';

  is_deeply note_modes( $repo, 'HEAD~1' ) || {}, { base => '0640', second => '0600', sidefile => '0700' },
    'the first commit takes its own file from its old note and the rest from the commit it now follows';

  is_deeply note_modes( $repo, 'HEAD' ) || {}, { base => '0640', second => '0600', sidefile => '0700', later => '0644' },
    'and so does the next';

  is file_mode( $repo, 'sidefile' ), '0700', 'sidefile is back at 0700 on disk';
  is file_mode( $repo, 'second' ),   '0600', 'and second at 0600';

};

#-------------------------------------------------------------------------------

subtest 'rebase --apply: each commit keeps the mode change it made' => sub {

  my $repo = forked_history();

  my $f = write_file( $repo, 'f', "f\n" );

  chmod 0600, $f;
  commit_all( $repo, 'add f' );

  # git records this one, as 100644 -> 100755 ...
  chmod 0700, $f;
  commit_all( $repo, 'f to 0700' );

  # ... and cannot see this one.
  chmod 0750, $f;
  write_file( $repo, 'g', "g\n" );
  commit_all( $repo, 'add g, f to 0750' );

  my ( undef, $err, $status ) = rebase_apply( $repo, qw( --apply master ) );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  is +( note_modes( $repo, 'HEAD~2' ) || {} )->{ f }, '0600', 'the first commit records 0600';
  is +( note_modes( $repo, 'HEAD~1' ) || {} )->{ f }, '0700', 'the second its 0700';
  is +( note_modes( $repo, 'HEAD' )   || {} )->{ f }, '0750', 'and the third its 0750';

  is file_mode( $repo, 'f' ), '0750', 'which is what is on disk';

};

#-------------------------------------------------------------------------------
# A file both sides edited is a new file: no note describes it.

subtest 'rebase --apply: a file merged from both sides gets no made-up record' => sub {

  my $repo = installed_repo();

  my $text = join q{}, map { "line $_\n" } 1 .. 20;

  chmod 0600, write_file( $repo, 'both', $text );
  commit_all( $repo, 'base' );

  git_in( $repo, 'branch', 'side' );

  write_file( $repo, 'both', "top\n$text" );
  commit_all( $repo, 'top' );

  git_in( $repo, 'checkout', '--quiet', 'side' );

  write_file( $repo, 'both', "${text}bottom\n" );
  chmod 0700, write_file( $repo, 'sidefile', "side\n" );
  commit_all( $repo, 'bottom' );

  my ( undef, $err, $status ) = rebase_apply( $repo, qw( --apply master ) );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  is_deeply note_modes( $repo, 'HEAD' ) || {}, { sidefile => '0700' }, 'only the file the rebase left alone is recorded';

};

#-------------------------------------------------------------------------------

subtest 'rebase --apply: a commit that had no note gets none' => sub {

  my $repo = forked_history();

  chmod 0700, write_file( $repo, 'sidefile', "side\n" );
  commit_all( $repo, 'side' );

  git_in( $repo, qw( notes --ref gitperms remove HEAD ) );

  my ( $out, $err, $status ) = rebase_apply( $repo, qw( --apply master ) );

  is $status >> 8, 0,   'the rebase succeeded';
  is "$out$err",   q{}, 'and nothing is said';

  ok ! note_modes( $repo, 'HEAD' ), 'the rebased commit has no note';

};

#-------------------------------------------------------------------------------
# git does not list an amend made at a conflict stop among the rewritten
# commits, though the commits replayed after it sit on top of it.

subtest 'rebase --apply: a mode changed in an amend at a conflict stop is kept' => sub {

  my $repo = installed_repo();

  write_file( $repo, 'base', "base\n" );
  commit_all( $repo, 'base' );

  git_in( $repo, 'branch', 'side' );

  write_file( $repo, 'base', "upstream\n" );
  commit_all( $repo, 'upstream' );

  git_in( $repo, 'checkout', '--quiet', 'side' );

  my $f = write_file( $repo, 'f', "f\n" );

  chmod 0700, $f, write_file( $repo, 'g', "g\n" );
  commit_all( $repo, 'add f and g' );

  write_file( $repo, 'base', "side\n" );
  commit_all( $repo, 'conflict' );

  my ( undef, undef, $status ) = rebase_apply( $repo, qw( --apply master ) );

  isnt $status >> 8, 0, 'the rebase stopped on the conflict';

  chmod 0750, $f;

  write_file( $repo, 'base', "resolved\n" );
  git_in( $repo, qw( checkout --quiet HEAD -- base ) );
  git_in( $repo, qw( commit --quiet --amend -m ), 'add f and g, f at 0750' );

  write_file( $repo, 'base', "resolved\n" );
  git_in( $repo, qw( add base ) );

  ( undef, my $err, $status )
    = capture_in( $repo->{ root }, { %{ $repo->{ env } }, GIT_EDITOR => 'true' }, qw( git rebase --continue ) );

  is $status >> 8, 0, 'the rebase finished'
    or diag $err;

  for my $rev ( qw( HEAD~1 HEAD ) ) {

    my $modes = note_modes( $repo, $rev ) || {};

    is $modes->{ f }, '0750', "$rev records f at the 0750 set by hand";
    is $modes->{ g }, '0700', 'and g at its original 0700';

  }

  is file_mode( $repo, 'f' ), '0750', 'f is left at 0750';
  is file_mode( $repo, 'g' ), '0700', 'and g back at 0700';

};

#-------------------------------------------------------------------------------
# The default backend writes a note for each commit it makes, so one that is
# missing there was not lost to the rebase and is not filled in.

subtest 'the default backend: a missing note is still not filled in' => sub {

  my $repo = forked_history();

  chmod 0700, write_file( $repo, 'sidefile', "side\n" );
  commit_all( $repo, 'side' );

  unlink File::Spec->catfile( $repo->{ root }, qw( .git hooks post-commit ) )
    or die "remove post-commit: $!";

  my ( undef, $err, $status ) = rebase_apply( $repo, qw( --merge master ) );

  is $status >> 8, 0, 'the rebase succeeded'
    or diag $err;

  ok ! note_modes( $repo, 'HEAD' ), 'the rebased commit has no note';

};

done_testing();
