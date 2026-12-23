#!/usr/bin/env perl

# --set against a note written to do harm (#46). Anyone who can push the
# notes ref writes the note every clone restores from, so each case here is a
# note --save would never write. Every case asserts the files it aims at are
# byte- and mode-identical afterwards.
#
# Two outcomes, and the table says which each case gets:
#
#   refuse - a note no --save writes: a path outside the work tree, a field
#            of the wrong shape. The whole --set stops, as for an invalid
#            note, and nothing at all is changed.
#   skip   - a record that is well formed but does not match the work tree:
#            an untracked path, a symlink, another type. That record is
#            skipped with a warning and the rest of the note still applies.
#
# Every note carries one honest record as well, restoring 'victim' to 0640,
# which is how a case shows whether the rest of the note applied.

## no critic qw( ValuesAndExpressions::ProhibitLeadingZeros Lax::ProhibitLeadingZeros::ExceptChmod )

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Path qw( mkpath );
use File::Spec ();
use File::Temp qw( tempdir );
use File::stat ();
use JSON::PP   ();

use GitPerms::Test::Harness ();
use GitPerms::Test::Repo    qw( git_available git_in new_repo write_file commit_all run_script note_for_head );

plan skip_all => 'git is not available'
  if ! git_available();

#-------------------------------------------------------------------------------
# A repository with one of everything a hostile note might aim at, a saved
# note, and a target outside the work tree. Returns ( $repo, $template ),
# where $template is victim's record from the saved note.

sub fixture {

  my $repo = new_repo();
  my $root = $repo->{ root };

  my $outside = File::Spec->catdir( $repo->{ base }, 'outside' );

  mkpath( $outside );

  my $target = File::Spec->catfile( $outside, 'target' );

  open my $fh, '>', $target or die "create $target: $!";
  print { $fh } "outside\n";
  close $fh;

  chmod 0600, $target;

  write_file( $repo, 'victim',    "victim\n" );
  write_file( $repo, 'other',     "other\n" );
  write_file( $repo, 'same_a',    "same\n" );
  write_file( $repo, 'same_b',    "same\n" );
  write_file( $repo, 'sub/inner', "inner\n" );
  write_file( $repo, 'dir/f',     "f\n" );

  symlink '../outside/target', File::Spec->catfile( $root, 'alink' )
    or die "symlink: $!";

  chmod 0640, File::Spec->catfile( $root, 'victim' );

  commit_all( $repo, 'initial' );

  write_file( $repo, 'untracked', "untracked\n" );

  my $saved = run_script( $repo, ['--save'] );

  die "--save failed: $saved->{ stderr }"
    if $saved->{ exit };

  my $note = JSON::PP->new->utf8->decode( note_for_head( $repo ) );

  my ( $template ) = grep { ( $_->{ name }[0] // q{} ) eq 'victim' } map { values %$_ } values %$note;

  # Victim drifts, so the honest record has something to do.
  chmod 0600, File::Spec->catfile( $root, 'victim' );

  return ( $repo, $template );

} ## end sub fixture

#-------------------------------------------------------------------------------
# $template with %override laid over it; an undef value removes the field.

sub record {

  my ( $template, %override ) = @_;

  my %record = %$template;

  for my $field ( keys %override ) {

    if ( defined $override{ $field } ) { $record{ $field } = $override{ $field } }
    else                               { delete $record{ $field } }

  }

  return \%record;

}

#-------------------------------------------------------------------------------
# What a path is, without following it: enough to tell any change apart.

sub snapshot {

  my ( $path ) = @_;

  my @st = lstat $path
    or return 'absent';

  my $content = q{};

  if ( -f _ && open my $fh, '<', $path ) {

    local $/;
    $content = <$fh> // q{};
    close $fh;

  }

  return sprintf '%o ino=%d nlink=%d size=%d mtime=%d %s', $st[2], $st[1], $st[3], $st[7], $st[9], $content;

} ## end sub snapshot

#-------------------------------------------------------------------------------

sub mode_of {

  my ( $path ) = @_;

  return sprintf '%04o', ( lstat $path )[2] & 07777;

}

#-------------------------------------------------------------------------------
# Each case: label, outcome, the message expected on stderr, and the hostile
# records, built from victim's saved record. $outside is the absolute path of
# the target beyond the work tree.

my @CASES = (

  # A: paths
  [ 'an absolute path outside the tree',
    'refuse',
    qr/outside the work tree/,
    sub { record( $_[0], name => [ $_[1] ], chmod => '0666' ) }
  ],
  [ "a path climbing out with '..'",
    'refuse',
    qr/outside the work tree/,
    sub { record( $_[0], name => ['../outside/target'], chmod => '0666' ) }
  ],
  [ 'a path through a tracked symlink',
    'skip',
    qr/alink is a symbolic link in HEAD/,
    sub { record( $_[0], name => ['alink'], type => 'RF', chmod => '0666' ) }
  ],
  [ '.git/config', 'refuse', qr/outside the work tree/, sub { record( $_[0], name => ['.git/config'], chmod => '0666' ) } ],
  [ '.GIT/config, in another case',
    'refuse',
    qr/outside the work tree/,
    sub { record( $_[0], name => ['.GIT/config'], chmod => '0666' ) }
  ],
  [ 'an untracked file',
    'skip',
    qr/untracked is not tracked in HEAD/,
    sub { record( $_[0], name => ['untracked'], chmod => '0666' ) }
  ],
  [ 'the work-tree root',
    'refuse',
    qr/outside the work tree/,
    sub { record( $_[0], name => ['.'], type => 'DIR', chmod => '0777' ) }
  ],
  [ 'a path with an empty component',
    'refuse',
    qr/outside the work tree/,
    sub { record( $_[0], name => ['sub//inner'], chmod => '0666' ) }
  ],
  [ 'a directory the note calls a file',
    'skip',
    qr/sub is not what the note records/,
    sub { record( $_[0], name => ['sub'], type => 'RF', chmod => '0777' ) }
  ],
  [ 'a file the note calls a directory',
    'skip',
    qr/other is not what the note records/,
    sub { record( $_[0], name => ['other'], type => 'DIR', chmod => '0777' ) }
  ],

  # git reports dir/f deleted, so the ignore list skips it before any check
  # and nothing is said; restorable's own check is pinned at the end.
  [ 'a tracked path under a directory replaced by a symlink',
    'skip', undef, sub { record( $_[0], name => ['dir/f'], chmod => '0666' ) }, 'swap-dir'
  ],

  # B: hard links
  [ 'a hard link to a file outside the tree',
    'refuse',
    qr/outside the work tree/,
    sub { record( $_[0], name => [ 'victim', $_[1] ], type => 'HL' ) }
  ],
  [ 'a hard link into .git/hooks',
    'refuse',
    qr/outside the work tree/,
    sub { record( $_[0], name => [ 'victim', '.git/hooks/pre-commit' ], type => 'HL' ) }
  ],
  [ 'a hard link whose first name does not exist',
    'skip',
    qr/missing is not tracked/,
    sub { record( $_[0], name => [ 'missing', 'other' ], type => 'HL' ) }
  ],
  [ 'a hard link between different content',
    'skip',
    qr/do not hold the same tracked content/,
    sub { record( $_[0], name => [ 'same_a', 'other' ], type => 'HL' ) }
  ],
  [ 'a hard link onto an untracked file',
    'skip',
    qr/do not hold the same tracked content/,
    sub { record( $_[0], name => [ 'same_a', 'untracked' ], type => 'HL' ) }
  ],
  [ 'a hard link onto a tracked symlink',
    'skip',
    qr/do not hold the same tracked content/,
    sub { record( $_[0], name => [ 'same_a', 'alink' ], type => 'HL' ) }
  ],
  [ 'a hard link with one name', 'refuse', qr/fewer than two names/, sub { record( $_[0], name => ['same_a'], type => 'HL' ) } ],

  # C: values
  [ 'chmod that is not octal',        'refuse', qr/chmod/,                sub { record( $_[0], chmod      => 'rwx' ) } ],
  [ 'chmod missing',                  'refuse', qr/chmod/,                sub { record( $_[0], chmod      => undef ) } ],
  [ 'chmod as a JSON number',         'refuse', qr/chmod/,                sub { record( $_[0], chmod      => 644 ) } ],
  [ 'chmod as a 4-digit JSON number', 'refuse', qr/chmod/,                sub { record( $_[0], chmod      => 1777 ) } ],
  [ 'chmod of five digits',           'refuse', qr/chmod/,                sub { record( $_[0], chmod      => '00644' ) } ],
  [ 'a non-numeric uid',              'refuse', qr/uid/,                  sub { record( $_[0], uid        => 'root' ) } ],
  [ 'a negative gid',                 'refuse', qr/gid/,                  sub { record( $_[0], gid        => -1 ) } ],
  [ 'a fractional uid',               'refuse', qr/uid/,                  sub { record( $_[0], uid        => 1.5 ) } ],
  [ 'uid -1 spelled unsigned',        'refuse', qr/uid/,                  sub { record( $_[0], uid        => 4_294_967_295 ) } ],
  [ 'a non-numeric atime',            'refuse', qr/atime/,                sub { record( $_[0], atime      => 'now' ) } ],
  [ 'non-numeric flags',              'refuse', qr/extnd_attr/,           sub { record( $_[0], extnd_attr => 'i' ) } ],
  [ 'no name',                        'refuse', qr/names/,                sub { record( $_[0], name       => undef ) } ],
  [ 'an empty list of names',         'refuse', qr/names/,                sub { record( $_[0], name       => [] ) } ],
  [ 'an empty name',                  'refuse', qr/name/,                 sub { record( $_[0], name       => [q{}] ) } ],
  [ 'a name that is an object',       'refuse', qr/name/,                 sub { record( $_[0], name       => [ {} ] ) } ],
  [ 'an unknown type',                'refuse', qr/type/,                 sub { record( $_[0], type       => 'XX' ) } ],
  [ 'no type',                        'refuse', qr/type/,                 sub { record( $_[0], type       => undef ) } ],
  [ 'a second record for one path',   'refuse', qr/named more than once/, sub { record( $_[0], name       => ['victim'] ) } ],

  # Names are printed escaped.
  [ 'a name carrying a terminal escape',
    'skip',
    qr/a\\x\{1b\}\[31mb is not tracked/,
    sub { record( $_[0], name => ["a\e[31mb"] ) }
  ],
  [ 'a name outside Latin-1', 'skip', qr/\xe2\x98\x83 is not tracked/, sub { record( $_[0], name => ["\x{2603}"] ) } ],

);

#-------------------------------------------------------------------------------

for my $case ( @CASES ) {

  my ( $label, $outcome, $message, $build, $setup ) = @$case;

  subtest "$label: $outcome" => sub {

    my ( $repo, $template ) = fixture();
    my $root = $repo->{ root };

    my $outside = File::Spec->catfile( $repo->{ base }, 'outside', 'target' );

    if ( ( $setup // q{} ) eq 'swap-dir' ) {

      # dir/f is tracked; dir becomes a symlink to a directory outside.
      my $away = File::Spec->catdir( $repo->{ base }, 'away' );

      mkpath( $away );
      rename File::Spec->catfile( $root, 'dir', 'f' ), File::Spec->catfile( $away, 'f' ) or die "rename: $!";
      rmdir File::Spec->catdir( $root, 'dir' ) or die "rmdir: $!";
      symlink $away, File::Spec->catfile( $root, 'dir' ) or die "symlink: $!";
      chmod 0600, File::Spec->catfile( $away, 'f' );

    }

    my %note
      = ( deadbeef => { 1 => record( $template, name => ['victim'], chmod => '0640' ), 2 => $build->( $template, $outside ), }, );

    my $file = File::Spec->catfile( $repo->{ base }, 'note.json' );

    open my $fh, '>', $file or die "write $file: $!";
    print { $fh } JSON::PP->new->utf8->canonical->encode( \%note );
    close $fh;

    my ( undef, $add_err, $add_status ) = git_in( $repo, qw( notes --ref gitperms add --force -F ), $file, 'HEAD' );

    is $add_status, 0, 'the hostile note is in place'
      or diag $add_err;

    my @watched = (
      $outside,
      File::Spec->catfile( $repo->{ base }, 'away', 'f' ),
      map { File::Spec->catfile( $root, $_ ) }
        qw( other same_a same_b untracked sub sub/inner alink missing .git/config .git/hooks/pre-commit ),
    );

    my %before = map { $_ => snapshot( $_ ) } @watched, $root;

    my $result = run_script( $repo, ['--set'] );

    my %after = map { $_ => snapshot( $_ ) } @watched, $root;

    is_deeply \%after, \%before, 'every target is byte- and mode-identical';

    like $result->{ stderr }, $message, 'the message says why'
      if defined $message;

    unlike $result->{ stderr }, qr/ at \S+ line \d+|Wide character/, 'no raw perl trace or warning';

    unlike $result->{ stderr }, qr/\e/, 'no raw escape character';

    if ( $outcome eq 'refuse' ) {

      is $result->{ exit }, 1, '--set exits 1, as every refusal does';

      like $result->{ stderr }, qr/not valid gitperms JSON.*\n.*no file was changed/, 'the whole note is refused';

      is mode_of( File::Spec->catfile( $root, 'victim' ) ), '0600', 'not even the honest record was applied';

    } else {

      is $result->{ exit }, 0, '--set exits 0';

      is mode_of( File::Spec->catfile( $root, 'victim' ) ), '0640', 'the rest of the note still applied';

    }
  };
} ## end for my $case ( @CASES)

#-------------------------------------------------------------------------------

subtest 'absent uid, gid and times are left alone, not read as 0' => sub {

  my ( $repo, $template ) = fixture();

  my $victim = File::Spec->catfile( $repo->{ root }, 'victim' );

  my $mtime = ( lstat $victim )[9];

  my %note = ( deadbeef => { 1 => record( $template, map { $_ => undef } qw( uid gid atime mtime extnd_attr ) ) } );

  git_in( $repo, qw( notes --ref gitperms add --force -m ), JSON::PP->new->encode( \%note ), 'HEAD' );

  my $result = run_script( $repo, ['--set'] );

  is $result->{ exit }, 0, '--set exits 0';

  is mode_of( $victim ), '0640', 'the mode was applied';

  is( ( lstat $victim )[9], $mtime, 'the mtime was not set to the epoch' );

};

#-------------------------------------------------------------------------------

subtest '--quiet silences a skipped record' => sub {

  my ( $repo, $template ) = fixture();

  my %note = ( deadbeef => { map { $_ => record( $template, name => ["gone$_"] ) } 1 .. 50 } );

  git_in( $repo, qw( notes --ref gitperms add --force -m ), JSON::PP->new->encode( \%note ), 'HEAD' );

  my $noisy = run_script( $repo, ['--set'] );

  like $noisy->{ stderr }, qr/gone1 is not tracked in HEAD, skipping/, 'without --quiet each one is named';

  my $quiet = run_script( $repo, [ '--set', '--quiet' ] );

  is $quiet->{ exit },   0,   '--set --quiet exits 0';
  is $quiet->{ stderr }, q{}, '--quiet says nothing about them';

};

#-------------------------------------------------------------------------------

subtest 'a note above the size cap is refused before it is parsed' => sub {

  my ( $repo, $template ) = fixture();

  my $pkg = GitPerms::Test::Harness::load();

  my $cap = $pkg->NOTE_MAX_BYTES;

  # A valid note, honest except for its length. git strips trailing
  # whitespace from a note, so the padding is a field of the record.
  my $sized = sub {

    my ( $bytes ) = @_;

    my $encode = sub { JSON::PP->new->utf8->encode( { deadbeef => { 1 => record( $template, chmod => '0640', pad => $_[0] ) } } ) };

    my $json = $encode->( q{} );

    # The note git stores ends in a newline, which the limit counts.
    $json = $encode->( 'x' x ( $bytes - 1 - length $json ) );

    my $file = File::Spec->catfile( $repo->{ base }, 'big.json' );

    open my $fh, '>', $file or die "write $file: $!";
    print { $fh } $json;
    close $fh;

    my ( undef, $add_err, $add_status ) = git_in( $repo, qw( notes --ref gitperms add --force -F ), $file, 'HEAD' );

    die "git notes add: $add_err" if $add_status;

    my ( $blob ) = git_in( $repo, qw( notes --ref gitperms list HEAD ) );

    chomp $blob;

    my ( $size ) = git_in( $repo, qw( cat-file -s ), $blob );

    chomp $size;

    return $size;

  };

  is $sized->( $cap + 1 ), $cap + 1, 'a note one byte over the cap is in place';

  my $victim = File::Spec->catfile( $repo->{ root }, 'victim' );

  my $result = run_script( $repo, [ '--set', '--quiet' ] );

  is $result->{ exit }, 1, '--set exits 1, as every refusal does';

  my $over = $cap + 1;

  like $result->{ stderr }, qr/is $over bytes, over the $cap-byte limit/, 'the message gives the size and the limit';

  like $result->{ stderr }, qr/git config gitperms\.maxNoteBytes/, '...and names the setting';

  unlike $result->{ stderr }, qr/--save/, '...and does not suggest rewriting the note';

  is mode_of( $victim ), '0600', 'no file was changed';

  # A larger repository raises the limit, with git's own suffixes.
  git_in( $repo, qw( config gitperms.maxNoteBytes 32m ) );

  $result = run_script( $repo, [ '--set', '--quiet' ] );

  is $result->{ exit }, 0, 'a raised limit accepts the note';

  is mode_of( $victim ), '0640', '...and applies it';

  # The boundary, cheaply, under a small limit.
  git_in( $repo, qw( config gitperms.maxNoteBytes 4096 ) );

  is $sized->( 4097 ), 4097, 'a note one byte over a 4096-byte limit is in place';

  chmod 0600, $victim;

  $result = run_script( $repo, [ '--set', '--quiet' ] );

  isnt $result->{ exit }, 0, 'it is refused';

  is $sized->( 4096 ), 4096, 'a note exactly at the limit is in place';

  $result = run_script( $repo, [ '--set', '--quiet' ] );

  is $result->{ exit }, 0, 'it is accepted';

  is mode_of( $victim ), '0640', '...and applied';

  # A value git cannot read, or one that would switch the limit off, falls
  # back to the default and says so.
  is $sized->( 4097 ), 4097, 'a 4097-byte note is back in place';

  for my $bad ( qw( lots 0 -1 ) ) {

    git_in( $repo, 'config', 'gitperms.maxNoteBytes', $bad );

    chmod 0600, $victim;

    $result = run_script( $repo, [ '--set', '--quiet' ] );

    is $result->{ exit }, 0, "maxNoteBytes=$bad: the default limit is used";

    like $result->{ stderr }, qr/Ignoring gitperms\.maxNoteBytes/, "maxNoteBytes=$bad: reported, even under --quiet";

    is mode_of( $victim ), '0640', "maxNoteBytes=$bad: the note was applied";

  }

  # --save warns when it writes a note this clone will refuse.
  git_in( $repo, qw( config gitperms.maxNoteBytes 1k ) );

  my $save = run_script( $repo, [ '--save', '--force', '--quiet' ] );

  is $save->{ exit }, 0, '--save still writes the note';

  like $save->{ stderr }, qr/over the 1024-byte limit, so --set will refuse it/, '--save warns, even under --quiet';

  like $save->{ stderr }, qr/git config gitperms\.maxNoteBytes/, '...and names the setting';

};

#-------------------------------------------------------------------------------

subtest 'restorable refuses a symlinked directory or file' => sub {

  # End to end, git reports such a path deleted or retyped and the ignore
  # list skips it first, so these checks are pinned here on their own.

  my $pkg = GitPerms::Test::Harness::load();

  $pkg->can( 't_set_quiet' )->( 1 );

  my $dir = tempdir( 'gitperms-restorable-XXXXXX', TMPDIR => 1, CLEANUP => 1 );

  mkpath( File::Spec->catdir( $dir, 'real' ) );

  open my $fh, '>', File::Spec->catfile( $dir, 'real', 'f' ) or die "create: $!";
  close $fh;

  symlink 'real',   File::Spec->catfile( $dir, 'link' )  or die "symlink: $!";
  symlink 'real/f', File::Spec->catfile( $dir, 'flink' ) or die "symlink: $!";

  # flink is a file in HEAD and a symlink on disk.
  my $tracked = { 'real/f' => '100644 abc', 'link/f' => '100644 abc', real => '040000 def', flink => '100644 abc' };

  my $restorable = $pkg->can( 'restorable' );

  require Cwd;

  my $cwd = Cwd::getcwd();

  chdir $dir or die "chdir: $!";

  my $real = $restorable->( 'real/f', 'RF', $tracked );
  my $link = $restorable->( 'link/f', 'RF', $tracked );
  my $as   = $restorable->( 'real',   'RF', $tracked );
  my $sym  = $restorable->( 'flink',  'RF', $tracked );

  chdir $cwd or die "chdir: $!";

  ok $real,   'a path under a real directory is restorable';
  ok ! $link, 'the same path under a symlink is not';
  ok ! $as,   'nor is a directory recorded as a file';
  ok ! $sym,  'nor a tracked file that is a symlink on disk';

};

#-------------------------------------------------------------------------------

subtest 'a path swapped for a symlink after it was checked is not followed' => sub {

  # The race, made deterministic: restorable() has passed the path, and it
  # is replaced by a symlink to a file outside before apply_record acts.

  my $pkg = GitPerms::Test::Harness::load();

  $pkg->can( 't_set_quiet' )->( 1 );

  my $dir = tempdir( 'gitperms-swap-XXXXXX', TMPDIR => 1, CLEANUP => 1 );

  my ( $file, $outside ) = map { File::Spec->catfile( $dir, $_ ) } qw( file outside );

  for my $path ( $file, $outside ) {

    open my $fh, '>', $path or die "create $path: $!";
    close $fh;

    chmod 0600, $path;

  }

  my $st = File::stat::lstat( $file );

  unlink $file or die "unlink: $!";
  symlink $outside, $file or die "symlink: $!";

  my $record = { name => [$file], type => 'RF', chmod => '0666', atime => 0, mtime => 0 };

  my @warnings;

  {
    local $SIG{ __WARN__ } = sub { push @warnings, @_ };

    $pkg->can( 'apply_record' )->( $file, $st, $record, 0 );
  }

  is mode_of( $outside ), '0600', 'the file outside keeps its mode';

  isnt( ( lstat $outside )[9], 0, '...and its mtime' );

  like join( q{}, @warnings ), qr/without following a link|changed while/, 'the swap is reported';

  # A hard link to the file outside is no symlink, so only the inode check
  # tells it from the file that was checked.
  unlink $file or die "unlink: $!";
  link $outside, $file or die "link: $!";

  @warnings = ();

  {
    local $SIG{ __WARN__ } = sub { push @warnings, @_ };

    $pkg->can( 'apply_record' )->( $file, $st, $record, 0 );
  }

  is mode_of( $outside ), '0600', 'a hard link swapped in is not changed either';

  like join( q{}, @warnings ), qr/changed while/, '...and is reported';

};

#-------------------------------------------------------------------------------

subtest 'restorecon is never handed a name containing a newline' => sub {

  # restorecon -f reads one path a line, so "a\n/etc/shadow" would be two.

  my $pkg = GitPerms::Test::Harness::load();

  my $dir = tempdir( 'gitperms-restorecon-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
  my $log = File::Spec->catfile( $dir, 'seen' );
  my $bin = File::Spec->catdir( $dir, 'bin' );

  mkpath( $bin );

  my $stub = File::Spec->catfile( $bin, 'restorecon' );

  open my $fh, '>', $stub or die "create stub: $!";
  print { $fh } "#!/bin/sh\ncat > '$log'\n";
  close $fh or die "close stub: $!";

  chmod 0755, $stub;

  $pkg->can( 't_set_se_enforcing' )->( 1 );
  $pkg->can( 't_set_topdir' )->( $dir );
  $pkg->can( 't_set_quiet' )->( 1 );

  my @warnings;

  {
    local $SIG{ __WARN__ } = sub { push @warnings, @_ };
    local $ENV{ PATH }     = "$bin:$ENV{ PATH }";

    $pkg->can( 'restor_ctx' )->( [ 'plain', "evil\n/etc/shadow" ] );
  }

  open $fh, '<', $log or die "read $log: $!";
  my @seen = <$fh>;
  close $fh;

  is_deeply \@seen, ["$dir/plain\n"], 'only the plain name reached restorecon';

  like join( q{}, @warnings ), qr/containing a newline/, 'the skipped name is reported, even under --quiet';

  $pkg->can( 't_set_se_enforcing' )->( 0 );

};

done_testing();
