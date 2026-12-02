#!/usr/bin/perl
use strict;
use warnings;
use DynaLoader;

$| = 1;

my $dylib_path = shift @ARGV
    or die "Usage: $0 <path_to_PurreMediaBridge.dylib>\n";

unless (-e $dylib_path) {
    die "PurreMediaBridge dylib not found at: $dylib_path\n";
}

my $libref = DynaLoader::dl_load_file($dylib_path, 0)
    or die "Failed to load '$dylib_path': " . DynaLoader::dl_error() . "\n";

sub bind_c_fn {
    my ($fn_name) = @_;
    my $sym = DynaLoader::dl_find_symbol($libref, "_" . $fn_name)
           || DynaLoader::dl_find_symbol($libref, $fn_name)
           or die "Symbol '$fn_name' not found in '$dylib_path'\n";
    DynaLoader::dl_install_xsub("main::" . $fn_name, $sym);
}

bind_c_fn("purre_bridge_bootstrap");
bind_c_fn("purre_bridge_run");

purre_bridge_bootstrap();
purre_bridge_run();
