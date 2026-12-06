#!/usr/bin/perl
# The Perl that decoded each text copied, in capture.sh, until
# nova-clipboard-capture (src/shell/clipboard) took its place: kept as the
# reference clipboard-text.bats checks the program against, line for line.
# capture() is capture.sh's Perl as it was, but for its "exit", a "return"
# here, so that one run decodes every copy.
#
#   clipboard-capture.pl corpus <dir>         writes the copies, a file each
#   clipboard-capture.pl lines <dir> <file>…  writes each file's line to
#                                             <dir>/<its name>, empty for none
use strict;
use Encode qw(decode encode FB_CROAK LEAVE_SRC);
use JSON::PP qw(encode_json);

sub capture {
    my $bytes = shift;
    return "" if length($bytes) == 0 || length($bytes) > 1 << 20;

    my ($utf16, $guess) = ("", 0);
    if ($bytes =~ /^(?:\xFF\xFE|\xFE\xFF)/) {
      $utf16 = "UTF-16";
    } elsif (length($bytes) % 2 == 0 && index($bytes, "\0") >= 0) {
      my $units = length($bytes) / 2;
      # With fewer NULs than three in four units, neither byte can be
      # filled with them: the bytes are not taken apart for nothing.
      if (($bytes =~ tr/\0//) * 4 >= $units * 3) {
        my ($even, $odd) = ($bytes, $bytes);
        $even =~ s/(.)./$1/sg;
        $odd =~ s/.(.)/$1/sg;
        my $nul_even = ($even =~ tr/\0//) * 4;
        my $nul_odd = ($odd =~ tr/\0//) * 4;
        if ($nul_odd >= $units * 3 && $nul_even < $units) {
          ($utf16, $guess) = ("UTF-16LE", 1);
        } elsif ($nul_even >= $units * 3 && $nul_odd < $units) {
          ($utf16, $guess) = ("UTF-16BE", 1);
        }
      }
    }

    my $text;
    $text = eval { decode($utf16, $bytes, FB_CROAK | LEAVE_SRC) } if $utf16;
    undef $text if $guess && defined $text && $text =~ /[\x00-\x08\x0E-\x1A\x1C-\x1F]/;
    $text = decode("UTF-8", $bytes) if !defined $text;
    return "{\"type\":\"text\",\"text\":" . encode_json($text) . "}\n";
}

# The copies: text as apps copy it, right to left and with every control
# character; UTF-8 that is not well formed, a sequence of each kind; UTF-16
# with a byte order mark and without, whole and broken; NULs; copies at the
# 1 MiB limit and past it; and random bytes, a fixed seed's.
sub corpus {
    my @copies;
    my $utf8 = sub { encode("UTF-8", $_[0]) };
    my $le = sub { encode("UTF-16LE", $_[0]) };
    my $be = sub { encode("UTF-16BE", $_[0]) };

    push @copies, "hello\n", "", "\0", "\0\0", "a\0", "\0a", "\n", " ", "\t\r\n";
    push @copies, $utf8->("שלום עולם, مرحبا بالعالم\n");
    push @copies, $utf8->("\x{202E}desserts\x{202C} \x{200F}\x{2067}ltr\x{2069}\x{061C}\x{200E}");
    push @copies, $utf8->("\x{1F469}\x{200D}\x{1F4BB} caf\x{E9} \x{2028}\x{2029}\x{FEFF}\x{FFFD}\x{10FFFF}");
    push @copies, join("", map { chr } 0 .. 127);
    push @copies, "quotes \" and \\ and / and </script>";
    push @copies, chr($_) . "x" for 0 .. 31, 127;
    push @copies, $utf8->(join("", map { chr } 0x80 .. 0x10F));

    # UTF-8 not well formed: stray continuation bytes, overlongs, surrogates,
    # past U+10FFFF, the five- to thirteen-byte leads, sequences cut short,
    # noncharacters, and all of them in text.
    my @bad = ("\x80", "\xBF", "\x80\x80", "\xC0\x80", "\xC1\xBF", "\xC2", "\xC2\x41", "\xE0\x80\x80",
        "\xE0\x9F\xBF", "\xED\xA0\x80", "\xED\xBF\xBF", "\xED\xA0\x80\xED\xB0\x80", "\xF0\x80\x80\x80",
        "\xF4\x90\x80\x80", "\xF5\x80\x80\x80", "\xF7\xBF\xBF\xBF", "\xF8\x88\x80\x80\x80",
        "\xFB\xBF\xBF\xBF\xBF", "\xFC\x84\x80\x80\x80\x80", "\xFD\xBF\xBF\xBF\xBF\xBF", "\xFE",
        "\xFE" . "\x80" x 6, "\xFF", "\xFF" . "\x80" x 12, "\xFF" . "\x80" x 14, "\xE2\x82", "\xE2\x82\x41",
        "\xF0\x9F\x98", "\xEF\xB7\x90", "\xEF\xB7\xAF", "\xEF\xBF\xBE", "\xEF\xBF\xBF", "\xF0\x9F\xBF\xBE",
        "\xF4\x8F\xBF\xBF", "\xEF\xBB\xBF");
    push @copies, @bad, map { "a${_}b" } @bad;
    push @copies, join("x", @bad), $utf8->("שלום") . "\xD7" . $utf8->(" مرحبا") . "\xFF";

    # UTF-16 with a byte order mark: whole, right to left, odd, an unpaired
    # surrogate, a noncharacter, and the mark alone.
    for my $text ("hello", "שלום עולם, مرحبا", "\x{1F469}\x{200D}\x{1F4BB}", "a\x{0}b\x{1}c", "\x{FFFD}") {
        push @copies, "\xFF\xFE" . $le->($text), "\xFE\xFF" . $be->($text);
    }
    push @copies, "\xFF\xFE", "\xFE\xFF", "\xFF\xFEa", "\xFF\xFE\x41\x00\x42", "\xFF\xFE\x00\xD8",
        "\xFF\xFE\x00\xDC\x41\x00", "\xFE\xFF\xD8\x00\x00\x41", "\xFF\xFE\xFF\xFF", "\xFE\xFF\xFF\xFE",
        "\xFF\xFE\xD0\xFD", "\xFF\xFE\x3D\xD8\x00\xDE", "\xFF\xFE\x3D\xD8\x3D\xD8", "\xFE\xFF\xDB\xFF\xDF\xFF";

    # UTF-16 without one, which is a guess: latin text either way, a guess
    # dropped for its control characters, too few NULs to guess, NULs on
    # both sides, odd lengths.
    for my $text ("hello", "Hello, world!\n", "tab\tand\r\nnewline", "a\x{1}b", "\x{1B}[0m", "caf\x{E9}") {
        push @copies, $le->($text), $be->($text);
    }
    push @copies, $le->("hello") . "\0", "h\0e\0l\0\x{D7}\x{05}", "\0\0\0\0", "a\0b\0c\0\xFF\xFE",
        "\x00\xD8\x41\x00", "a\0\0\0", "a\0b\0c\0\0\0", "\0a\0b\0c";

    # At the limit and past it.
    push @copies, "a" x (1 << 20), "a" x ((1 << 20) + 1), "\xFF\xFE" . $le->("x" x ((1 << 19) - 1)),
        $le->("y" x (1 << 19)), $utf8->("\x{5E9}" x (1 << 19)), $utf8->("\x{5E9}" x ((1 << 19) - 1)) . "\xD7";

    # Random bytes, from an alphabet of the bytes that matter.
    srand(20261207);
    my @alphabet = (0x00, 0x01, 0x09, 0x0A, 0x1B, 0x1F, 0x20, 0x22, 0x41, 0x5C, 0x7F, 0x80, 0x9F, 0xA0, 0xBF,
        0xC0, 0xC2, 0xD7, 0xDF, 0xE0, 0xE2, 0xED, 0xEF, 0xF0, 0xF4, 0xF5, 0xF8, 0xFC, 0xFE, 0xFF);
    for (1 .. 300) {
        my $length = 1 + int(rand(40));
        push @copies, join("", map { chr($alphabet[int(rand(@alphabet))]) } 1 .. $length);
    }
    for (1 .. 100) {
        my $mark = (["", "\xFF\xFE", "\xFE\xFF"])->[int(rand(3))];
        my @units = map { int(rand(4)) ? 0x20 + int(rand(0x60)) : int(rand(0x10000)) } 1 .. 1 + int(rand(20));
        my $odd = int(rand(8)) ? "" : "\x41";
        push @copies, $mark . pack(int(rand(2)) ? "v*" : "n*", @units) . $odd;
    }
    for (1 .. 1) {
        push @copies, join("", map { chr(int(rand(256))) } 1 .. (1 << 20));
    }
    return @copies;
}

binmode STDOUT;
my $mode = shift @ARGV // "";
if ($mode eq "corpus") {
    my $dir = shift @ARGV;
    my $n = 0;
    for my $copy (corpus()) {
        open(my $out, ">:raw", sprintf("%s/%04d", $dir, $n++)) or die "$dir: $!";
        print $out $copy;
        close($out) or die;
    }
} elsif ($mode eq "lines") {
    my $dir = shift @ARGV;
    for my $file (@ARGV) {
        open(my $in, "<:raw", $file) or die "$file: $!";
        my $bytes = do { local $/; <$in> } // "";
        close($in);
        (my $name = $file) =~ s|.*/||;
        open(my $out, ">:raw", "$dir/$name") or die "$dir: $!";
        print $out capture($bytes);
        close($out) or die;
    }
} else {
    die "Usage: clipboard-capture.pl corpus <dir> | lines <dir> <file>...\n";
}
