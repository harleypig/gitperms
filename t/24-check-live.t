#!/usr/bin/env perl

# .github/rulesets/check-live.sh, the comparison of the ruleset records with
# the live rulesets, run against a stand-in for gh that answers from files.
# Nothing here reaches the network or reads a token. The script compares
# the records in its own directory, so it is copied beside records written for
# the test: the repository's own records change whenever the policy they hold
# does.

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use File::Copy ();
use File::Path qw( mkpath );
use File::Spec ();
use File::Temp qw( tempdir );
use JSON::PP   ();

use GitPerms::Test::Harness ();
use GitPerms::Test::Repo    qw( capture capture_in );

plan skip_all => 'jq is not available'
  if ( capture( qw( jq --version ) ) )[2] != 0;

my $root = ( File::Spec->splitpath( GitPerms::Test::Harness::script_path() ) )[1];

my $check_live = File::Spec->catfile( $root, qw( .github rulesets check-live.sh ) );

# Answers only the two requests check-live.sh makes. A ruleset with no file
# fails as gh does on an HTTP error: the body on stdout, a message on stderr,
# exit 1. Any other call exits 99, so a changed request cannot pass unseen.
my $GH = <<'SH';
#!/bin/sh

fail() {
  echo '{"message":"Not Found","status":"404"}'
  echo 'gh: Not Found (HTTP 404)' >&2
  exit 1
}

case "$*" in
  'api --paginate repos/o/r/rulesets?includes_parents=false&per_page=100 --jq .[].id')
    [ -f "$GH_ANSWERS/list" ] || fail
    exec jq '.[].id' "$GH_ANSWERS/list"
    ;;

  'api repos/o/r/rulesets/'*)
    [ -f "$GH_ANSWERS/${2##*/}" ] || fail
    exec cat "$GH_ANSWERS/${2##*/}"
    ;;
esac

echo "unexpected call: gh $*" >&2
exit 99
SH

#-------------------------------------------------------------------------------

sub spew {

  my ( $path, $content ) = @_;

  open my $fh, '>', $path or die "create $path: $!";
  print { $fh } $content;
  close $fh or die "close $path: $!";

  return;

}

#-------------------------------------------------------------------------------
# A ruleset as a record holds it, with %change laid over the top level.

sub ruleset {

  my ( %change ) = @_;

  return {
    name          => 'Protect Master Branch',
    target        => 'branch',
    enforcement   => 'active',
    bypass_actors => [],
    conditions    => { ref_name => { include => ['refs/heads/master'], exclude => [] } },
    rules         => [
      { type => 'deletion' },
      { type       => 'required_status_checks',
        parameters => { required_status_checks => [ { context => 'tier1' }, { context => 'lint' } ] }
      },
    ],
    %change,
  };

} ## end sub ruleset

#-------------------------------------------------------------------------------
# Runs check-live.sh with the rulesets of @$records as its records and those
# of @$live as the live ones, numbered from 1. Options: no_list makes the
# list request fail; unread is the number of a listed ruleset that cannot be
# read.
# Returns ( $stdout, $stderr, $exit ).

sub check_live {

  my ( $records, $live, %opt ) = @_;

  my $base = tempdir( 'gitperms-XXXXXX', TMPDIR => 1, CLEANUP => 1 );

  my %dir = map { $_ => File::Spec->catdir( $base, $_ ) } qw( records answers bin tmp home );

  mkpath( [ values %dir ] );

  my $json = JSON::PP->new->canonical;

  my $script = File::Spec->catfile( $dir{ records }, 'check-live.sh' );

  File::Copy::copy( $check_live, $script ) or die "copy $check_live: $!";

  my $n = 0;

  spew( File::Spec->catfile( $dir{ records }, ++$n . '.json' ), $json->encode( $_ ) ) for @$records;

  my @listed;

  for my $ruleset ( @$live ) {

    push @listed, { id => @listed + 1 };

    next if ( $opt{ unread } || 0 ) == @listed;

    spew( File::Spec->catfile( $dir{ answers }, scalar @listed ), $json->encode( $ruleset ) );

  }

  spew( File::Spec->catfile( $dir{ answers }, 'list' ), $json->encode( \@listed ) )
    if ! $opt{ no_list };

  my $gh = File::Spec->catfile( $dir{ bin }, 'gh' );

  spew( $gh, $GH );
  chmod oct 755, $gh or die "chmod $gh: $!";

  my %env = (
    PATH         => "$dir{ bin }:$ENV{ PATH }",
    HOME         => $dir{ home },
    TMPDIR       => $dir{ tmp },
    GH_ANSWERS   => $dir{ answers },
    GH_TOKEN     => undef,
    GITHUB_TOKEN => undef,
  );

  my ( $out, $err, $status ) = capture_in( $base, \%env, '/bin/sh', $script, 'o/r' );

  opendir my $dh, $dir{ tmp } or die "opendir $dir{ tmp }: $!";
  my @left = grep { ! /\A[.][.]?\z/ } readdir $dh;
  closedir $dh;

  is_deeply \@left, [], 'nothing is left in TMPDIR';

  return ( $out, $err, $status >> 8 );

} ## end sub check_live

#-------------------------------------------------------------------------------

my $tags = ruleset( name => 'Protect Release Tags', target => 'tag', rules => [ { type => 'deletion' } ] );

subtest 'records that match the live rulesets' => sub {

  # Live in the other order, so each record has to be paired by name.
  my ( $out, $err, $exit ) = check_live( [ ruleset(), $tags ], [ $tags, ruleset() ] );

  is $exit, 0, 'exits 0'
    or diag "$out$err";

  like $out, qr/^\Q$_\E: matches the live ruleset$/m, "$_ is reported as matching" for qw( 1.json 2.json );

  unlike $out, qr/::error::/, 'and no error is reported';

};

subtest 'fields at their default count as missing, on both sides' => sub {

  my %checks = ( required_status_checks => [ { context => 'lint' }, { context => 'tier1' } ] );

  # What the API adds: a description of the ruleset, and rule parameters at
  # false, null, 0 and empty. What it leaves out: the empty exclude list.
  my $live = ruleset(
    id         => 1,
    created_at => '2026-01-01T00:00:00Z',
    _links     => { self     => { href    => 'https://example.invalid' } },
    conditions => { ref_name => { include => ['refs/heads/master'] } },
    rules      => [
      { type       => 'required_status_checks',
        parameters => {
          %checks,
          do_not_enforce_on_create => JSON::PP::false,
          reviewers                => [],
          extra                    => {},
          count                    => 0,
          note                     => q{},
          by                       => undef
        }
      },
      { type => 'deletion' },
    ],
  );

  my ( $out, $err, $exit ) = check_live( [ ruleset() ], [$live] );

  is $exit, 0, 'defaults the API adds or omits are not a difference'
    or diag "$out$err";

  my $record = ruleset( rules => [ { type => 'deletion', parameters => { strict => JSON::PP::false } } ] );

  ( $out, $err, $exit ) = check_live( [$record], [ ruleset( rules => [ { type => 'deletion' } ] ) ] );

  is $exit, 0, 'a default that only the record states is not a difference either'
    or diag "$out$err";

};

subtest 'a live ruleset that differs from its record' => sub {

  my ( $out, $err, $exit ) = check_live( [ ruleset(), $tags ], [ ruleset( enforcement => 'disabled' ), $tags ] );

  is $exit, 1, 'exits 1'
    or diag "$out$err";

  like $out, qr/^-\s+"enforcement": "active"/m,                                              'the diff shows what the record says';
  like $out, qr/^[+]\s+"enforcement": "disabled"/m,                                          'and what is live';
  like $out, qr/^::error::1[.]json differs from the live ruleset "Protect Master Branch"$/m, 'the error names the record';
  like $out, qr/^2[.]json: matches the live ruleset$/m, 'and the other record is still compared';

  my $switched_on = ruleset( rules => [ { type => 'deletion', parameters => { do_not_enforce_on_create => JSON::PP::true } } ] );

  ( $out, $err, $exit ) = check_live( [ ruleset( rules => [ { type => 'deletion' } ] ) ], [$switched_on] );

  is $exit, 1, 'a flag that is on live but missing from the record is a difference'
    or diag "$out$err";

};

subtest 'a record or a live ruleset with no counterpart' => sub {

  my ( $out, $err, $exit ) = check_live( [ ruleset() ], [$tags] );

  is $exit, 1, 'exits 1'
    or diag "$out$err";

  like $out, qr/^::error::1[.]json: no live ruleset is named "Protect Master Branch"$/m, 'the record with no live ruleset is named';
  like $out, qr/^::error::live ruleset "Protect Release Tags" has no record/m, 'and so is the live ruleset with no record';

};

subtest 'bypass_actors, which only an administrator can read' => sub {

  my $record = ruleset( bypass_actors => [ { actor_type => 'RepositoryRole', actor_id => 5 } ] );

  my ( $out, $err, $exit ) = check_live( [$record], [ ruleset() ] );

  is $exit, 1, 'is compared when the live ruleset shows it'
    or diag "$out$err";

  my $hidden = ruleset();
  delete $hidden->{ bypass_actors };

  ( $out, $err, $exit ) = check_live( [$record], [$hidden] );

  is $exit, 0, 'and is no difference when it does not'
    or diag "$out$err";

  like $out, qr/^::notice::1[.]json: bypass_actors not compared/m, 'but the script says it was not compared';

};

subtest 'rulesets that cannot be read' => sub {

  my ( $out, $err, $exit ) = check_live( [ ruleset() ], [ ruleset() ], no_list => 1 );

  is $exit, 2, 'a list that cannot be read exits 2'
    or diag "$out$err";

  like $out, qr/^::error::could not list the rulesets of o\/r$/m, 'and says so';

  ( $out, $err, $exit ) = check_live( [ ruleset(), $tags ], [ ruleset(), $tags ], unread => 2 );

  is $exit, 2, 'one ruleset that cannot be read exits 2'
    or diag "$out$err";

  like $out,   qr/^::error::could not read ruleset 2$/m, 'naming it';
  unlike $out, qr/matches the live ruleset/,             'and the ones that could be read are not reported as matching';

  ( $out, $err, $exit ) = check_live( [], [ ruleset() ] );

  is $exit, 2, 'a directory with no records exits 2'
    or diag "$out$err";

};

done_testing();
