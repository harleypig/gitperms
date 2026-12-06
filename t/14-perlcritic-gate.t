#!/usr/bin/env perl

# t/perlcritic.sh, the differential perlcritic gate, run against a stand-in
# for perlcritic. PERLCRITIC names the stand-in, so nothing here needs
# Perl::Critic installed or docker; what is under test is how the gate reads
# the tool, not the tool.

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Spec ();
use File::Temp qw( tempdir );

use GitPerms::Test::Harness ();
use GitPerms::Test::Repo    qw( capture_in );

my $root = ( File::Spec->splitpath( GitPerms::Test::Harness::script_path() ) )[1];

my $gate = File::Spec->catfile( $root, 't', 'perlcritic.sh' );

my $baseline = File::Spec->catfile( $root, 't', 'perlcritic.baseline' );

#-------------------------------------------------------------------------------
# The baseline's entries, as the gate compares them.

sub baseline_entries {

  open my $fh, '<', $baseline or die "open $baseline: $!";

  my @entries = grep { !/\A#/ && /\S/ } <$fh>;

  close $fh or die "close $baseline: $!";

  return join q{}, @entries;

}

#-------------------------------------------------------------------------------
# Writes an executable shell script into $dir and returns its path.

sub write_script {

  my ( $dir, $name, $body ) = @_;

  my $path = File::Spec->catfile( $dir, $name );

  open my $fh, '>', $path or die "create $path: $!";
  print { $fh } "#!/bin/sh\n$body";
  close $fh or die "close $path: $!";

  chmod oct 755, $path or die "chmod $path: $!";

  return $path;

}

#-------------------------------------------------------------------------------
# A stand-in perlcritic that prints $stdout, prints $stderr to stderr, and
# exits $exit. Returns its path.

sub fake_perlcritic {

  my ( $dir, %opt ) = @_;

  my $out = File::Spec->catfile( $dir, 'stdout' );
  my $err = File::Spec->catfile( $dir, 'stderr' );

  for ( [ $out, $opt{ stdout } ], [ $err, $opt{ stderr } ] ) {

    my ( $path, $text ) = @$_;

    open my $fh, '>', $path or die "create $path: $!";
    print { $fh } defined $text ? $text : q{};
    close $fh or die "close $path: $!";

  }

  return write_script( $dir, 'perlcritic', "cat '$out'\ncat '$err' >&2\nexit $opt{ exit }\n" );

}

#-------------------------------------------------------------------------------
# Runs the gate with $tool as PERLCRITIC. Returns ( $out, $err, $exit ).

sub run_gate {

  my ( $tool, %env ) = @_;

  my ( $out, $err, $status ) = capture_in( $root, { PERLCRITIC => $tool, %env }, '/bin/sh', $gate );

  return ( $out, $err, $status >> 8 );

}

#-------------------------------------------------------------------------------

subtest 'a violation set matching the baseline passes' => sub {

  my $dir = tempdir( CLEANUP => 1 );

  my $tool = fake_perlcritic( $dir, stdout => baseline_entries(), exit => 2 );

  my ( $out, $err, $exit ) = run_gate( $tool );

  is $exit, 0, 'the gate exits 0'
    or diag "$out$err";

  like $out, qr/none new/, 'and reports nothing new';

};

subtest 'a mismatch is diffed through files under TMPDIR, then removed' => sub {

  my $dir = tempdir( CLEANUP => 1 );
  my $tmp = tempdir( CLEANUP => 1 );
  my $bin = tempdir( CLEANUP => 1 );

  my $tool = fake_perlcritic( $dir, stdout => baseline_entries() . "handle_metadata Some::New::Policy\n", exit => 2 );

  # A diff that records the paths it was handed, then runs the real one.
  my $log = File::Spec->catfile( $dir, 'diff-args' );

  write_script( $bin, 'diff', qq{printf '%s\\n' "\$@" >> '$log'\nPATH='$ENV{ PATH }' exec diff "\$@"\n} );

  my ( $out, $err, $exit ) = run_gate( $tool, TMPDIR => $tmp, PATH => "$bin:$ENV{ PATH }" );

  is $exit, 1, 'the gate fails'
    or diag "$out$err";

  like $err, qr/^\+handle_metadata Some::New::Policy$/m, 'and shows the new violation';

  open my $fh, '<', $log or die "open $log: $!";
  my @files = grep { m{\A/} } map { chomp; $_ } <$fh>;
  close $fh or die "close $log: $!";

  is scalar @files, 2, 'diff was given two files';

  for my $file ( @files ) {
    like $file, qr/\A\Q$tmp\E\//, "$file is under TMPDIR";
    ok !-e $file, '...and is gone afterwards';
  }

  opendir my $dh, $tmp or die "opendir $tmp: $!";
  my @left = grep { !/\A\.\.?\z/ } readdir $dh;
  closedir $dh;

  is_deeply \@left, [], 'TMPDIR is left as it was found';

};

done_testing();
