package Zonemaster::Engine::TestMethodsV2;

use v5.26.0;
use warnings;

use version; our $VERSION = version->declare( "v1.0.0" );

use List::MoreUtils qw[uniq];
use Memoize;
use Net::IP::XS;
use Zonemaster::Engine::DNSName::Functions    qw( name );
use Zonemaster::Engine::Nameserver::Functions qw( ns );
use Zonemaster::Engine::Logger::Global        qw( global_logger );
use Zonemaster::Engine::NameserverSet;
use Zonemaster::Engine::Profile;
use Zonemaster::Engine::Recursor;

=head1 NAME

Zonemaster::Engine::TestMethodsV2 - Version 2 of Methods common to Test Specifications used in Test modules

=head1 SYNOPSIS

    my @results = Zonemaster::Engine::TestMethodsV2->get_parent_ns_ips($zone);

=head1 METHODS

For details on what these Methods implement, see the Test Specifications document
(https://doc.zonemaster.net/latest/specifications/tests/MethodsV2.html).

=over

=item get_parent_ns_names_and_ips($zone)

[External]

This Method obtains the name server names and IP addresses that serve the parent zone, i.e. the zone from which the Child Zone is delegated.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an empty arrayref if C<$zone> is the root zone or if an undelegated test is in progress. Else, returns an arrayref of L<Zonemaster::Engine::Nameserver> objects, or C<undef> if no parent zone was found.

The result of this Method is cached for performance reasons. This cache can be invalidated by calling C<clear_cache()> if necessary.

=back

=cut

sub get_parent_ns_names_and_ips {
    my ( $class, $zone ) = @_;

    my $is_undelegated = Zonemaster::Engine::Recursor->has_fake_addresses( $zone->name->string );

    if ( $zone->name->string eq "." or $is_undelegated ) {
        return [];
    }

    my %handled_servers;
    my @parent_ns;

    my %rrs_ns;
    my $type_soa = q{SOA};
    my $type_ns  = q{NS};

    my %remaining_servers = ( '.' => [ Zonemaster::Engine::Recursor->root_servers ] );

    my sub push_to_remaining_servers {
        my ( $ns, $zone_name ) = @_;

        unless ( exists $handled_servers{$zone_name}{"$ns"} ) {
            unless ( grep { $_ eq $ns } @{ $remaining_servers{$zone_name} } ) {
                push @{ $remaining_servers{$zone_name} }, $ns;
            }
        }
    }

    while ( my $zone_name = ( sort keys %remaining_servers )[0] ) {
      CUR_SERVERS:
        while ( my $ns = shift @{ $remaining_servers{$zone_name} } ) {
            my $addr = $ns->address->short;
            if ( exists $handled_servers{$zone_name}{"$ns"} ) {
                push @parent_ns, $ns if ( grep { $_->address->short eq $addr and $_ ne $ns } @parent_ns );
                next CUR_SERVERS;
            }
            $handled_servers{$zone_name}{"$ns"} = 1;

            if (   ( $ns->address->version == 4 and not Zonemaster::Engine::Profile->effective->get( q{net.ipv4} ) )
                or ( $ns->address->version == 6 and not Zonemaster::Engine::Profile->effective->get( q{net.ipv6} ) ) )
            {
                next CUR_SERVERS;
            }

            my $p_soa = $ns->query( $zone_name, $type_soa );

            unless ($p_soa
                and $p_soa->rcode eq 'NOERROR'
                and $p_soa->aa
                and scalar $p_soa->get_records_for_name( $type_soa, $zone_name, 'answer' ) == 1 )
            {
                next CUR_SERVERS;
            }

            my $p_ns = $ns->query( $zone_name, $type_ns );

            unless ($p_ns
                and $p_ns->rcode eq 'NOERROR'
                and $p_ns->aa
                and scalar $p_ns->get_records( $type_ns, 'answer' ) > 0
                and scalar $p_ns->get_records( $type_ns, 'answer' ) ==
                scalar $p_ns->get_records_for_name( $type_ns, $zone_name, 'answer' ) )
            {
                next CUR_SERVERS;
            }

            %rrs_ns =
              map { name( $_->nsdname )->string => [] } $p_ns->get_records_for_name( $type_ns, $zone_name, 'answer' );

            foreach my $rr ( $p_ns->get_records( 'A', 'additional' ), $p_ns->get_records( 'AAAA', 'additional' ) ) {
                if ( exists $rrs_ns{ name( $rr->owner )->string } ) {
                    push @{ $rrs_ns{ name( $rr->owner )->string } }, $rr->address;
                }
            }

            foreach my $ns_name ( keys %rrs_ns ) {
                unless ( scalar @{ $rrs_ns{$ns_name} } ) {
                    for my $qtype ( q{A}, q{AAAA} ) {
                        my $p = Zonemaster::Engine::Recursor->recurse( $ns_name, $qtype );

                        if ( $p and $p->rcode eq 'NOERROR' ) {
                            push @{ $rrs_ns{$ns_name} }, $_->address for $p->get_records_for_name( $qtype, $ns_name );
                        }
                    }
                }

                foreach my $ns_ip ( @{ $rrs_ns{$ns_name} } ) {
                    push_to_remaining_servers ns( $ns_name, $ns_ip ), $zone_name;
                }
            }

            my $intermediate_query_name = name( $zone_name );
            my $loop_zone_name          = $zone_name;
            my $loop_counter            = 0;

          LOOP:
            while () {
                $loop_counter += 1;
                if ( $loop_counter >= 1000 ) {
                    global_logger()->add(
                        LOOP_PROTECTION => {
                            caller                  => 'Zonemaster::Engine::TestMethodsV2->get_parent_ns_ips',
                            child_zone_name         => $zone->name,
                            name                    => $loop_zone_name,
                            intermediate_query_name => $intermediate_query_name,
                        }
                    );

                    return undef;
                }

                last if scalar @{ $intermediate_query_name->labels } >= scalar @{ $zone->name->labels };
                $intermediate_query_name =
                  name( @{ $zone->name->labels }
                      [ ( scalar @{ $zone->name->labels } - scalar @{ $intermediate_query_name->labels } ) - 1 ] . '.'
                      . $intermediate_query_name->string );

                $p_soa = $ns->query( $intermediate_query_name, $type_soa );

                unless ( $p_soa ) {
                    next CUR_SERVERS;
                }

                if (    $p_soa->rcode eq 'NOERROR'
                    and $p_soa->aa
                    and scalar $p_soa->get_records_for_name( $type_soa, $intermediate_query_name, 'answer' ) == 1 )
                {
                    if ( $intermediate_query_name->string eq $zone->name->string ) {
                        push @parent_ns, $ns;
                    }
                    else {
                        $p_ns = $ns->query( $intermediate_query_name, $type_ns );

                        unless ($p_ns
                            and $p_ns->rcode eq 'NOERROR'
                            and $p_ns->aa
                            and scalar $p_ns->get_records( $type_ns, 'answer' ) > 0
                            and scalar $p_ns->get_records( $type_ns, 'answer' ) ==
                            scalar $p_ns->get_records_for_name( $type_ns, $intermediate_query_name, 'answer' ) )
                        {
                            next CUR_SERVERS;
                        }

                        my %rrs_ns_bis = map { name( $_->nsdname )->string => [] }
                          $p_ns->get_records_for_name( $type_ns, $intermediate_query_name, 'answer' );

                        foreach
                          my $rr ( $p_ns->get_records( 'A', 'additional' ), $p_ns->get_records( 'AAAA', 'additional' ) )
                        {
                            if ( exists $rrs_ns_bis{ name( $rr->owner )->string } ) {
                                push @{ $rrs_ns_bis{ name( $rr->owner )->string } }, $rr->address;
                            }
                        }

                        foreach my $ns_name ( keys %rrs_ns_bis ) {
                            unless ( scalar @{ $rrs_ns_bis{$ns_name} } > 0 ) {
                                for my $qtype ( q{A}, q{AAAA} ) {
                                    my $p = Zonemaster::Engine::Recursor->recurse( $ns_name, $qtype );

                                    if ( $p and $p->rcode eq 'NOERROR' ) {
                                        push @{ $rrs_ns_bis{$ns_name} }, $_->address
                                          for $p->get_records_for_name( $qtype, $ns_name );
                                    }
                                }
                            }

                            foreach my $ns_ip ( @{ $rrs_ns_bis{$ns_name} } ) {
                                push_to_remaining_servers ns( $ns_name, $ns_ip ), $intermediate_query_name;
                            }
                        }

                        $loop_zone_name = $intermediate_query_name->string;
                        next LOOP;
                    } ## end else [ if ( $intermediate_query_name...)]
                } ## end if ( $p_soa->rcode eq ...)
                elsif ( $p_soa->is_redirect
                    and scalar $p_soa->get_records_for_name( $type_ns, $intermediate_query_name, 'authority' ) )
                {
                    if ( $intermediate_query_name->string eq $zone->name->string ) {
                        push @parent_ns, $ns;
                    }
                    else {
                        my %rrs_ns_bis = map { name( $_->nsdname )->string => [] }
                          $p_soa->get_records_for_name( $type_ns, $intermediate_query_name, 'authority' );

                        foreach my $rr ( $p_soa->get_records( 'A', 'additional' ),
                            $p_soa->get_records( 'AAAA', 'additional' ), )
                        {
                            if ( exists $rrs_ns_bis{ name( $rr->owner )->string } ) {
                                push @{ $rrs_ns_bis{ name( $rr->owner )->string } }, $rr->address;
                            }
                        }

                        foreach my $ns_name ( keys %rrs_ns_bis ) {
                            unless ( scalar @{ $rrs_ns_bis{$ns_name} } > 0 ) {
                                for my $qtype ( q{A}, q{AAAA} ) {
                                    my $p = Zonemaster::Engine::Recursor->recurse( $ns_name, $qtype );

                                    if ( $p and $p->rcode eq 'NOERROR' ) {
                                        push @{ $rrs_ns_bis{$ns_name} }, $_->address
                                          for $p->get_records_for_name( $qtype, $ns_name );
                                    }
                                }
                            }

                            foreach my $ns_ip ( @{ $rrs_ns_bis{$ns_name} } ) {
                                push_to_remaining_servers ns( $ns_name, $ns_ip ), $intermediate_query_name;
                            }
                        }
                    } ## end else [ if ( $intermediate_query_name...)]
                } ## end elsif ( $p_soa->is_redirect...)
                elsif ( ( $p_soa->rcode eq 'NOERROR' or $p_soa->rcode eq 'NXDOMAIN' ) and $p_soa->aa ) {
                    next LOOP if $intermediate_query_name->string ne $zone->name->string;
                }

                next CUR_SERVERS;
            } ## end LOOP: while ()
        } ## end CUR_SERVERS: while ( my $ns = shift @{...})

        delete $remaining_servers{$zone_name};
    } ## end while ( my $zone_name = (...))

    if ( scalar @parent_ns ) {
        return [ uniq sort @parent_ns ];
    }
    else {
        return undef;
    }
} ## end sub get_parent_ns_names_and_ips

# Memoize get_parent_ns_names_and_ips() because it is expensive and gets called a few
# times with identical parameters.

memoize(
    'get_parent_ns_names_and_ips',
    NORMALIZER => sub {
        my ( $class, $zone ) = @_;
        join "\034", ( $class, $zone->name );
    },
);

=over

=item get_parent_ns_ips($zone)

[External]

This Method obtains the name servers that serve the parent zone, i.e. the zone from which the Child Zone is delegated. If more than one name server share the same IP address, only one among them is kept.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an empty arrayref if C<$zone> is the root zone or if an undelegated test is in progress. Else, returns an arrayref of L<Zonemaster::Engine::Nameserver> objects, or C<undef> if no parent zone was found.

=back

=cut

sub get_parent_ns_ips {
    my ( $class, $zone ) = @_;

    # FIXME: We really should just be outputting name server IPs here, as the
    # specification says. Instead we output name server objects (but filtered
    # on unique IP addresses) because these objects are required to perform
    # queries.

    my $nameservers = $class->get_parent_ns_names_and_ips( $zone );

    return undef unless defined $nameservers;

    my %ns_by_ip = ();
    foreach my $ns ( @$nameservers ) {
        my $ip = $ns->address->short;
        $ns_by_ip{$ip} = $ns unless exists $ns_by_ip{$ip};
    }

    return [ sort values %ns_by_ip ];
} ## end sub get_parent_ns_ips

=over

=item _get_oob_ips($zone, $ns_names_ref)

[Internal]

This Method will obtain the IP addresses of the Out-Of-Bailiwick name servers for the given zone and a given set of name server names.

Takes a L<Zonemaster::Engine::Zone> object and an arrayref of L<Zonemaster::Engine::Nameserver> objects.

Returns an arrayref of L<Zonemaster::Engine::Nameserver> objects for each name server name that was successfully resolved to an IP address,
and L<Zonemaster::Engine::DNSName> objects for each name server name that could not be resolved to an IP address.

=back

=cut

sub _get_oob_ips {
    my ( $class, $zone, $ns_names_ref ) = @_;

    unless ( defined $ns_names_ref and scalar @{$ns_names_ref} ) {
        return [];
    }

    my $is_undelegated = Zonemaster::Engine::Recursor->has_fake_addresses( $zone->name->string );
    my @oob_ns;
    my $found_ip;

    for my $ns_name ( @{$ns_names_ref} ) {
        $found_ip = 0;

        unless ( $zone->name->is_in_bailiwick( $ns_name ) ) {
            if ( $is_undelegated
                and scalar Zonemaster::Engine::Recursor->get_fake_addresses( $zone->name->string, $ns_name->string ) )
            {
                for my $ip ( Zonemaster::Engine::Recursor->get_fake_addresses( $zone->name->string, $ns_name->string ) )
                {
                    push @oob_ns, ns( $ns_name->string, $ip );
                    $found_ip = 1;
                }
            }
            else {
                for my $qtype ( q{A}, q{AAAA} ) {
                    my $p = Zonemaster::Engine::Recursor->recurse( $ns_name, $qtype );

                    if ( $p and $p->rcode eq q{NOERROR} ) {
                        if ( $p->has_rrs_of_type_for_name( q{CNAME}, $ns_name, q{answer} ) ) {
                            my %cnames =
                              map { name( $_->owner ) => name( $_->cname ) } $p->get_records( q{CNAME}, q{answer} );
                            my $target = $ns_name;
                            $target = $cnames{$target} while $cnames{$target};

                            for my $rr ( $p->get_records_for_name( $qtype, $target ) ) {
                                push @oob_ns, ns( $ns_name, $rr->address );
                                $found_ip = 1;
                            }
                        }
                        # CNAME was followed in a new recursive query
                        elsif (
                            name( ( $p->question )[0]->owner ) ne $ns_name
                            and
                            grep { $_->tag eq 'CNAME_FOLLOWED_OUT_OF_ZONE' and grep /^$ns_name$/, values %{ $_->args } }
                            @{ global_logger()->entries }
                          )
                        {
                            my $cname_ns_name = name( ( $p->question )[0]->owner );
                            my $target        = $cname_ns_name;

                            if ( $p->has_rrs_of_type_for_name( q{CNAME}, $cname_ns_name, q{answer} ) ) {
                                my %cnames =
                                  map { name( $_->owner ) => name( $_->cname ) } $p->get_records( q{CNAME}, q{answer} );
                                $target = $cnames{$target} while $cnames{$target};
                            }

                            for my $rr ( $p->get_records_for_name( $qtype, $target ) ) {
                                push @oob_ns, ns( $ns_name, $rr->address );
                                $found_ip = 1;
                            }
                        } ## end elsif ( name( ( $p->question...)))
                        elsif ( $p->has_rrs_of_type_for_name( $qtype, $ns_name ) ) {
                            for my $rr ( $p->get_records_for_name( $qtype, $ns_name ) ) {
                                push @oob_ns, ns( $ns_name, $rr->address );
                                $found_ip = 1;
                            }
                        }
                    } ## end if ( $p and $p->rcode ...)
                } ## end for my $qtype ( q{A}, q{AAAA})
            } ## end else [ if ( $is_undelegated and...)]

            push @oob_ns, $ns_name unless $found_ip;
        } ## end unless ( $zone->name->is_in_bailiwick...)
    } ## end for my $ns_name ( @{$ns_names_ref...})

    return [ uniq sort @oob_ns ];
} ## end sub _get_oob_ips

=over

=item _get_delegation($zone)

[Internal]

This Method will obtain the name server names (from the NS records) and the IP addresses (from Glue records) from the delegation of the given zone from the parent zone.
Glue Records are address records for In-Bailiwick name server names, if any.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an arrayref of L<Zonemaster::Engine::Nameserver> objects, or C<undef> if no parent zone was found.

=back

=cut

sub _get_delegation {
    my ( $class, $zone ) = @_;

    # Takes the names from NS resource records from a packet ($p)’s section ($ns_section), plus the
    # address records from the additional section belonging to those NS names that are in-domain
    # with respect to the zone name, and returns the combined names and possibly IPs as a
    # Zonemaster::Engine::NameserverSet.
    my sub packet_ns_names_and_in_domain_ips {
        my ( $p, $ns_section ) = @_;

        # Set of NS names from $ns_section ('authority' or 'additional') section
        my %ns_names = map { lc name( $_->nsdname() ) => 1 } $p->get_records_for_name( 'NS', $zone, $ns_section );

        # List of A/AAAA records from additional section for NS names
        # that are in-domain wrt. the zone name
        my @additional =
          map {
            my $name = name( $_->owner() );

            # Filters out A and AAAA records with invalid IP addresses
            my $addr = Net::IP::XS->new( $_->address );
            ( defined $addr ) ? ns( $name, $addr ) : ()
          }
          grep {
            my $name = name( lc $_->owner() );
            exists $ns_names{$name}
              and $zone->name->is_in_bailiwick( $name )
              and ( $_->type eq 'A' or $_->type eq 'AAAA' )
          } $p->additional;

        return Zonemaster::Engine::NameserverSet->new( keys %ns_names, @additional );
    } ## end sub packet_ns_names_and_in_domain_ips

    my $is_undelegated = Zonemaster::Engine::Recursor->has_fake_addresses( $zone->name->string );
    my $result         = Zonemaster::Engine::NameserverSet->new();

    if ( $is_undelegated ) {
        for my $ns_name ( Zonemaster::Engine::Recursor->get_fake_names( $zone->name->string ) ) {
            my @ns_ips = Zonemaster::Engine::Recursor->get_fake_addresses( $zone->name->string, $ns_name );
            if ( $zone->name->is_in_bailiwick( name( $ns_name ) ) and scalar @ns_ips ) {
                $result->push( map { ns( $ns_name, $_ ) } @ns_ips );
            }
            else {
                $result->push( name( $ns_name ) );
            }
        }
    }
    elsif ( $zone->name->string eq '.' ) {
        return [ uniq sort Zonemaster::Engine::Recursor->root_servers() ];
    }
    else {
        my $parent_ref = $class->get_parent_ns_ips( $zone );

        return undef unless defined $parent_ref;

        for my $ns ( @{$parent_ref} ) {
            my $p = $ns->query( $zone->name, q{NS} );

            next unless $p and $p->rcode eq q{NOERROR};

            if ( $p->is_redirect ) {
                $result->push( packet_ns_names_and_in_domain_ips( $p, 'authority' )->items() );
            }
            elsif ( $p->aa and scalar $p->get_records_for_name( q{NS}, $zone->name->string, q{answer} ) ) {
                $result->push( packet_ns_names_and_in_domain_ips( $p, 'answer' )->items() );

                for my $ns_name ( grep { not $result->get_ips( $_ ) } $result->names() ) {
                    for my $qtype ( q{A}, q{AAAA} ) {
                        my $p = Zonemaster::Engine::Recursor->recurse( $ns_name, $qtype );

                        next unless $p and $p->rcode eq q{NOERROR};

                        # Follow possible CNAME chain starting from the QNAME in the answer packet.
                        # That QNAME might be different from $ns_name if, to follow the CNAME chain
                        # to the end, the recursor had to restart the query multiple times. This can
                        # happen if CNAME chains cross zones.
                        my %cnames =
                          map { lc name( $_->owner ) => lc name( $_->cname ) } $p->get_records( q{CNAME}, q{answer} );

                        my $target = name( ( $p->question )[0]->owner );
                        $target = $cnames{$target} while exists $cnames{$target};

                        $result->push( map { ns( $ns_name, $_->address ) }
                              $p->get_records_for_name( $qtype, $target ) );
                    }
                } ## end for my $ns_name ( grep ...)
            } ## end elsif ( $p->aa and scalar...)
        } ## end for my $ns ( @{$parent_ref...})
    } ## end else [ if ( $is_undelegated )]

    return [ $result->items() ];
} ## end sub _get_delegation

=over

=item get_del_ns_names_and_ips($zone)

[External]

This Method will obtain the name server names (from the NS records) and the IP addresses (from Glue Records) from the delegation of the given zone from the parent zone.
Glue Records, if any, are address records for name server names. Also obtain the IP addresses for the Out-Of-Bailiwick name server names, if any.
If the Glue Records include address records for Out-Of-Bailiwick name servers they will be included twice, unless identical.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an arrayref of L<Zonemaster::Engine::Nameserver> objects for each name server name that was successfully resolved to an IP address,
and L<Zonemaster::Engine::DNSName> objects for each name server name that could not be resolved to an IP address, or C<undef> if no parent zone was found.

=back

=cut

sub get_del_ns_names_and_ips {
    my ( $class, $zone ) = @_;

    my $ns_ref = $class->_get_delegation( $zone );

    return undef unless defined $ns_ref;

    my @ns_names = grep { $_->isa( 'Zonemaster::Engine::DNSName' ) and !$zone->name->is_in_bailiwick( $_ ) } @{$ns_ref};

    my $oob_ns_ref = $class->_get_oob_ips( $zone, \@ns_names );

    return [ Zonemaster::Engine::NameserverSet->new( @$ns_ref, @$oob_ns_ref )->items() ];
}

=over

=item get_del_ns_names($zone)

[External]

This Method will obtain the name server names of the given zone as defined in the delegation from parent zone.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an arrayref of strings, or C<undef> if no parent zone was found.

=back

=cut

sub get_del_ns_names {
    my ( $class, $zone ) = @_;

    my $ns_ref = $class->get_del_ns_names_and_ips( $zone );

    return undef unless defined $ns_ref;

    return [ uniq sort map { $_->isa( 'Zonemaster::Engine::Nameserver' ) ? $_->name : $_ } @{$ns_ref} ];
}

=over

=item get_del_ns_ips($zone)

[External]

This Method will obtain the IP addresses (from Glue Records) from the delegation of the given zone from the parent zone.
Glue Records are address records for In-Bailiwick name server names, if any. Also obtain the IP addresses for the Out-Of-Bailiwick name server names, if any.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an arrayref of L<Zonemaster::Engine::Nameserver> objects, or C<undef> if no parent zone was found.

=back

=cut

sub get_del_ns_ips {
    my ( $class, $zone ) = @_;

    # FIXME: We really should just be outputting name server IPs here, as the
    # specification says. Instead we output name server objects (but filtered
    # on unique IP addresses) because these objects are required to perform
    # queries.

    my $nameservers = $class->get_del_ns_names_and_ips( $zone );

    return undef unless defined $nameservers;

    my %ns_by_ip = ();
    foreach my $ns ( @$nameservers ) {
        next if !$ns->isa( 'Zonemaster::Engine::Nameserver' );
        my $ip = $ns->address->short;
        $ns_by_ip{$ip} = $ns unless exists $ns_by_ip{$ip};
    }

    return [ sort values %ns_by_ip ];
} ## end sub get_del_ns_ips

=over

=item get_zone_ns_names($zone)

[External]

This Method will obtain the names of the authoritative name servers for the given zone as defined in the NS records in the zone itself.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an arrayref of strings, or C<undef> if no parent zone was found.

=back

=cut

sub get_zone_ns_names {
    my ( $class, $zone ) = @_;

# 'get_del_ns_names_and_ips' instead of 'get_del_ns_ips', because we need Zonemaster::Engine::Nameserver objects to be able to do queries.
    my $ns_ref = $class->get_del_ns_names_and_ips( $zone );

    return undef unless defined $ns_ref;

    my @ns_names;

    for my $ns ( @{$ns_ref} ) {
        if ( $ns->isa( 'Zonemaster::Engine::Nameserver' ) ) {
            my $p = $ns->query( $zone->name, q{NS} );

            if ( $p and $p->aa and $p->rcode eq q{NOERROR} ) {
                push @ns_names, $p->get_records_for_name( q{NS}, $zone->name->string, q{answer} );
            }
        }
    }

    return [ uniq sort map { name( lc( $_->nsdname ) ) } @ns_names ];
} ## end sub get_zone_ns_names

=over

=item _get_ib_addr_in_zone($zone)

[Internal]

This Method will obtain the address records matching the In-Bailiwick name server names from the given zone.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an arrayref of L<Zonemaster::Engine::Nameserver> objects, or C<undef> if no parent zone was found.

=back

=cut

sub _get_ib_addr_in_zone {
    my ( $class, $zone ) = @_;

# 'get_del_ns_names_and_ips' instead of 'get_del_ns_ips', because we need Zonemaster::Engine::Nameserver objects to be able to do queries.
    my $del_ips_ref  = $class->get_del_ns_names_and_ips( $zone );
    my $ns_names_ref = $class->get_zone_ns_names( $zone );

    return undef
      unless defined $del_ips_ref
      or defined $ns_names_ref
      or scalar @{$del_ips_ref}
      or scalar @{$ns_names_ref};

    return [] unless scalar grep { $zone->name->is_in_bailiwick( $_ ) } @{$ns_names_ref};

    my %ib_ns;

    for my $ns_name ( @{$ns_names_ref} ) {
        if ( $zone->name->is_in_bailiwick( $ns_name ) ) {
            for my $ns ( @{$del_ips_ref} ) {
                for my $qtype ( q{A}, q{AAAA} ) {
                    my $p = Zonemaster::Engine::Recursor->recurse( $ns_name, $qtype, q{IN}, [$ns] );

                    if ( $p and $p->aa and $p->rcode eq q{NOERROR} ) {
                        if ( $p->has_rrs_of_type_for_name( q{CNAME}, $ns_name, q{answer} ) ) {
                            my %cnames =
                              map { name( $_->owner ) => name( $_->cname ) } $p->get_records( q{CNAME}, q{answer} );
                            my $target = $ns_name;
                            $target = $cnames{$target} while $cnames{$target};

                            for my $rr ( $p->get_records_for_name( $qtype, $target ) ) {
                                push @{ $ib_ns{$ns_name} }, $rr->address;
                            }
                        }
                        # CNAME was followed in a new recursive query
                        elsif (
                            name( ( $p->question )[0]->owner ) ne $ns_name
                            and
                            grep { $_->tag eq 'CNAME_FOLLOWED_OUT_OF_ZONE' and grep /^$ns_name$/, values %{ $_->args } }
                            @{ global_logger()->entries }
                          )
                        {
                            my $cname_ns_name = name( ( $p->question )[0]->owner );
                            my $target        = $cname_ns_name;

                            if ( $p->has_rrs_of_type_for_name( q{CNAME}, $cname_ns_name, q{answer} ) ) {
                                my %cnames =
                                  map { name( $_->owner ) => name( $_->cname ) } $p->get_records( q{CNAME}, q{answer} );
                                $target = $cnames{$target} while $cnames{$target};
                            }

                            for my $rr ( $p->get_records_for_name( $qtype, $target ) ) {
                                push @{ $ib_ns{$ns_name} }, $rr->address;
                            }
                        } ## end elsif ( name( ( $p->question...)))
                        elsif ( $p->has_rrs_of_type_for_name( $qtype, $ns_name ) ) {
                            for my $rr ( $p->get_records_for_name( $qtype, $ns_name ) ) {
                                push @{ $ib_ns{$ns_name} }, $rr->address;
                            }
                        }
                    } ## end if ( $p and $p->aa and...)
                } ## end for my $qtype ( q{A}, q{AAAA})
            } ## end for my $ns ( @{$del_ips_ref...})
        } ## end if ( $zone->name->is_in_bailiwick...)
    } ## end for my $ns_name ( @{$ns_names_ref...})

    my @ib_ns_array;

    for my $ns_name ( keys %ib_ns ) {
        for my $ns_ip ( uniq @{ $ib_ns{$ns_name} } ) {
            push @ib_ns_array, ns( $ns_name, $ns_ip );
        }
    }

    return [ uniq sort @ib_ns_array ];
} ## end sub _get_ib_addr_in_zone

=over

=item get_zone_ns_names_and_ips($zone)

[External]

This Method will obtain the name server names (extracted from the NS records) from the apex of the given zone.
For the In-Bailiwick name server names obtain the IP addresses from the given zone. For the Out-Of-Bailiwick name server names obtain the IP addresses from recursive lookup.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an arrayref of L<Zonemaster::Engine::Nameserver> objects for each name server name that was successfully resolved to an IP address,
and L<Zonemaster::Engine::DNSName> objects for each name server name that could not be resolved to an IP address, or C<undef> if no parent zone was found.

=back

=cut

sub get_zone_ns_names_and_ips {
    my ( $class, $zone ) = @_;

    my $ns_names_ref = $class->get_zone_ns_names( $zone );

    return undef unless defined $ns_names_ref;

    return [] unless scalar @{$ns_names_ref};

    my $ib_ns_ref  = $class->_get_ib_addr_in_zone( $zone );
    my $oob_ns_ref = $class->_get_oob_ips( $zone, $ns_names_ref );

    my @zone_ns;

    for my $ns_name ( @{$ns_names_ref} ) {
        if ( $zone->name->is_in_bailiwick( $ns_name ) ) {
            if ( $ib_ns_ref and scalar @{$ib_ns_ref} ) {
                for my $ib_ns ( @{$ib_ns_ref} ) {
                    if ( $ns_name->string eq $ib_ns->name->string ) {
                        push @zone_ns, ns( $ns_name, $ib_ns->address->short );
                    }
                }
            }
            else {
                push @zone_ns, $ns_name;
            }
        }
        else {
            if ( $oob_ns_ref and scalar @{$oob_ns_ref} ) {
                for my $oob_ns ( @{$oob_ns_ref} ) {
                    if (    $oob_ns->isa( 'Zonemaster::Engine::Nameserver' )
                        and $ns_name->string eq $oob_ns->name->string )
                    {
                        push @zone_ns, ns( $ns_name, $oob_ns->address->short );
                    }
                    elsif ( $oob_ns->isa( 'Zonemaster::Engine::DNSName' ) and $ns_name->string eq $oob_ns->string ) {
                        push @zone_ns, $ns_name;
                    }
                }
            }
            else {
                push @zone_ns, $ns_name;
            }
        }
    } ## end for my $ns_name ( @{$ns_names_ref...})

    return [ uniq sort @zone_ns ];
} ## end sub get_zone_ns_names_and_ips

=over

=item get_zone_ns_ips($zone)

[External]

This Method will obtain the IP addresses of the name servers, as extracted from the NS records of apex of the given zone.

Takes a L<Zonemaster::Engine::Zone> object.

Returns an arrayref of L<Zonemaster::Engine::Nameserver> objects, or C<undef> if no parent zone was found.

=back

=cut

sub get_zone_ns_ips {
    my ( $class, $zone ) = @_;

    my $nameservers = $class->get_zone_ns_names_and_ips( $zone );

    return undef unless defined $nameservers;

    my %ns_by_ip = ();
    foreach my $ns ( @$nameservers ) {
        next if !$ns->isa( 'Zonemaster::Engine::Nameserver' );
        my $ip = $ns->address->short;
        $ns_by_ip{$ip} = $ns unless exists $ns_by_ip{$ip};
    }

    return [ sort values %ns_by_ip ];
}

=over

=item clear_cache()

Clears previously cached results of the C<get_parent_ns_names_and_ips()> method.

=back

=cut

sub clear_cache() {
    Memoize::flush_cache( \&get_parent_ns_names_and_ips );
}

1;
