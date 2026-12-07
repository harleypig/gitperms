#!/usr/bin/env perl

# Privileged restore is opt-in (#46). By default --set restores only the
# ordinary permission bits and the times; setuid, setgid and sticky bits,
# ownership and attribute flags need gitperms.restorePrivileged in the local
# git config, which a fetch never writes. --save records everything either
# way. Everything here runs unprivileged.

## no critic qw( ValuesAndExpressions::ProhibitLeadingZeros Lax::ProhibitLeadingZeros::ExceptChmod )

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Spec ();
use JSON::PP   ();

use GitPerms::Test::Harness ();
use GitPerms::Test::Repo    qw( git_available git_in new_repo write_file commit_all run_script note_for_head );

plan skip_all => 'git is not available'
  if ! git_available();

my $KEY = 'gitperms.restorePrivileged';

# FS_NODUMP_FL from linux/fs.h, settable by a file's owner.
my $NODUMP = 0x00000040;

#-------------------------------------------------------------------------------

sub mode_of {

  my ( $path ) = @_;

  return sprintf '%04o', ( lstat $path )[2] & 07777;

}

#-------------------------------------------------------------------------------
# A repository whose note records a setuid file and a sticky directory, both
# then stripped of the bits on disk.

sub special_bits_repo {

  my $repo = new_repo();

  my $setuid = write_file( $repo, 'tool', "#!/bin/sh\n" );
  my $sticky = File::Spec->catdir( $repo->{ root }, 'drop' );

  write_file( $repo, 'drop/keep', "keep\n" );

  chmod 04755, $setuid or die "chmod: $!";
  chmod 01777, $sticky or die "chmod: $!";

  return if mode_of( $setuid ) ne '4755' || mode_of( $sticky ) ne '1777';

  commit_all( $repo, 'initial' );

  my $saved = run_script( $repo, ['--save'] );

  die "--save failed: $saved->{ stderr }" if $saved->{ exit };

  chmod 0755, $setuid, $sticky;

  return ( $repo, $setuid, $sticky );

} ## end sub special_bits_repo

#-------------------------------------------------------------------------------

subtest 'without the setting, a note cannot add special bits' => sub {

  my ( $repo, $setuid, $sticky ) = special_bits_repo()
    or plan skip_all => 'setuid or sticky bits cannot be set on this filesystem';

  like note_for_head( $repo ), qr/"chmod" : "4755"/, '--save still records the setuid bit';

  my $result = run_script( $repo, ['--set'] );

  is $result->{ exit }, 0, '--set exits 0';

  is mode_of( $setuid ), '0755', 'the setuid file gets its ordinary bits only';
  is mode_of( $sticky ), '0777', 'the sticky directory gets its ordinary bits only';

  like $result->{ stderr }, qr/records setuid, setgid or sticky bits, which were not applied/, 'the run says what it left out';

  like $result->{ stderr }, qr/git config --local \Q$KEY\E true/, '...and names the setting';

  my @said = $result->{ stderr } =~ /not applied/g;

  is scalar @said, 1, '...once';

  my $quiet = run_script( $repo, [ '--set', '--quiet' ] );

  is $quiet->{ stderr }, q{}, '--quiet says nothing';

};

#-------------------------------------------------------------------------------

subtest 'without the setting, a note cannot remove special bits either' => sub {

  my $repo = new_repo();

  my $file = write_file( $repo, 'tool', "#!/bin/sh\n" );

  chmod 0755, $file or die "chmod: $!";

  commit_all( $repo, 'initial' );

  run_script( $repo, ['--save'] );

  # The bits arrive after the note was saved: the note says 0755.
  chmod 02750, $file or die "chmod: $!";

  plan skip_all => 'setgid cannot be set on this filesystem'
    if mode_of( $file ) ne '2750';

  my $result = run_script( $repo, ['--set'] );

  is $result->{ exit }, 0, '--set exits 0';

  is mode_of( $file ), '2755', 'the file keeps its setgid bit and takes the low nine from the note';

  unlike $result->{ stderr }, qr/not applied/, 'nothing is reported withheld';

  run_script( $repo, [ '--save', '--force' ] );

  like note_for_head( $repo ), qr/"chmod" : "2755"/, 'the next --save records the bit the file kept';

};

#-------------------------------------------------------------------------------

subtest 'with the setting, special bits are restored' => sub {

  my ( $repo, $setuid, $sticky ) = special_bits_repo()
    or plan skip_all => 'setuid or sticky bits cannot be set on this filesystem';

  git_in( $repo, 'config', $KEY, 'true' );

  my $result = run_script( $repo, ['--set'] );

  is $result->{ exit }, 0, '--set exits 0';

  is mode_of( $setuid ), '4755', 'the setuid bit is restored';
  is mode_of( $sticky ), '1777', 'the sticky bit is restored';

  unlike $result->{ stderr }, qr/not applied/, 'nothing is reported withheld';

};

#-------------------------------------------------------------------------------

subtest "the setting is read only from the repository's own config, as a boolean" => sub {

  for my $case (
    [ 'false, locally', [ [ 'config', $KEY, 'false' ] ], '0755' ],
    [ 'yes, locally',   [ [ 'config', $KEY, 'yes' ] ],   '4755' ],
    [ 'not a boolean',  [ [ 'config', $KEY, 'maybe' ] ], '0755' ],
    [ 'true, globally', [ [ 'config', '--global', $KEY, 'true' ] ], '0755' ],
    [ 'true, per worktree',
      [ [ 'config', 'extensions.worktreeConfig', 'true' ], [ 'config', '--worktree', $KEY, 'true' ] ], '4755'
    ],
    [ 'true, in a file the local config includes', [ [ 'config', 'include.path', 'included.cfg' ] ], '0755' ],
  ) {

    my ( $label, $configs, $want ) = @$case;

    my ( $repo, $setuid ) = special_bits_repo()
      or plan skip_all => 'setuid bits cannot be set on this filesystem';

    # include.path is relative to the config file that names it.
    if ( $label =~ /includes/ ) {

      open my $fh, '>', File::Spec->catfile( $repo->{ root }, '.git', 'included.cfg' ) or die "write: $!";
      print { $fh } "[gitperms]\n\trestorePrivileged = true\n";
      close $fh;

    }

    git_in( $repo, @$_ ) for @$configs;

    my $result = run_script( $repo, [ '--set', '--quiet' ] );

    is $result->{ exit }, 0, "$label: --set exits 0";

    is mode_of( $setuid ), $want, "$label: the mode is $want";

    like $result->{ stderr }, qr/Ignoring \Q$KEY\E/, "$label: the bad value is reported, even under --quiet"
      if $label eq 'not a boolean';

    if ( $label eq 'true, globally' ) {

      my $noisy = run_script( $repo, ['--set'] );

      like $noisy->{ stderr }, qr/Ignoring \Q$KEY\E outside this repository's own config/,
        "$label: without --quiet, the run says it was ignored";

    }

  } ## end for my $case ( [ 'false, locally'...])
};

#-------------------------------------------------------------------------------

subtest 'ownership and flags are withheld without the setting' => sub {

  my $repo = new_repo();

  my $file = write_file( $repo, 'file', "file\n" );

  chmod 0640, $file;

  commit_all( $repo, 'initial' );

  run_script( $repo, ['--save'] );

  my $note = JSON::PP->new->utf8->decode( note_for_head( $repo ) );

  my ( $record ) = map { values %$_ } values %$note;

  my ( $uid, $gid ) = ( lstat $file )[ 4, 5 ];

  # Another owner, and a flag the owner could set.
  $record->{ uid }        = $uid + 1;
  $record->{ extnd_attr } = $NODUMP;

  git_in( $repo, qw( notes --ref gitperms add --force -m ), JSON::PP->new->encode( $note ), 'HEAD' );

  chmod 0600, $file;

  my $pkg   = GitPerms::Test::Harness::load();
  my $flags = $pkg->can( 'get_file_flags' )->( $file );

  my $result = run_script( $repo, ['--set'] );

  is $result->{ exit }, 0, '--set exits 0';

  is mode_of( $file ), '0640', 'the ordinary mode is restored';

  like $result->{ stderr }, qr/records attribute flags and ownership, which were not applied/, 'the run names both';

  unlike $result->{ stderr }, qr/^chown|^chattr/m, 'neither chown nor chattr was attempted';

  is( ( lstat $file )[4], $uid, 'the owner is unchanged' );

  SKIP: {

    skip 'attribute flags are unsupported on this filesystem', 1
      if ! defined $flags;

    is $pkg->can( 'get_file_flags' )->( $file ), $flags, 'the flags are unchanged';

  }
};

#-------------------------------------------------------------------------------

subtest 'a note with nothing privileged in it says nothing about the setting' => sub {

  my $repo = new_repo();

  my $file = write_file( $repo, 'file', "file\n" );

  chmod 0640, $file;

  commit_all( $repo, 'initial' );

  run_script( $repo, ['--save'] );

  chmod 0600, $file;

  my $result = run_script( $repo, ['--set'] );

  is mode_of( $file ), '0640', 'the mode is restored';

  unlike $result->{ stderr }, qr/\Q$KEY\E/, 'the setting is not mentioned';

};

done_testing();
