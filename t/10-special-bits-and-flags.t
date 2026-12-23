#!/usr/bin/env perl

# Two restore behaviours reported broken in 2013 that are right today, pinned
# end to end through --save and --set so they stay that way:
#
#   #4 - setuid and setgid bits come back from a note
#   #3 - a user-settable attribute flag is recorded as itself, not as 0, and
#        comes back from the note
#
# Both are privileged restores, which --set applies only when the local git
# config sets gitperms.restorePrivileged (#46), so each repository here sets
# it. t/20-privileged-opt-in.t covers the default without it.

## no critic qw( ValuesAndExpressions::ProhibitLeadingZeros Lax::ProhibitLeadingZeros::ExceptChmod )

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Spec ();
use File::Temp qw( tempdir );
use JSON::PP   ();

use GitPerms::Test::Harness ();
use GitPerms::Test::Repo    qw( capture git_available git_in new_repo write_file commit_all run_script note_for_head );

plan skip_all => 'git is not available'
  if ! git_available();

# FS_NODUMP_FL from linux/fs.h: in FS_FL_USER_MODIFIABLE, so a file's owner
# may set and clear it without CAP_LINUX_IMMUTABLE.
my $NODUMP = 0x00000040;

#-------------------------------------------------------------------------------
# The note, flattened into { filename => inode-record }.

sub note_by_name {

  my ( $repo ) = @_;

  my $raw = note_for_head( $repo )
    or return {};

  my $note = JSON::PP->new->utf8->decode( $raw );

  my %by_name;

  for my $record ( map { values %$_ } values %$note ) {

    $by_name{ $_ } = $record for @{ $record->{ name } || [] };

  }

  return \%by_name;

} ## end sub note_by_name

#-------------------------------------------------------------------------------

sub mode_of {

  my ( $path ) = @_;

  return sprintf '%04o', ( stat $path )[2] & 07777;

}

#-------------------------------------------------------------------------------
# Whether an unprivileged chown of a file to its own owner and group clears
# setuid and setgid on this filesystem. Where it does, a restore that ran
# chmod before chown would lose both bits, so the order is what the setuid
# subtest actually exercises; where it does not, that subtest proves only the
# recorded mode, and says so.

sub chown_clears_special_bits {

  my $dir   = tempdir( 'gitperms-probe-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
  my $probe = File::Spec->catfile( $dir, 'probe' );

  open my $fh, '>', $probe or die "create $probe: $!";
  close $fh;

  chmod 06755, $probe or die "chmod $probe: $!";

  my ( $uid, $gid ) = ( stat $probe )[ 4, 5 ];

  chown $uid, $gid, $probe or die "chown $probe: $!";

  return ( ( stat $probe )[2] & 06000 ) == 0;

}

#-------------------------------------------------------------------------------

subtest 'setuid and setgid survive a restore' => sub {

  # Issue #4. set_metadata_in_system runs chown before chmod, and the note
  # keeps mode & 07777, so the bits chown clears are put back afterwards.

  SKIP: {

    skip 'an unprivileged chown leaves setuid/setgid alone on this filesystem, '
      . 'so the chown-before-chmod order is NOT exercised; only the recorded mode is', 1
      if ! chown_clears_special_bits();

    pass 'chown clears setuid/setgid here, so restoring chmod before chown would lose them';

  }

  my $repo = new_repo();

  my $setuid = write_file( $repo, 'setuid', "#!/bin/sh\n" );
  my $setgid = write_file( $repo, 'setgid', "#!/bin/sh\n" );

  # git records both as 100755; the special bits are invisible to it, so
  # neither file is ever reported as modified and put on the ignore list.
  chmod 04755, $setuid or die "chmod: $!";
  chmod 02755, $setgid or die "chmod: $!";

  plan skip_all => 'setuid/setgid cannot be set on this filesystem'
    if mode_of( $setuid ) ne '4755' || mode_of( $setgid ) ne '2755';

  git_in( $repo, qw( config gitperms.restorePrivileged true ) );

  commit_all( $repo, 'initial' );

  my $result = run_script( $repo, ['--save'] );
  is $result->{ exit }, 0, '--save succeeded';

  my $by_name = note_by_name( $repo );

  is $by_name->{ setuid }{ chmod }, '4755', 'the note records the setuid bit';
  is $by_name->{ setgid }{ chmod }, '2755', 'the note records the setgid bit';

  # Files that lost their bits.
  chmod 0755, $setuid, $setgid;

  $result = run_script( $repo, ['--set'] );
  is $result->{ exit }, 0, '--set succeeded on files that lost the bits';

  is mode_of( $setuid ), '4755', 'setuid restored on a file that lost it';
  is mode_of( $setgid ), '2755', 'setgid restored on a file that lost it';

  # Files that still carry them: the chown in the restore clears them, so
  # they survive only because chmod comes after it.
  $result = run_script( $repo, ['--set'] );
  is $result->{ exit }, 0, '--set succeeded on files that carry the bits';

  is mode_of( $setuid ), '4755', 'setuid kept on a file that already had it';
  is mode_of( $setgid ), '2755', 'setgid kept on a file that already had it';

};

#-------------------------------------------------------------------------------

subtest 'a user-settable attribute flag round-trips through a note' => sub {

  # Issue #3: flags were reported stored and restored as 0. t/03-file-flags.t
  # covers get_file_flags and set_file_flags one call at a time; this drives
  # the whole path, --save into the note and --set back out of it.

  plan skip_all => 'ext2 attribute ioctls are Linux-only'
    if $^O ne 'linux';

  my $pkg = GitPerms::Test::Harness::load();

  my $get_file_flags = $pkg->can( 'get_file_flags' );
  my $set_file_flags = $pkg->can( 'set_file_flags' );

  my $repo = new_repo();

  git_in( $repo, qw( config gitperms.restorePrivileged true ) );

  my $flagged = write_file( $repo, 'flagged', "flagged\n" );
  my $plain   = write_file( $repo, 'plain',   "plain\n" );

  commit_all( $repo, 'initial' );

  my $before = $get_file_flags->( $flagged );

  plan skip_all => "FS_IOC_GETFLAGS is unsupported on the filesystem holding $repo->{ root } "
    . '(overlayfs and older tmpfs do not implement it); point TMPDIR at ext4 to run this'
    if ! defined $before;

  plan skip_all => "FS_IOC_SETFLAGS is unsupported on the filesystem holding $repo->{ root }"
    if ! $set_file_flags->( $flagged, $before | $NODUMP );

  is( ( $get_file_flags->( $flagged ) & $NODUMP ), $NODUMP, 'the file carries FS_NODUMP_FL before --save' );

  my $result = run_script( $repo, ['--save'] );
  is $result->{ exit }, 0, '--save succeeded';

  my $by_name = note_by_name( $repo );

  cmp_ok $by_name->{ flagged }{ extnd_attr }, '!=', 0, 'the note records a non-zero extnd_attr';

  is( ( $by_name->{ flagged }{ extnd_attr } & $NODUMP ), $NODUMP, 'the recorded extnd_attr carries FS_NODUMP_FL' );

  is( ( $by_name->{ plain }{ extnd_attr } & $NODUMP ), 0, 'a file without the flag is recorded without it' );

  # Clear it on disk, as the restore's own snapshot would be written.
  $set_file_flags->( $flagged, $before & ~$pkg->FS_READONLY_FLAGS & 0xffffffff )
    or die "clearing FS_NODUMP_FL failed: $!";

  is( ( $get_file_flags->( $flagged ) & $NODUMP ), 0, 'the flag is cleared on disk' );

  $result = run_script( $repo, ['--set'] );
  is $result->{ exit }, 0, '--set succeeded';

  is( ( $get_file_flags->( $flagged ) & $NODUMP ), $NODUMP, '--set put FS_NODUMP_FL back' );
  is( ( $get_file_flags->( $plain ) & $NODUMP ),   0,       '...and did not put it on the other file' );

  # The same check through a tool that shares nothing with the script.
  SKIP: {

    my ( $out, undef, $status ) = eval { capture( 'lsattr', '-d', '--', $flagged ) };

    skip 'lsattr is not available', 1
      if ! defined $status || $status != 0;

    my ( $letters ) = $out =~ /\A(\S+)/;

    like $letters, qr/d/, 'lsattr reports the no-dump flag after --set';

  }
};

done_testing();
