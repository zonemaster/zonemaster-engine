use v5.14.2;
use strict;
use warnings;
use utf8;
use Test::More;
require Test::NoWarnings;

use File::Basename qw( dirname );
use JSON::PP;

use Zonemaster::Engine;
use Zonemaster::Engine::Logger::Entry;
use Zonemaster::Engine::Profile;
use Zonemaster::Engine::Test;

chdir dirname( dirname( __FILE__ ) ) or BAIL_OUT( "chdir: $!" );

my $PRESET_DIR = 'share/profiles';

my $PROFILE_NAME_RE = qr/^(?:[a-z0-9]|[a-z0-9][a-z0-9_-]{0,30}[a-z0-9])$/;

my %implemented_test_cases;
for my $module ( Zonemaster::Engine::Test->modules ) {
    my $metadata = "Zonemaster::Engine::Test::$module"->metadata;
    $implemented_test_cases{$_} = 1 for keys %{$metadata};
}

my $default_levels = Zonemaster::Engine::Profile->default->get( 'test_levels' );

my %known_levels = Zonemaster::Engine::Logger::Entry->levels;

opendir my $dh, $PRESET_DIR or BAIL_OUT( "$PRESET_DIR: $!" );
my @files = sort grep { !/^\./ } readdir $dh;
closedir $dh;

ok @files > 0, "$PRESET_DIR contains preset profiles";

for my $file ( @files ) {
    subtest $file => sub {
        my $path = "$PRESET_DIR/$file";

        ok -f $path, 'is a regular file';

        like $file, qr/\.json$/, 'has the .json extension'
          or return;

        ( my $name = $file ) =~ s/\.json$//;
        like $name, $PROFILE_NAME_RE, "'$name' is a valid profile name";

        my $json = do {
            open my $fh, '<:raw', $path or die "$path: $!";
            local $/;
            <$fh>;
        };

        my $data = eval { decode_json( $json ) };
        is ref $data, 'HASH', 'is a JSON object'
          or diag $@;

        my $profile = eval { Zonemaster::Engine::Profile->from_json( $json ) };
        ok defined $profile, 'is a valid profile'
          or return diag $@;

        if ( exists $data->{test_cases} ) {
            my $test_cases = $data->{test_cases};

            is ref $test_cases, 'ARRAY', 'test_cases is an array'
              or return;
            ok @{$test_cases} > 0, 'test_cases is not empty';

            my @unknown = grep { !$implemented_test_cases{$_} } @{$test_cases};
            is_deeply \@unknown, [], 'test_cases only lists implemented test cases';

            my %count;
            my @duplicates = grep { $count{$_}++ == 1 } @{$test_cases};
            is_deeply \@duplicates, [], 'test_cases has no duplicates';
        }

        if ( exists $data->{test_levels} ) {
            my ( @unknown_tags, @unknown_levels );
            for my $module ( sort keys %{ $data->{test_levels} } ) {
                for my $tag ( sort keys %{ $data->{test_levels}{$module} } ) {
                    my $level = $data->{test_levels}{$module}{$tag};

                    push @unknown_tags, "$module/$tag"
                      if !exists $default_levels->{ uc $module }{$tag};
                    push @unknown_levels, "$module/$tag: $level"
                      if !exists $known_levels{ uc $level };
                }
            }
            is_deeply \@unknown_tags,   [], 'test_levels only sets levels of known message tags';
            is_deeply \@unknown_levels, [], 'test_levels only uses known levels';
        }

        my $merged = Zonemaster::Engine::Profile->default;
        $merged->merge( $profile );

        if ( exists $data->{test_cases} ) {
            is_deeply [ sort @{ $merged->get( 'test_cases' ) } ],
              [ sort @{ $data->{test_cases} } ],
              'test_cases replaces the default list when merged into the default profile';
        }
    };
}

Test::NoWarnings::had_no_warnings();
done_testing;
