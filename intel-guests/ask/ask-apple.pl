#!/usr/bin/perl
# ask-apple.pl [FOLDER]: asks Apple, as this Intel Mac's own Recovery does when it installs macOS, for the installer that Apple keeps for this Mac, and gets it after a yes.
# It reads three things of this Mac, the kind of its board, the board's serial number and the number in its ROM, and sends them to osrecovery.apple.com by https and to nobody else.
# None of them is ever printed or written to a file, and none is given to another program but by curl's standard input.
use strict; use warnings; use Digest::SHA qw(sha256 sha256_hex); use POSIX qw(uname);
$ENV{PATH} = '/usr/bin:/bin:/usr/sbin:/sbin' unless $ENV{ASK_APPLE_TEST};
$| = 1;
my $folder = $ARGV[0] // "$ENV{HOME}/Downloads";
my $file = "$folder/InstallESD.dmg";
my $host = 'https://osrecovery.apple.com';
my @curl = ('curl', '-sS', '--connect-timeout', '20', '-A', 'InternetRecovery/1.0');
sub stop { print "$_[0]\n"; exit 1 }

chomp(my $arm = `sysctl -n hw.optional.arm64 2> /dev/null` // '');
stop('This is a Mac with Apple silicon. Please run this on a Mac with an Intel processor.') if $arm eq '1' || (uname())[4] eq 'arm64';
-d $folder or stop("There is no folder $folder.");

print <<"END";
This asks Apple which macOS installer it keeps for this Mac. It sends the kind of this Mac's board, the board's serial number and the number in its ROM to osrecovery.apple.com, as this Mac's own Recovery does.
It doesn't show or save them, and it uses no Apple Account and no administrator rights. The installer itself, some 5 GB, is downloaded only if you say yes.
END

my $apple = '4D1EDE05-38C7-4A6A-9CC6-4BCCA8B38C14';
sub nvram {
	my $v = `nvram $apple:$_[0] 2> /dev/null`;
	$v =~ s/^[^\t]*\t// && $v =~ s/\n\z// or return '';
	$v =~ s/%([0-9a-fA-F]{2})/chr hex $1/ge;
	return $v;
}
my $rom = nvram('ROM');
(my $serial = nvram('MLB')) =~ s/[\0\s]+\z//;
my ($board) = `ioreg -d2 -c IOPlatformExpertDevice 2> /dev/null` =~ /"board-id" = <"([^"]+)">/;
stop("This Mac doesn't show what Apple asks for.") unless length $rom == 6 && $serial =~ /^[0-9A-Z]{13,17}$/ && $board;

my ($cookie) = `@curl -D - -o /dev/null $host/` =~ /^set-cookie:\s*session=([^;\r\n]+)/im or stop("Apple's service didn't answer.");
my ($server) = $cookie =~ /~([0-9A-Fa-f]+)\z/ or stop("Apple's service answered in a way that this program doesn't know.");
open my $random, '<:raw', '/dev/urandom' or stop('No random numbers.');
read $random, my $client, 8;
my $sum = uc sha256_hex($client . pack('H*', $server) . $rom . sha256($serial . $board) . "\xcc" x 10);

pipe my $answers, my $answered or stop('No pipe.');
my $pid = open(my $ask, '|-') // stop('No process.');
if (!$pid) {
	open STDOUT, '>&', $answered; close $answers;
	exec @curl, '-w', "\nHTTP %{http_code}\n", '-b', "session=$cookie", '-H', 'Content-Type: text/plain', '--data-binary', '@-', "$host/InstallationPayload/OSInstaller" or exit 126;
}
close $answered;
print $ask join "\n", 'cid=' . uc unpack('H*', $client), "sn=$serial", "bid=$board", "k=$sum";
close $ask;
my $answer = do { local $/; <$answers> } // '';
($rom, $serial, $board, $sum) = ();

my ($status) = $answer =~ /^HTTP (\d+)/m;
my %given = $answer =~ /^([A-Z]{2}): (\S+)/mg;
print "\nApple's answer: HTTP ", $status // 'none', "\n";
stop('No installer came with it.') unless ($status // '') eq '200' && $given{AU} && $given{AT};
stop("It names another server than Apple's, so this stops here.") unless $given{AU} =~ m{^https?://([a-z0-9-]+\.)+apple\.com/[\w./-]+$};
my ($name) = $given{AU} =~ m{([^/]+)$};
my @get = ('curl', '-fS', '--connect-timeout', '20', '-A', 'InternetRecovery/1.0', '-b', "AssetToken=$given{AT}");
my $head = do { open my $h, '-|', @get, '-s', '-I', $given{AU} or stop('No process.'); local $/; <$h> } // '';
my ($size) = $head =~ /^content-length:\s*(\d+)/im; my ($date) = $head =~ /^last-modified:\s*([^\r\n]+)/im;
stop('Apple names a file but does not give it.') unless $size;
printf "%s, %.1f GB, last changed %s\n%s\n", $name, $size / 1e9, $date // 'unknown', $given{AU};
print "\nDownload it to $folder? It takes that much room. [y/N] ";
my $yes = <STDIN> // '';
exit 0 unless $yes =~ /^y/i;

(system(@get, '-#', '--retry', '5', '-C', '-', '-o', $file, $given{AU}) == 0 || (-s $file // 0) == $size) && -s $file == $size or stop('The download did not come to its end. Start this again to go on with it.');

print "\nIt is there. Now a look at whether Apple signed what is in it.\n";
my $at = "/private/tmp/ask-apple-$$"; mkdir $at; mkdir "$at/$_" for 'esd', 'base';
sub away { system "hdiutil detach -quiet '$at/$_' 2> /dev/null" for 'base', 'esd' }
system('hdiutil', 'attach', '-quiet', '-nobrowse', '-readonly', '-mountpoint', "$at/esd", $file) == 0 or stop('It is no disk image that this Mac can open.');
my ($signed, @bad) = (0);
for my $p (glob "$at/esd/Packages/*.pkg") {
	open my $c, '-|', 'pkgutil', '--check-signature', $p or next;
	if (grep { /Apple Root CA/ } <$c>) { $signed++ } else { $p =~ s{.*/}{}; push @bad, $p }
}
print "$signed packages are signed by Apple", @bad ? ", these are not: @bad" : '', "\n";
my ($base) = grep { -e } "$at/esd/BaseSystem.dmg", "$at/esd/Packages/BaseSystem.dmg";
if ($base && system('hdiutil', 'attach', '-quiet', '-noverify', '-nobrowse', '-readonly', '-mountpoint', "$at/base", $base) == 0 && open my $f, '<', "$at/base/System/Library/CoreServices/SystemVersion.plist") {
	my $v = do { local $/; <$f> };
	my ($build) = $v =~ m{ProductBuildVersion</key>\s*<string>([^<]+)}; my ($version) = $v =~ m{>ProductVersion</key>\s*<string>([^<]+)};
	print "It is macOS $version, build $build.\n";
	close $f;
}
away();
open my $f, '<:raw', $file or stop('The file is gone.');
print 'SHA-256: ', Digest::SHA->new(256)->addfile($f)->hexdigest, "\nThe file: $file\n";
