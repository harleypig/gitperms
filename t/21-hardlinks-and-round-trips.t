#!/usr/bin/env perl

# What --set still does for an honest note, after it stopped trusting the
# note's paths and types (#46): a hard link record joins its names again, by
# linking under a temporary name and renaming it into place, and a --save
# then --set round trip puts every record type back.

## no critic qw( ValuesAndExpressions::ProhibitLeadingZeros Lax::ProhibitLeadingZeros::ExceptChmod )

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Spec ();
use File::Temp qw( tempdir );
use File::stat ();

use GitPerms::Test::Harness ();

use GitPerms::Test::Repo qw( git_available new_repo write_file commit_all run_script note_for_head );

plan skip_all => 'git is not available'
  if ! git_available();

#-------------------------------------------------------------------------------

sub mode_of {

  my ( $path ) = @_;

  return sprintf '%04o', ( lstat $path )[2] & 07777;

}

#-------------------------------------------------------------------------------

sub ino_of {

  my ( $path ) = @_;

  return ( lstat $path )[1];

}

#-------------------------------------------------------------------------------
# Replace $path with a copy of itself: same content, a new inode.

sub unlink_into_copy {

  my ( $path ) = @_;

  open my $in, '<', $path or die "read $path: $!";
  local $/;
  my $content = <$in>;
  close $in;

  unlink $path or die "unlink $path: $!";

  open my $out, '>', $path or die "write $path: $!";
  print { $out } $content;
  close $out;

  return;

} ## end sub unlink_into_copy

#-------------------------------------------------------------------------------

subtest 'a hard link record joins its names again' => sub {

  my $repo = new_repo();
  my $root = $repo->{ root };

  my $first  = write_file( $repo, 'sub/first', "shared\n" );
  my $second = File::Spec->catfile( $root, 'sub', 'second' );
  my $third  = File::Spec->catfile( $root, 'third' );

  link $first, $second or plan skip_all => "hardlinks unsupported: $!";
  link $first, $third  or plan skip_all => "hardlinks unsupported: $!";

  chmod 0640, $first;

  commit_all( $repo, 'initial' );

  run_script( $repo, ['--save'] );

  like note_for_head( $repo ), qr/"type" : "HL"/, 'the note records a hard link';

  # What a fresh checkout leaves: three files, three inodes.
  unlink_into_copy( $_ ) for $second, $third;

  chmod 0600, $first, $second, $third;

  isnt ino_of( $second ), ino_of( $first ), 'the names are separate files before --set';

  my $result = run_script( $repo, ['--set'] );

  is $result->{ exit }, 0, '--set exits 0';

  is ino_of( $second ), ino_of( $first ), 'sub/second is a hard link to sub/first again';
  is ino_of( $third ),  ino_of( $first ), 'third, in another directory, is too';

  is mode_of( $_ ), '0640', "the mode is restored on $_" for $first, $second, $third;

  opendir my $dh, File::Spec->catdir( $root, 'sub' ) or die "opendir: $!";
  my @temp = grep { /^\.gitperms-link-/ } readdir $dh;
  closedir $dh;

  opendir $dh, $root or die "opendir: $!";
  push @temp, grep { /^\.gitperms-link-/ } readdir $dh;
  closedir $dh;

  is_deeply \@temp, [], 'no temporary link is left behind';

  my $again = run_script( $repo, ['--set'] );

  unlike $again->{ stderr }, qr/Hardlinked/, 'names already linked are left as they are';

};

#-------------------------------------------------------------------------------

subtest 'a round trip restores every record type' => sub {

  my $repo = new_repo();
  my $root = $repo->{ root };

  my $file = write_file( $repo, 'dir/file', "file\n" );
  my $dir  = File::Spec->catdir( $root, 'dir' );
  my $hl_a = write_file( $repo, 'hl_a', "linked\n" );
  my $hl_b = File::Spec->catfile( $root, 'hl_b' );

  link $hl_a, $hl_b or plan skip_all => "hardlinks unsupported: $!";

  symlink 'dir/file', File::Spec->catfile( $root, 'alink' ) or plan skip_all => "symlinks unsupported: $!";

  chmod 0640, $file;
  chmod 0750, $dir;
  chmod 0604, $hl_a;

  commit_all( $repo, 'initial' );

  my $saved = run_script( $repo, ['--save'] );

  is $saved->{ exit }, 0, '--save exits 0';

  my $note = note_for_head( $repo );

  like $note, qr/"type" : "$_"/, "the note records a $_" for qw( RF DIR SL HL );

  chmod 0600, $file, $hl_a;
  chmod 0700, $dir;

  my $result = run_script( $repo, ['--set'] );

  is $result->{ exit }, 0, '--set exits 0';

  is mode_of( $file ), '0640', 'RF restored';
  is mode_of( $dir ),  '0750', 'DIR restored';
  is mode_of( $hl_a ), '0604', 'HL restored';

  ok -l File::Spec->catfile( $root, 'alink' ), 'SL is still a symlink';

  unlike $result->{ stderr }, qr/skipping|not valid/, 'nothing honest was skipped';

};

#-------------------------------------------------------------------------------

subtest 'a file dated before 1970 round-trips' => sub {

  # stat reports negative times for it, and --save records them.

  my $repo = new_repo();

  my $old = write_file( $repo, 'old', "old\n" );

  commit_all( $repo, 'initial' );

  utime -315_619_200, -315_619_200, $old or plan skip_all => "negative times unsupported: $!";

  plan skip_all => 'this filesystem does not keep negative times'
    if ( lstat $old )[9] != -315_619_200;

  chmod 0640, $old;

  my $saved = run_script( $repo, ['--save'] );

  is $saved->{ exit }, 0, '--save exits 0';

  like note_for_head( $repo ), qr/"mtime" : -315619200/, 'the note records the negative mtime';

  chmod 0600, $old;
  utime 0, 0, $old;

  my $result = run_script( $repo, ['--set'] );

  is $result->{ exit }, 0, '--set accepts the note --save wrote';

  is mode_of( $old ), '0640', 'the mode is restored';

  is( ( lstat $old )[9], -315_619_200, 'the pre-1970 mtime is restored' );

};

#-------------------------------------------------------------------------------

subtest 'files the user cannot read are still restored' => sub {

  # Each is opened without following a link, and a file its owner cannot
  # read gets an O_PATH handle instead. Driven through apply_record: end to
  # end, git cannot hash an unreadable file, reports it modified, and the
  # ignore list skips it before --set reaches it.

  plan skip_all => 'O_PATH is Linux-only' if $^O ne 'linux';

  plan skip_all => 'root reads everything, so this tests nothing' if $> == 0;

  my $pkg = GitPerms::Test::Harness::load();

  $pkg->can( 't_set_quiet' )->( 1 );

  my $dir = tempdir( 'gitperms-unreadable-XXXXXX', TMPDIR => 1, CLEANUP => 1 );

  for my $case ( [ none => 0000 ], [ write => 0200 ] ) {

    my ( $label, $mode ) = @$case;

    my $path = File::Spec->catfile( $dir, $label );

    open my $fh, '>', $path or die "create $path: $!";
    close $fh;

    chmod $mode, $path;

    my @warnings;

    {
      local $SIG{ __WARN__ } = sub { push @warnings, @_ };

      $pkg->can( 'apply_record' )->( $path, File::stat::lstat( $path ), { type => 'RF', chmod => '0640' }, 0 );
    }

    is mode_of( $path ), '0640', sprintf 'a mode %04o file is restored', $mode;

    is join( q{}, @warnings ), q{}, '...with nothing to report';

  } ## end for my $case ( [ none...])
};

done_testing();
