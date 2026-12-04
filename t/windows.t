#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Cwd qw(getcwd);
use File::Spec;
use File::Temp qw(tempdir);
use Alien::Build;

# On Windows (Strawberry Perl: gcc + gmake, usually no sh) upstream's `static`
# target links the cdb tool against an fsync() mingw lacks, and `install` is a
# sh loop. The alienfile must there build only the library (staticlib), force a
# header that maps fsync to _commit into every object, and copy cdb.h and
# libcdb.a into the staging prefix itself. Stand in for upstream with a
# Makefile that records what it was given, and load the alienfile as MSWin32
# (the platform is decided at load time).
plan skip_all => 'no alienfile in the current directory' unless -f 'alienfile';

my $alienfile = File::Spec->rel2abs('alienfile');
my $tmp       = tempdir(CLEANUP => 1);
my $src       = File::Spec->catdir($tmp, 'src');
mkdir $src or die "mkdir $src: $!";

sub slurp { open my $fh, '<', $_[0] or return; local $/; scalar <$fh> }

# Every recipe must run under sh and under cmd.exe (Strawberry's gmake has no
# sh): no quotes except double quotes, no `|`, `;` or redirection. A recorder
# script that the test writes does the work, called through perl's own path.
my $recorder = File::Spec->catfile($src, 'rec.pl');
open my $rec, '>', $recorder or die "$recorder: $!";
print $rec <<'RECORDER';
my $file = shift;
open my $fh, '>>', $file or die "$file: $!";
print $fh "@ARGV\n";
close $fh or die "$file: $!";
RECORDER
close $rec;

my $perl = $^X;
open my $mk, '>', File::Spec->catfile($src, 'Makefile') or die "Makefile: $!";
print $mk <<"MAKEFILE";
CC = upstream-default-cc
CFLAGS = -O2

staticlib:
\t"$perl" rec.pl staticlib.args \$(CC) \$(CFLAGS)
\t"$perl" rec.pl libcdb.a lib

static install sharedlib install-sharedlib:
\t"$perl" rec.pl forbidden \$@
\t"$perl" -e "exit 1"
MAKEFILE
close $mk;
open my $h, '>', File::Spec->catfile($src, 'cdb.h') or die "cdb.h: $!";
print $h "/* header */\n";
close $h;

# Keep make's and Alien::Build's chatter out of the TAP stream.
my $log = File::Spec->catfile($tmp, 'build.log');
my $cwd = getcwd;
open my $stdout, '>&', \*STDOUT or die "dup STDOUT: $!";
open STDOUT, '>', $log or die "$log: $!";

local $ENV{ALIEN_INSTALL_TYPE} = 'share';
# The alienfile decides at load time with `$^O eq 'MSWin32'`. Faking $^O for
# the whole load would also steer the PkgConfig plugin onto Windows paths, so
# load a copy of the alienfile with just that comparison forced true.
my $recipe = slurp($alienfile);
(my $win = $recipe) =~ s/\$\^O eq 'MSWin32'/1/;
my $winfile = File::Spec->catfile($tmp, 'alienfile');
open my $wf, '>', $winfile or die "$winfile: $!";
print $wf $win;
close $wf;
my $build = Alien::Build->load($winfile, root => File::Spec->catdir($tmp, 'root'));
my $stage  = File::Spec->catdir($tmp, 'stage');
$build->set_stage($stage);
$build->set_prefix(File::Spec->catdir($tmp, 'prefix'));

chdir $src or die "chdir $src: $!";
my $ok = eval { $build->meta->call_hook(build => $build); 1 };
my $err = $@;
chdir $cwd;
open STDOUT, '>&', $stdout or die "restore STDOUT: $!";

ok($ok, 'Windows build step runs against the stand-in Makefile') or diag($err);

ok(!-e File::Spec->catfile($src, 'forbidden'),
  'neither static, install nor the GNU ld sharedlib targets run on Windows')
  or diag(slurp(File::Spec->catfile($src, 'forbidden')));

my $args = slurp(File::Spec->catfile($src, 'staticlib.args'));
$args = defined $args ? $args : '';
like($args, qr/-include alien_tinycdb_win32\.h/, 'the fsync shim header is forced into every object');

my $shim = slurp(File::Spec->catfile($src, 'alien_tinycdb_win32.h'));
$shim = defined $shim ? $shim : '';
like($shim, qr/#\s*include\s*<io\.h>/, 'the shim declares _commit via io.h');
like($shim, qr/#\s*define\s+fsync\s+_commit\b/, 'the shim maps fsync to _commit');

ok(-f File::Spec->catfile($stage, 'include', 'cdb.h'), 'cdb.h is installed without sh');
ok(-f File::Spec->catfile($stage, 'lib', 'libcdb.a'), 'libcdb.a is installed without sh');

unless (Test::More->builder->is_passing) {
  if (open my $fh, '<', $log) { local $/; diag(<$fh>) }
}

done_testing;
