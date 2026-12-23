#!/usr/bin/env perl

# --rewrite: carrying a rewritten commit's note onto the commit that replaced
# it. merge_notes is driven directly, since what it decides is a function of
# two notes and two trees; the paths that read and write notes are driven
# black-box, because what they owe is that a note they cannot use is left
# exactly as it was.

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Spec ();
use JSON::PP   ();

use GitPerms::Test::Harness ();
use GitPerms::Test::Repo    qw( capture_in git_available new_repo git_in write_file commit_all run_script );

GitPerms::Test::Harness::load();

#-------------------------------------------------------------------------------
# A note record as --save writes one, reduced to what the merge reads.

sub record {

  my ( $chmod, @names ) = @_;

  return { chmod => $chmod, type => 'RF', name => [@names] };

}

#-------------------------------------------------------------------------------
# path -> chmod, read back out of a merged note.

sub modes {

  my ( $note ) = @_;

  my %mode;

  for my $md ( values %$note ) {
    for my $record ( values %$md ) {
      $mode{ $_ } = $record->{ chmod } for @{ $record->{ name } };
    }
  }

  return \%mode;

}

#-------------------------------------------------------------------------------

sub merge {

  my @args = @_;

  return GitPerms::Test::Harness::call( 'merge_notes', @args );

}

#-------------------------------------------------------------------------------

subtest 'rebase: an unchanged path takes the old record over the fresh one' => sub {

  my $old   = { blobA => { 1 => record( '0700', 'sidefile' ) } };
  my $fresh = { blobA => { 2 => record( '0755', 'sidefile' ) }, blobB => { 3 => record( '0644', 'second' ) } };

  my $tree_old = { sidefile => '100755 blobA' };
  my $tree_new = { sidefile => '100755 blobA', second => '100644 blobB' };

  my ( $merged, $carried ) = merge( 'rebase', $old, $fresh, $tree_old, $tree_new );

  is $carried, 1, 'one record carried';

  is_deeply modes( $merged ), { sidefile => '0700', second => '0644' },
    'the 0700 is kept and the file the new base added is still covered';

  is_deeply [ sort keys %{ $merged->{ blobA } } ], [1], 'the fresh record for the path is gone, not left beside it';

};

subtest 'rebase: a path whose object or git mode changed keeps the fresh record' => sub {

  my $old = { blobA => { 1 => record( '0700', 'edited' ) }, blobC => { 4 => record( '0600', 'flipped' ) } };

  my $fresh = { blobZ => { 2 => record( '0644', 'edited' ) }, blobC => { 5 => record( '0755', 'flipped' ) } };

  my $tree_old = { edited => '100644 blobA', flipped => '100644 blobC' };
  my $tree_new = { edited => '100644 blobZ', flipped => '100755 blobC' };

  my ( $merged, $carried ) = merge( 'rebase', $old, $fresh, $tree_old, $tree_new );

  is $carried, 0, 'nothing carried';

  is_deeply modes( $merged ), { edited => '0644', flipped => '0755' }, 'both paths keep what post-commit saw';

};

subtest 'rebase: a path the new commit no longer has is not carried' => sub {

  my $old   = { blobA => { 1 => record( '0700', 'gone' ) } };
  my $fresh = { blobB => { 2 => record( '0644', 'kept' ) } };

  my ( $merged, $carried ) = merge( 'rebase', $old, $fresh, { gone => '100644 blobA' }, { kept => '100644 blobB' } );

  is $carried, 0, 'nothing carried';

  is_deeply modes( $merged ), { kept => '0644' }, 'the deleted path does not reappear in the note';

};

subtest 'rebase: a path to keep is not carried, and only that path' => sub {

  my $old   = { blobA => { 1 => record( '0700', 'kept' ) }, blobB => { 2 => record( '0700', 'carried' ) } };
  my $fresh = { blobA => { 3 => record( '0750', 'kept' ) }, blobB => { 4 => record( '0755', 'carried' ) } };

  my $tree = { kept => '100755 blobA', carried => '100755 blobB' };

  my ( $merged, $carried ) = merge( 'rebase', $old, $fresh, $tree, { %$tree }, { kept => 1 } );

  is $carried, 1, 'one record carried';

  is_deeply modes( $merged ), { kept => '0750', carried => '0700' }, 'the kept path holds its fresh record';

};

subtest 'amend: post-commit saw the work tree, so its record wins' => sub {

  my $old   = { blobA => { 1 => record( '0600', 'plain' ) } };
  my $fresh = { blobA => { 1 => record( '0640', 'plain' ) } };

  my $tree = { plain => '100644 blobA' };

  my ( $merged, $carried ) = merge( 'amend', $old, $fresh, $tree, { %$tree } );

  is $carried, 0, 'nothing carried';

  is_deeply modes( $merged ), { plain => '0640' }, 'the mode changed just before amending is kept';

};

subtest 'amend: a path post-commit skipped is filled in from the old note' => sub {

  my $old   = { blobA => { 1 => record( '0600', 'midedit' ) }, blobB => { 2 => record( '0600', 'plain' ) } };
  my $fresh = { blobB => { 2 => record( '0640', 'plain' ) } };

  my $tree = { midedit => '100644 blobA', plain => '100644 blobB' };

  my ( $merged, $carried ) = merge( 'amend', $old, $fresh, $tree, { %$tree } );

  is $carried, 1, 'one record carried';

  is_deeply modes( $merged ), { midedit => '0600', plain => '0640' }, 'the skipped path is covered again';

};

subtest 'a hard-linked record carries only when every name is unchanged' => sub {

  my $old   = { blobA => { 1 => record( '0700', 'one', 'two' ) } };
  my $fresh = { blobA => { 2 => record( '0755', 'one' ) }, blobZ => { 3 => record( '0755', 'two' ) } };

  my $tree_old = { one => '100755 blobA', two => '100755 blobA' };
  my $tree_new = { one => '100755 blobA', two => '100755 blobZ' };

  my ( $merged, $carried ) = merge( 'rebase', $old, $fresh, $tree_old, $tree_new );

  is $carried, 0, 'not carried while one name changed';

  is_deeply modes( $merged ), { one => '0755', two => '0755' }, 'both names keep their fresh records';

};

subtest 'a fresh record still holding other names keeps its key' => sub {

  my $old   = { blobA => { 7 => record( '0700', 'one' ) } };
  my $fresh = { blobA => { 7 => record( '0755', 'one', 'newlink' ) } };

  my $tree_old = { one => '100755 blobA' };
  my $tree_new = { one => '100755 blobA', newlink => '100755 blobA' };

  my ( $merged ) = merge( 'rebase', $old, $fresh, $tree_old, $tree_new );

  is_deeply modes( $merged ), { one => '0700', newlink => '0755' }, 'each name has exactly one record';

  is_deeply $merged->{ blobA }{ 7 }{ name }, ['newlink'], 'the fresh record kept its key and lost the carried name';

  is $merged->{ blobA }{ '7+' }{ chmod }, '0700', 'the carried record took the next free key';

};

#-------------------------------------------------------------------------------
# Black-box: the script reading and writing real notes.

SKIP: {

  skip 'git is not available', 1
    if ! git_available();

  my $script = GitPerms::Test::Harness::script_path();

  # A repository with two commits standing in for "old" and "new": the same
  # file, so a usable old note would carry.
  my $setup_pair = sub {

    my $repo = new_repo();

    write_file( $repo, 'plain', "plain\n" );
    commit_all( $repo, 'old' );

    my ( $old ) = git_in( $repo, 'rev-parse', 'HEAD' );

    git_in( $repo, 'commit', '--quiet', '--amend', '-m', 'new' );

    my ( $new ) = git_in( $repo, 'rev-parse', 'HEAD' );

    chomp( $old, $new );

    return ( $repo, $old, $new );

  };

  my $add_note = sub {

    my ( $repo, $commit, $text ) = @_;

    my $file = write_file( $repo, '.git/note-input', $text );

    git_in( $repo, 'notes', '--ref', 'gitperms', 'add', '-f', '-F', $file, $commit );

  };

  my $note_of = sub {

    my ( $repo, $commit ) = @_;

    my ( $out, undef, $status ) = git_in( $repo, 'notes', '--ref', 'gitperms', 'show', $commit );

    return $status == 0 ? $out : undef;

  };

  my $rewrite = sub {

    my ( $repo, $command, $pairs ) = @_;

    my $input = write_file( $repo, '.git/rewrite-input', $pairs );

    my ( $out, $err, $status ) = capture_in(
      $repo->{ root },
      $repo->{ env },
      '/bin/sh', '-c', 'exec "$0" "$1" --rewrite "$2" < "$3"',
      $^X, $script, $command, $input
    );

    return { stdout => $out, stderr => $err, exit => $status >> 8 };

  };

  my $note_json = sub {

    my ( $chmod, $blob ) = @_;

    return JSON::PP->new->canonical->encode( { $blob => { 1 => record( $chmod, 'plain' ) } } );

  };

  subtest 'the script merges real notes' => sub {

    my ( $repo, $old, $new ) = $setup_pair->();

    my ( $blob ) = git_in( $repo, 'rev-parse', 'HEAD:plain' );
    chomp $blob;

    $add_note->( $repo, $old, $note_json->( '0600', $blob ) );
    $add_note->( $repo, $new, $note_json->( '0644', $blob ) );

    my $result = $rewrite->( $repo, 'rebase', "$old $new\n" );

    is $result->{ exit }, 0, 'exits 0'
      or diag $result->{ stderr };

    my $merged = JSON::PP->new->decode( $note_of->( $repo, $new ) );

    is_deeply modes( $merged ), { plain => '0600' }, 'the new commit now carries the old mode';

  };

  subtest 'no note on the old commit: nothing to carry, nothing said' => sub {

    my ( $repo, $old, $new ) = $setup_pair->();

    my $fresh = $note_json->( '0644', 'x' );

    $add_note->( $repo, $new, $fresh );

    my $result = $rewrite->( $repo, 'rebase', "$old $new\n" );

    is $result->{ exit },   0,   'exits 0';
    is $result->{ stderr }, q{}, 'and warns about nothing';

    is $note_of->( $repo, $new ), "$fresh\n", 'the fresh note is untouched';

  };

  subtest 'no note on the new commit outside rebase --apply: none is invented' => sub {

    my ( $repo, $old, $new ) = $setup_pair->();

    $add_note->( $repo, $old, $note_json->( '0600', 'x' ) );

    my $result = $rewrite->( $repo, 'rebase', "$old $new\n" );

    is $result->{ exit }, 0, 'exits 0';
    like $result->{ stderr }, qr/has no note/, 'says why it did nothing';

    ok ! defined $note_of->( $repo, $new ), 'the new commit still has no note';

    # The file `git am` keeps in its state directory while it runs; an amend
    # can happen during that time.
    write_file( $repo, '.git/rebase-apply/applying', q{} );

    for my $command ( qw( amend rebase ) ) {

      $rewrite->( $repo, $command, "$old $new\n" );

      ok ! defined $note_of->( $repo, $new ), "nor does it after $command during a git am";

    }

    # An amend during rebase --apply runs post-commit like any other.
    write_file( $repo, '.git/rebase-apply/rebasing', q{} );

    $rewrite->( $repo, 'amend', "$old $new\n" );

    ok ! defined $note_of->( $repo, $new ), 'nor after an amend during rebase --apply';

  };

  subtest 'no note on the new commit during rebase --apply: unchanged paths carry' => sub {

    my ( $repo, $old, $new ) = $setup_pair->();

    my ( $blob ) = git_in( $repo, 'rev-parse', 'HEAD:plain' );
    chomp $blob;

    my $note = { $blob => { 1 => record( '0600', 'plain' ) }, gone => { 2 => record( '0600', 'elsewhere' ) } };

    $add_note->( $repo, $old, JSON::PP->new->encode( $note ) );

    write_file( $repo, '.git/rebase-apply/rebasing', q{} );

    my $result = $rewrite->( $repo, 'rebase', "$old $new\n" );

    is $result->{ exit },   0,   'exits 0';
    is $result->{ stderr }, q{}, 'and warns about nothing';

    is_deeply modes( JSON::PP->new->decode( $note_of->( $repo, $new ) || '{}' ) ), { plain => '0600' },
      'the new commit records the path both commits hold, and no other';

  };

  subtest 'a broken note on the new commit during rebase --apply is left alone' => sub {

    my ( $repo, $old, $new ) = $setup_pair->();

    $add_note->( $repo, $old, $note_json->( '0600', 'x' ) );
    $add_note->( $repo, $new, "{ broken\n" );

    write_file( $repo, '.git/rebase-apply/rebasing', q{} );

    my $result = $rewrite->( $repo, 'rebase', "$old $new\n" );

    like $result->{ stderr }, qr/Not merging/, 'says it did not merge';

    is $note_of->( $repo, $new ), "{ broken\n", 'the note is untouched';

  };

  for my $case (
    [ 'old note is not JSON',                  'old', "not json\n" ],
    [ 'old note is JSON of the wrong shape',   'old', "[1,2,3]\n" ],
    [ 'fresh note is not JSON',                'new', "{ broken\n" ],
    [ 'fresh note is JSON of the wrong shape', 'new', qq({"a":{"1":"x"}}\n) ],
  ) {

    my ( $label, $which, $bad ) = @$case;

    subtest $label => sub {

      my ( $repo, $old, $new ) = $setup_pair->();

      my %text = ( old => $note_json->( '0600', 'x' ), new => $note_json->( '0644', 'x' ) );

      $text{ $which } = $bad;

      $add_note->( $repo, $old, $text{ old } );
      $add_note->( $repo, $new, $text{ new } );

      my $before = $note_of->( $repo, $new );

      my $result = $rewrite->( $repo, 'rebase', "$old $new\n" );

      is $result->{ exit }, 0, 'exits 0';
      like $result->{ stderr }, qr/Not merging/, 'says it did not merge';

      is $note_of->( $repo, $new ), $before, 'the new commit keeps its note byte for byte';

    };

  } ## end for my $case ( [ 'old note is not JSON'...])

  subtest 'a rewritten parent with an unusable note passes nothing on' => sub {

    my $repo = new_repo();

    write_file( $repo, 'plain', "plain\n" );
    commit_all( $repo, 'old parent' );

    write_file( $repo, 'other', "other\n" );
    commit_all( $repo, 'old child' );

    my ( $old_parent ) = git_in( $repo, 'rev-parse', 'HEAD~1' );
    my ( $old_child )  = git_in( $repo, 'rev-parse', 'HEAD' );

    chomp( $old_parent, $old_child );

    git_in( $repo, 'checkout',    '--quiet', '--detach', $old_parent );
    git_in( $repo, 'commit',      '--quiet', '--amend',  '-m', 'new parent' );
    git_in( $repo, 'cherry-pick', $old_child );

    my ( $new_parent ) = git_in( $repo, 'rev-parse', 'HEAD~1' );
    my ( $new_child )  = git_in( $repo, 'rev-parse', 'HEAD' );
    my ( $blob )       = git_in( $repo, 'rev-parse', 'HEAD:plain' );

    chomp( $new_parent, $new_child, $blob );

    $add_note->( $repo, $old_parent, $note_json->( '0600', $blob ) );
    $add_note->( $repo, $new_parent, "{ broken\n" );
    $add_note->( $repo, $old_child,  $note_json->( '0600', $blob ) );
    $add_note->( $repo, $new_child,  $note_json->( '0644', $blob ) );

    my $result = $rewrite->( $repo, 'rebase', "$old_parent $new_parent\n$old_child $new_child\n" );

    is $result->{ exit }, 0, 'exits 0'
      or diag $result->{ stderr };

    is_deeply modes( JSON::PP->new->decode( $note_of->( $repo, $new_child ) ) ), { plain => '0600' },
      'the child still takes its own old record';

  };

  subtest 'option handling' => sub {

    my ( $repo ) = $setup_pair->();

    my $bogus = run_script( $repo, [ '--rewrite', 'filter-branch' ] );

    isnt $bogus->{ exit }, 0, 'an unknown command is refused';
    like $bogus->{ stderr }, qr/amend or rebase/, 'naming the commands it takes';

    my $both = run_script( $repo, [ '--rewrite', 'amend', '--save' ] );

    isnt $both->{ exit }, 0, '--rewrite with --save is refused';
    like $both->{ stderr }, qr/mutually exclusive/, 'as mutually exclusive';

  };

} ## end SKIP:

done_testing();
