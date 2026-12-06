#!/usr/bin/env perl

# --set against a note gitperms cannot use: an old YAML note (the format
# changed with no migration), the result of a line-based notes merge, or
# valid JSON in the wrong shape. Each must stop the whole --set with a
# message naming the commit -- never a raw decoder error, never a partial
# restore, and never a silent skip.

## no critic qw( ValuesAndExpressions::ProhibitLeadingZeros Lax::ProhibitLeadingZeros::ExceptChmod )

use strict;
use warnings;

use lib 't/lib';

use Test::More;

use GitPerms::Test::Repo qw( git_available new_repo git_in write_file commit_all run_script );

plan skip_all => 'git is not available'
  if ! git_available();

# What `git notes merge -s cat_sort_uniq` makes of two pretty-printed JSON
# notes: the lines of both, sorted and de-duplicated into one blob.
my $LINE_MERGED = join "\n", sort( '{', '}', '   "a" : {', '   },', '   "b" : {', '   }' ), q{};

my @BAD_NOTES = (
  [ 'an old YAML note'                  => "---\nabc:\n  123:\n    mode: 33188\n" ],
  [ 'a line-merged JSON note'           => $LINE_MERGED ],
  [ 'a JSON array'                      => "[]\n" ],
  [ 'a JSON object of scalars'          => qq({"abc":1}\n) ],
  [ 'a record whose name is not a list' => qq({"abc":{"1":{"name":"x"}}}\n) ],
);

#-------------------------------------------------------------------------------

sub mode_of {

  my ( $path ) = @_;

  return sprintf '%04o', ( stat $path )[2] & 07777;

}

#-------------------------------------------------------------------------------

for my $case ( @BAD_NOTES ) {

  my ( $label, $note ) = @$case;

  subtest $label => sub {

    my $repo = new_repo();

    my $file = write_file( $repo, 'secret', "secret\n" );
    chmod 0600, $file;

    commit_all( $repo, 'initial' );

    is run_script( $repo, ['--save'] )->{ exit }, 0, 'a valid note was saved first';

    my ( $commit ) = git_in( $repo, 'rev-parse', 'HEAD' );
    chomp $commit;

    my ( undef, $add_err, $add_status ) = git_in( $repo, qw( notes --ref gitperms add --force -m ), $note, 'HEAD' );

    is $add_status, 0, 'the bad note replaced it'
      or diag $add_err;

    # A mode --set would put back if it read the note at all.
    chmod 0644, $file;

    my $result = run_script( $repo, ['--set'] );

    isnt $result->{ exit }, 0, '--set exits non-zero';

    like $result->{ stderr }, qr/\Q$commit\E/, 'the message names the commit';

    like $result->{ stderr }, qr/not valid gitperms JSON/, 'the message says what is wrong';

    unlike $result->{ stderr }, qr/ at \S+ line \d+/, 'no raw perl or decoder trace';

    unlike $result->{ stdout }, qr/Done setting/, 'it does not claim to have set anything';

    is mode_of( $file ), '0644', 'no file was changed';

  };
} ## end for my $case ( @BAD_NOTES)

done_testing();
