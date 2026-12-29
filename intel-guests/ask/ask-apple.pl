#!/usr/bin/perl
# ask-apple.pl [FOLDER]: asks Apple, as a Recovery on this Intel Mac does when it installs macOS, which installers and which Recovery it has for this Mac, and gets the one that you choose.
# It reads three things of this Mac, the kind of its board, the board's serial number and the number in its ROM, and sends them to osrecovery.apple.com by https and to nobody else.
# None of them is ever printed or written to a file, and none is given to another program but by curl's standard input.
use strict; use warnings; use Digest::SHA qw(sha256 sha256_hex); use POSIX qw(uname);
$ENV{PATH} = '/usr/bin:/bin:/usr/sbin:/sbin' unless $ENV{ASK_APPLE_TEST};
$| = 1;
my $folder = $ARGV[0] // "$ENV{HOME}/Downloads";
my $host = 'https://osrecovery.apple.com';
my @curl = ('curl', '-sS', '--connect-timeout', '20', '-A', 'InternetRecovery/1.0');
sub stop { print "$_[0]\n"; exit 1 }

chomp(my $arm = `sysctl -n hw.optional.arm64 2> /dev/null` // '');
stop('This is a Mac with Apple silicon. Please run this on a Mac with an Intel processor.') if $arm eq '1' || (uname())[4] eq 'arm64';
-d $folder or stop("There is no folder $folder.");

print <<"END";
This asks Apple, ten times in different ways, which macOS installers and which Recovery it has for this Mac. It sends the kind of this Mac's board, the board's serial number and the number in its ROM to osrecovery.apple.com, as this Mac's own Recovery does.
It doesn't show or save them, and it uses no Apple Account and no administrator rights. A file, 0.5 to 8 GB, is downloaded only if you choose one afterwards.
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

# One session and one request, as a recovery makes them. WHAT is OSInstaller or RecoveryImage, MORE the lines that only some recoveries send.
sub ask {
	my ($what, @more) = @_;
	my ($cookie) = `@curl -D - -o /dev/null $host/` =~ /^set-cookie:\s*session=([^;\r\n]+)/im or return 'no answer';
	my ($server) = $cookie =~ /~([0-9A-Fa-f]+)\z/ or return 'an answer that this program does not know';
	open my $random, '<:raw', '/dev/urandom' or stop('No random numbers.');
	read $random, my $client, 8; read $random, my $other, 32;
	my $sum = uc sha256_hex($client . pack('H*', $server) . $rom . sha256($serial . $board) . "\xcc" x 10);
	@more = map { $_ eq 'fg' ? 'fg=' . uc unpack('H*', $other) : $_ } @more;
	pipe my $answers, my $answered or stop('No pipe.');
	my $pid = open(my $ask, '|-') // stop('No process.');
	if (!$pid) {
		open STDOUT, '>&', $answered; close $answers;
		exec @curl, '-w', "\nHTTP %{http_code}\n", '-b', "session=$cookie", '-H', 'Content-Type: text/plain', '--data-binary', '@-', "$host/InstallationPayload/$what" or exit 126;
	}
	close $answered;
	print $ask join "\n", 'cid=' . uc unpack('H*', $client), "sn=$serial", "bid=$board", "k=$sum", @more;
	close $ask;
	my $answer = do { local $/; <$answers> } // '';
	my ($status) = $answer =~ /^HTTP (\d+)/m;
	my %given = $answer =~ /^([A-Z]{2}): (\S+)/mg;
	return 'HTTP ' . ($status // 'none') unless ($status // '') eq '200' && $given{AU} && $given{AT};
	return "another server than Apple's" unless $given{AU} =~ m{^https?://([a-z0-9-]+\.)+apple\.com/[\w./-]+$};
	return ('', \%given);
}

my @first = (['10.9', '13A603'], ['10.9.5', '13F34'], ['10.10', '14A389'], ['10.11', '15A284'], ['10.12', '16A323'], ['10.13', '17A365'], ['10.14', '18A391'], ['10.15', '19A583']);
my @asked = (['the installer for this Mac, asked as 10.9\'s Recovery does', 'OSInstaller'], ['the Recovery that came with this Mac', 'RecoveryImage', 'fg', 'os=default'],
	map { ["the installer, asked as the Recovery of $_->[0] ($_->[1]) does", 'OSInstaller', "pv=$_->[0]", "pbv=$_->[1]"] } @first);
my (@files, %known);
print "\n";
for my $q (@asked) {
	my ($name, @request) = @$q;
	my ($why, $given) = ask(@request);
	if (!$given) { print "- $name: $why\n"; next }
	if (my $n = $known{$given->{AU}}) { print "- $name: the same as $n\n"; next }
	my @get = ('curl', '-fS', '--connect-timeout', '20', '-A', 'InternetRecovery/1.0', '-b', "AssetToken=$given->{AT}");
	my $head = do { open my $h, '-|', @get, '-s', '-I', $given->{AU} or stop('No process.'); local $/; <$h> } // '';
	my ($size) = $head =~ /^content-length:\s*(\d+)/im; my ($date) = $head =~ /^last-modified:\s*([^\r\n]+)/im;
	if (!$size) { print "- $name: Apple names a file but does not give it\n"; next }
	push @files, { get => \@get, size => $size, address => $given->{AU} };
	$known{$given->{AU}} = @files;
	printf "%d. %s: %.1f GB, last changed %s\n   %s\n", scalar @files, $name, $size / 1e9, $date // 'unknown', $given->{AU};
}
($rom, $serial, $board) = ();
stop("\nApple gave no file.") unless @files;
print "\nWhich one shall be downloaded to $folder? A number, or Return for none: ";
my ($n) = (<STDIN> // '') =~ /^\s*(\d+)\s*$/;
exit 0 unless $n && $n <= @files;
my $one = $files[$n - 1];
(my $name = $one->{address}) =~ s{.*/([^/]+)/([^/]+)$}{$1-$2};
my $file = "$folder/$name";
my @get = @{$one->{get}};

(system(@get, '-#', '--retry', '5', '-C', '-', '-o', $file, $one->{address}) == 0 || (-s $file // 0) == $one->{size}) && -s $file == $one->{size} or stop('The download did not come to its end. Start this again to go on with it.');

print "\nIt is there. Now a look at whether Apple signed what is in it.\n";
my $at = "/private/tmp/ask-apple-$$"; mkdir $at; mkdir "$at/$_" for 'esd', 'base';
sub away { system "hdiutil detach -quiet '$at/$_' 2> /dev/null" for 'base', 'esd' }
system('hdiutil', 'attach', '-quiet', '-nobrowse', '-readonly', '-mountpoint', "$at/esd", $file) == 0 or stop('It is no disk image that this Mac can open.');
my ($signed, @bad) = (0);
for my $p (glob "$at/esd/Packages/*.pkg") {
	open my $c, '-|', 'pkgutil', '--check-signature', $p or next;
	if (grep { /Apple Root CA/ } <$c>) { $signed++ } else { $p =~ s{.*/}{}; push @bad, $p }
}
print "$signed packages in it are signed by Apple", @bad ? ", these are not: @bad" : '', "\n" if $signed || @bad;
my $plist = 'System/Library/CoreServices/SystemVersion.plist';
my ($base) = grep { -e } "$at/esd/BaseSystem.dmg", "$at/esd/Packages/BaseSystem.dmg";
system 'hdiutil', 'attach', '-quiet', '-noverify', '-nobrowse', '-readonly', '-mountpoint', "$at/base", $base if $base;
for my $v (grep { -e } "$at/base/$plist", "$at/esd/$plist") {
	open my $p, '<', $v or next; my $text = do { local $/; <$p> };
	my ($build) = $text =~ m{ProductBuildVersion</key>\s*<string>([^<]+)}; my ($version) = $text =~ m{>ProductVersion</key>\s*<string>([^<]+)};
	print "It is macOS $version, build $build.\n"; last;
}
away();
open my $f, '<:raw', $file or stop('The file is gone.');
print 'SHA-256: ', Digest::SHA->new(256)->addfile($f)->hexdigest, "\nThe file: $file\n";
