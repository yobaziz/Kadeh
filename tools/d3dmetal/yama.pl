#!/usr/bin/perl
# D3DMetal'li Wine kopyasında gs yazmacı hep Mac'in değerinde kalsın (sebebi kadeh.c'nin başında).
# Yalnızca Wine Staging 11.16 (Gcenx, x86_64) içindir: beklenen baytlar bulunmazsa durur, hiçbir şey yazmaz.
# Kullanım: yama.pl <lib/wine klasörü>
use strict; use warnings;
my $lib = shift or die "klasor?\n";
sub load { open my $f, '<:raw', $_[0] or die "$_[0]: $!\n"; local $/; <$f> }
sub save { open my $f, '>:raw', $_[0] or die "$_[0]: $!\n"; print $f $_[1]; close $f or die }
sub hex2 { pack 'H*', join '', @_ }
sub jump { "\xe9" . pack('l<', $_[1] - ($_[0] + 5)) }        # $_[0] adresinden $_[1] adresine

# --- Mac tarafı: ntdll.so (dosya konumu = adres) ---
my $so = "$lib/x86_64-unix/ntdll.so";
my $b = load($so);
$b =~ s/\xb8\x03\0\0\x03\K\x0f\x05/\x66\x90/g;     # _thread_set_tsd_base sistem çağrısı -> boş
{
    my $count = () = $b =~ /\xb8\x03\0\0\x03\x66\x90/g;
    die "ntdll.so: gs cagrilari uymadi ($count)\n" unless $count == 5;
}
die "ntdll.so: kapi uymadi\n" unless substr($b, 0x6afe9, 6) eq hex2('ff25c1410100');
substr($b, 0x6afe9, 1) = "\xc3";                              # aynı fonksiyonun kapısı -> hemen dön
my ($cave, $end) = (0x7cc50, 0x7d000);                        # __TEXT sonundaki boşluk
die "ntdll.so: bosluk dolu\n" if substr($b, $cave, $end - $cave) =~ /[^\0]/;
sub detour {
    my ($site, $old, $new) = @_;
    my $size = length $old;
    die sprintf("ntdll.so: %x uymadi\n", $site) unless substr($b, $site, $size) eq $old;
    my $code = $new . jump($cave + length $new, $site + $size);
    substr($b, $cave, length $code) = $code;
    substr($b, $site, $size) = jump($site, $cave) . "\x90" x ($size - 5);
    $cave += length $code;
}
# gs:0x378 -> TEB (gs:0x30) üzerinden 0x378
detour($_, hex2('65488b0c2578030000'), hex2('65488b0c2530000000', '488b8978030000')) for 0x30820, 0x30bb0, 0x30be3;
detour(0x30afd, hex2('654c8b142530030000'), hex2('654c8b142530000000', '4d8b9230030000'));
# İş parçacığı başlarken TEB ve TLS'i Mac'in Wine'a ayırdığı iki göze (0x30, 0x58) yaz.
# 0x60'a yazma: macOS 27'de orası başka bir Mac kitaplığının.
detour(0x3c69c, hex2('48898320030000'),
       hex2('48898320030000', '51', '488b4b30', '6548890c2530000000', '488b4b58', '6548890c2558000000', '59'));

# --- Windows tarafı: ntdll.dll, gs:0x60 (PEB) okuyan üç yer ---
my $dll = "$lib/x86_64-windows/ntdll.dll";
my $d = load($dll);
my $pe = unpack 'V', substr $d, 0x3c, 4;
my $head = $pe + 24 + unpack 'v', substr $d, $pe + 20, 2;
$head += 40 while substr($d, $head, 6) ne ".text\0";
my ($vsize, undef, $rsize, $raw) = unpack 'V4', substr $d, $head + 8, 16;
my $free = $raw + $vsize;
die "ntdll.dll: bosluk yok\n" if $rsize - $vsize < 54 or substr($d, $free, 54) =~ /[^\0\xcc]/;
my ($old, $at, $found) = (hex2('65488b042560000000'), $raw, 0);
while (($at = index $d, $old, $at) >= 0 && $at < $raw + $vsize) {
    my $code = hex2('65488b042530000000', '488b4060');
    $code .= jump($free + length $code, $at + 9);
    substr($d, $free, length $code) = $code;
    substr($d, $at, 9) = jump($at, $free) . "\x90" x 4;
    $free += length $code;
    $found++;
}
die "ntdll.dll: gs:0x60 uymadi ($found)\n" unless $found == 3;
substr($d, $head + 8, 4) = pack 'V', $free - $raw;

# --- kernel32.dll: adaptör her programa en başta yüklensin ---
my $k32 = "$lib/x86_64-windows/kernel32.dll";
my $k = load($k32);
my $n = $k =~ s/ntdll\.dll\0/kadeh.dll\0/g;
die "kernel32.dll uymadi\n" unless $n == 1;

save($so, $b); save($dll, $d); save($k32, $k);
