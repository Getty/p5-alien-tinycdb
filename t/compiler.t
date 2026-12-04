#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Config;
use Cwd qw(getcwd);
use File::Spec;
use File::Temp qw(tempdir);
use Alien::Build;

# Upstream's Makefile names its own compiler (CC = cc). A host that has only
# the compiler perl was built with (gcc on OmniOS or Strawberry Perl) fails the
# share build with "cc: not found" unless the alienfile hands make perl's
# compiler. Stand in for upstream with a Makefile that keeps a compiler default
# of its own and records which CC each target the build runs was given.
plan skip_all => 'no alienfile in the current directory' unless -f 'alienfile';

my $alienfile = File::Spec->rel2abs('alienfile');
my $tmp       = tempdir(CLEANUP => 1);
my $src       = File::Spec->catdir($tmp, 'src');
mkdir $src or die "mkdir $src: $!";

my @targets = qw(static install sharedlib install-sharedlib);
open my $mk, '>', File::Spec->catfile($src, 'Makefile') or die "Makefile: $!";
print $mk "CC = upstream-default-cc\n\n";
print $mk "$_:\n\techo \$(CC)>cc-$_\n\n" for @targets;
close $mk;

# Keep make's and Alien::Build's chatter out of the TAP stream.
my $log = File::Spec->catfile($tmp, 'build.log');
my $cwd = getcwd;
open my $stdout, '>&', \*STDOUT or die "dup STDOUT: $!";
open STDOUT, '>', $log or die "$log: $!";

local $ENV{ALIEN_INSTALL_TYPE} = 'share';
my $build = Alien::Build->load($alienfile, root => File::Spec->catdir($tmp, 'root'));
$build->set_stage(File::Spec->catdir($tmp, 'stage'));
$build->set_prefix(File::Spec->catdir($tmp, 'prefix'));

chdir $src or die "chdir $src: $!";
my $ok = eval { $build->meta->call_hook(build => $build); 1 };
my $err = $@;
chdir $cwd;
open STDOUT, '>&', $stdout or die "restore STDOUT: $!";

ok($ok, 'build step runs against the stand-in Makefile') or diag($err);

for my $target (@targets) {
  my $file = File::Spec->catfile($src, "cc-$target");
  my $cc;
  if (open my $fh, '<', $file) {
    local $/;
    $cc = <$fh>;
    $cc =~ s/\s+\z//;
  }
  is($cc, $Config{cc}, "make $target compiles with perl's compiler");
}

unless (Test::More->builder->is_passing) {
  if (open my $fh, '<', $log) { local $/; diag(<$fh>) }
}

done_testing;
