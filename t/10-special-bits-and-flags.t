#!/usr/bin/env perl

# A restore behaviour reported broken in 2013 that is right today, pinned
# end to end through --save and --set so it stays that way:
#
#   #4 - setuid and setgid bits come back from a note

## no critic qw( ValuesAndExpressions::ProhibitLeadingZeros Lax::ProhibitLeadingZeros::ExceptChmod )

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Spec ();
use File::Temp qw( tempdir );
use JSON::PP   ();

use GitPerms::Test::Repo qw( git_available new_repo write_file commit_all run_script note_for_head );

plan skip_all => 'git is not available'
  if ! git_available();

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

done_testing();
