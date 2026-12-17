#!/usr/bin/env perl
# Text substitution and the scan of a public record (called by driver/export_record.sh; Perl 5.10 or newer, core modules only).
#
#   record_sanitise.pl text --run NAME [--rules FILE]... [--counts FILE] < original > published
#   record_sanitise.pl scan DIR [--forbid REGEX] [--forbid-words WORD]... [--forbid-text STRING]... [--max-bytes N]
#
# text   Reads one file from the standard input, applies the substitutions, and writes the result to the standard output. The bytes of a
#        line that no rule matches are left as they are. The rules of the site files (--rules, in the order given, each file in the order
#        of its lines) act first; the built-in rules follow, in this order:
#          cell         a folder name c.<12 characters> or k.<12 characters> (the private cell and configuration folder of a session, random
#                       names), the form of the same names in the name of a project folder of the agent (sandbox-<digits>-c-<12 characters>),
#                       and a name directly below the sandbox base that an excerpt cut short (gdr-eval-sandbox-<digits>/c.<4 to 11 characters>)
#          sandbox_id   the number in gdr-eval-sandbox-<number> (the numeric user id of the default sandbox folder)
#          modules      the list "modules": [...] of the environment record and the count and names in the environment label
#          uuid         every UUID (session and event identifiers)
#          provider_id  message, request and tool identifiers of the model provider (msg_, req_ and toolu_ with the prefix of the route)
#          task_key     the values of "task_id" and "run_id"
#          signature    the value of "signature" (opaque token of a thinking block)
#          ip_address   an IPv4 address (four numbers from 0 to 255 separated by dots, not part of a longer name, path or version) other than a
#                       loopback address, 0.0.0.0 and the addresses reserved for documentation, replaced by 192.0.2.1
#          host_name    a host name (two or more labels that end in com, net, org, edu, gov, io, science, internal, local, lan, corp or intranet)
#                       other than a public host of the list HOST_ALLOWED below, replaced by host.invalid
#        A replacement made by cell, uuid, provider_id and task_key is a pseudonym: base 62 (hexadecimal for a UUID) of the SHA-256 of the
#        string "gdr-eval-record-1|<kind>|<run>|<original>", cut to the length of the original. The same original gives the same pseudonym in
#        every file of one run, two originals do not give one pseudonym (a collision of 12 or more characters has no practical probability),
#        and the shape (prefix, length, hyphens) is kept, so that checks that match these shapes give the same result. The salt is public: the
#        pseudonym hides nothing from a holder of the original, and nothing can be derived from it without the original.
#        --counts FILE appends one line "<rule id><TAB><applications>" for each rule that was applied.
#
# scan   Searches every file below DIR (content and relative path) for what must not be published, and prints one line
#        "export_record: forbidden pattern <id> in <relative file>:<line>" per finding (never the matched text; no more than 20 lines). The
#        patterns: a home folder other than /home/evaluser, /Users/, /root/, /scratch/, an e-mail address, an IPv4 address or a host name of the
#        shapes above, a key or token of a known shape (among them the forms ya29.<characters> and AIza<characters>),
#        a private key block, an Authorization or Bearer header, a value of 8 or more characters assigned to a name that ends in _token,
#        _api_key, _secret or _password (also "name": "value" in JSON), a NUL byte, text that is not UTF-8, a file larger than --max-bytes
#        (default 1048576: a record of text logs holds no larger file), and the strings the caller names: --forbid (a Perl regular
#        expression), --forbid-words (a word: a match is not part of a longer identifier) and --forbid-text (a literal string).
#        Exit status 3 when something was found, 0 otherwise.
#
# Rules file: tab separated lines "<id><TAB><kind><TAB><pattern><TAB><replacement>"; kind is literal (pattern matched as written), word (as
# written, and not part of a longer word: no letter or digit before or after it) or regex (a Perl regular expression; \1 to \9 in the
# replacement stand for the groups); lines that are empty or start with # are ignored. The patterns
# hold the private names of a site, so the file is not published (driver/record_rules.example.tsv shows the form).
#
# Exit status: 0 done; 2 usage error or an unusable rules file; 3 a scan finding.

use strict;
use warnings;
use Digest::SHA qw(sha256 sha256_hex);
use Encode ();

my $B62 = join '', ('0' .. '9', 'A' .. 'Z', 'a' .. 'z');

sub usage { die "usage: record_sanitise.pl text --run NAME [--rules FILE]... [--counts FILE] < in > out\n       record_sanitise.pl scan DIR [--forbid REGEX]... [--forbid-words WORD]... [--forbid-text STRING]... [--max-bytes N]\n"; }

# base 62 digits (least significant first) of the SHA-256 of the string, $n of them
sub pseudonym {
  my ($kind, $run, $token, $n) = @_;
  my @b = unpack('C*', sha256("gdr-eval-record-1|$kind|$run|$token"));
  my $out = '';
  for (1 .. $n) {
    my $rem = 0;
    for my $i (0 .. $#b) {
      my $cur = $rem * 256 + $b[$i];
      $b[$i] = int($cur / 62);
      $rem = $cur % 62;
    }
    $out .= substr($B62, $rem, 1);
  }
  return $out;
}

# a UUID of the same shape (version nibble 4, variant nibble 8)
sub pseudo_uuid {
  my ($run, $token) = @_;
  my $h = sha256_hex("gdr-eval-record-1|uuid|$run|$token");
  return substr($h, 0, 8) . '-' . substr($h, 8, 4) . '-4' . substr($h, 13, 3) . '-8' . substr($h, 17, 3) . '-' . substr($h, 20, 12);
}

# Shapes of an IPv4 address and of a host name (no name of a site is held here). An address that stands inside a longer name, path or version
# (a letter, digit, underscore, dot, slash or hyphen directly before it, or a letter, digit, underscore or hyphen, or a dot and a digit, after
# it) is not one.
my $OCTET = qr/(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/;
my $IP_RE = qr/(?<![A-Za-z0-9_.\/-])($OCTET(?:\.$OCTET){3})(?![A-Za-z0-9_-]|\.[0-9])/;
my $HOST_RE = qr/(?<![A-Za-z0-9_.-])((?:[A-Za-z0-9][A-Za-z0-9-]*\.)+(?:com|net|org|edu|gov|io|science|internal|local|lan|corp|intranet))(?![A-Za-z0-9_-])/i;
# public hosts that a record may name (a host or any host below it)
my $HOST_ALLOWED = qr/(?:^|\.)(?:github\.com|github\.io|githubusercontent\.com|anthropic\.com|r-project\.org|bioconductor\.org|w3\.org|opensource\.org|example\.(?:com|org|net)|invalid)$/;
sub ip_allowed { my ($ip) = @_; return ($ip =~ /^127\./ || $ip eq '0.0.0.0' || $ip =~ /^(?:192\.0\.2|198\.51\.100|203\.0\.113)\./) ? 1 : 0; }
sub host_allowed { my ($h) = @_; return (lc($h) =~ $HOST_ALLOWED) ? 1 : 0; }

sub read_rules {
  my ($file) = @_;
  open(my $fh, '<', $file) or do { print STDERR "export_record: cannot read the rules file $file\n"; exit 2; };
  my @rules;
  my $ln = 0;
  while (my $l = <$fh>) {
    $ln++;
    chomp $l;
    next if $l =~ /^\s*(#|$)/;
    my ($id, $kind, $pat, $rep) = split /\t/, $l, 4;
    if (!defined $rep || ($kind ne 'literal' && $kind ne 'word' && $kind ne 'regex') || $id eq '' || $pat eq '') {
      print STDERR "export_record: $file:$ln: a rule has four tab separated fields (id, literal, word or regex, pattern, replacement)\n";
      exit 2;
    }
    my $re = eval { $kind eq 'literal' ? qr/\Q$pat\E/ : $kind eq 'word' ? qr/(?<![A-Za-z0-9])\Q$pat\E(?![A-Za-z0-9])/ : qr/$pat/ };
    if (!defined $re) { print STDERR "export_record: $file:$ln: the pattern of rule $id is not a regular expression\n"; exit 2; }
    push @rules, { id => $id, re => $re, rep => $rep, literal => ($kind ne 'regex') };
  }
  close $fh;
  return @rules;
}

# apply one rule to the text; the replacement is expanded with the groups of the match
sub apply_rule {
  my ($textref, $rule) = @_;
  my $rep = $rule->{rep};
  if ($rule->{literal} || $rep !~ /\\[1-9]/) {
    my $n = ($$textref =~ s/$rule->{re}/$rep/g);
    return $n || 0;
  }
  my $n = ($$textref =~ s/$rule->{re}/ my @g = ($1, $2, $3, $4, $5, $6, $7, $8, $9); (my $r = $rep) =~ s{\\([1-9])}{ defined $g[$1 - 1] ? $g[$1 - 1] : '' }ge; $r /ge);
  return $n || 0;
}

sub text_mode {
  my @args = @_;
  my ($run, $counts, @rule_files);
  while (@args) {
    my $a = shift @args;
    if ($a eq '--run') { $run = shift @args; }
    elsif ($a eq '--rules') { push @rule_files, shift @args; }
    elsif ($a eq '--counts') { $counts = shift @args; }
    else { usage(); }
  }
  usage() unless defined $run && length $run;
  my @rules = map { read_rules($_) } @rule_files;
  binmode STDIN;
  binmode STDOUT;
  my $t = do { local $/; my $x = <STDIN>; defined $x ? $x : '' };
  my %count;

  for my $r (@rules) { my $n = apply_rule(\$t, $r); $count{$r->{id}} += $n if $n; }

  my $n;
  # random names of the cell and of the configuration folder: the form of the folder name, and the form inside the name of a project folder
  $n = ($t =~ s/(sandbox-[0-9]+-)([ck])-([A-Za-z0-9]{12})(?![A-Za-z0-9])/$1 . $2 . '-' . pseudonym('cell', $run, $2 . $3, 12)/ge);
  $count{cell} += $n if $n;
  $n = ($t =~ s/(?<![A-Za-z0-9])([ck])\.([A-Za-z0-9]{12})(?![A-Za-z0-9])/$1 . '.' . pseudonym('cell', $run, $1 . $2, 12)/ge);
  $count{cell} += $n if $n;
  # a name that an excerpt of fixed length cut short, directly below the sandbox base: the pseudonym of the characters that are present
  $n = ($t =~ s/(gdr-eval-sandbox-[0-9]+\/)([ck])\.([A-Za-z0-9]{4,11})(?![A-Za-z0-9])/$1 . $2 . '.' . pseudonym('cell_prefix', $run, $2 . $3, length $3)/ge);
  $count{cell} += $n if $n;
  $n = ($t =~ s/(gdr-eval-sandbox-)[0-9]+/${1}0000000/g);
  $count{sandbox_id} += $n if $n;
  # the module list of the software environment and its summary in the label
  $n = ($t =~ s/("modules"\s*:\s*)\[[^\]]*\]/$1\[\]/g);
  $count{modules} += $n if $n;
  $n = ($t =~ s/; [0-9]+ modules \(first [^)]*\)/; site modules not published/g);
  $count{modules} += $n if $n;
  # identifiers
  $n = ($t =~ s/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/pseudo_uuid($run, lc $&)/ge);
  $count{uuid} += $n if $n;
  $n = ($t =~ s/\b((?:toolu|msg|req)(?:_[a-z]+)?)_([A-Za-z0-9]{10,})((?:-[A-Za-z0-9]+)?)/$1 . '_' . pseudonym('pid', $run, $1 . $2 . $3, length $2) . $3/ge);
  $count{provider_id} += $n if $n;
  $n = ($t =~ s/("(?:task_id|run_id)":\s*")([^"]+)(")/
        my ($p, $v, $q) = ($1, $2, $3);
        my $new = $v =~ m{^([A-Za-z0-9]+)-([A-Za-z0-9]+)$}
                  ? do { my ($l1, $l2) = (length $1, length $2); my $s = pseudonym('key', $run, $v, $l1 + $l2); substr($s, 0, $l1) . '-' . substr($s, $l1) }
                  : pseudonym('key', $run, $v, length $v);
        $p . $new . $q/gex);
  $count{task_key} += $n if $n;
  $n = ($t =~ s/("signature":\s*")[^"]*(")/$1$2/g);
  $count{signature} += $n if $n;
  # addresses and host names of machines (shapes only)
  $n = 0;
  $t =~ s/$IP_RE/ ip_allowed($1) ? $1 : do { $n++; '192.0.2.1' } /ge;
  $count{ip_address} += $n if $n;
  $n = 0;
  $t =~ s/$HOST_RE/ host_allowed($1) ? $1 : do { $n++; 'host.invalid' } /ge;
  $count{host_name} += $n if $n;

  print $t;
  if (defined $counts && %count) {
    open(my $cf, '>>', $counts) or do { print STDERR "export_record: cannot append to $counts\n"; exit 2; };
    print $cf "$_\t$count{$_}\n" for sort keys %count;
    close $cf;
  }
  exit 0;
}

# patterns of the scan that need no information of the caller
my @SCAN = (
  ['home_path',        qr#/home/(?!evaluser\b)#],
  ['mac_home',         qr#/Users/#],
  ['root_home',        qr#/root/#],
  ['scratch',          qr#/scratch/#],
  ['email',            qr#[A-Za-z0-9._%+-]+\@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}#],
  ['credential_shape', qr#(?:^|[^A-Za-z0-9])(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|(?:AKIA|ASIA)[0-9A-Z]{16}|ya29\.[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{35})|-----BEGIN [A-Z ]*PRIVATE KEY-----|[Aa]uthorization:\s*(?:[Bb]earer|[Bb]asic|[Tt]oken|[Dd]igest)\s+[A-Za-z0-9._~+/=-]{8,}|[Bb]earer\s+[A-Za-z0-9._~+/=-]{20,}#],
  ['ip_address',       sub { my $l = shift; while ($l =~ /$IP_RE/g) { return 1 unless ip_allowed($1); } return 0; }],
  ['host_name',        sub { my $l = shift; while ($l =~ /$HOST_RE/g) { return 1 unless host_allowed($1); } return 0; }],
  # a bare "token" is no secret name: it is a key of the findings of the escape search
  ['credential_name',  qr#(?i:(?:(?:[a-z0-9]+_)?(?:api_?key|secret(?:_key)?|passw(?:or)?d|access_key)|[a-z0-9]+_token)["']?\s*=\s*["']?[a-z0-9+/_.~-]{8,}(?:["' ;,)}]|$))|(?i:["'](?:(?:[a-z0-9]+_)?(?:api_?key|secret(?:_key)?|passw(?:or)?d|access_key)|[a-z0-9]+_token)["']\s*:\s*"[a-z0-9+/_.~-]{8,}")#],
);

# does the pattern of the scan (a regular expression or a function) match the text?
sub scan_hit { my ($pat, $text) = @_; return ref($pat) eq 'CODE' ? $pat->($text) : ($text =~ $pat); }

sub scan_mode {
  my @args = @_;
  my $dir = shift @args;
  usage() unless defined $dir && -d $dir;
  my (@forbid, @words, @texts);
  my $max_bytes = 1048576;
  while (@args) {
    my $a = shift @args;
    if ($a eq '--forbid') { my $p = shift @args; my $re = eval { qr/$p/ }; if (!defined $re) { print STDERR "export_record: the --forbid expression is not a Perl regular expression\n"; exit 2; } push @forbid, $re; }
    elsif ($a eq '--forbid-words') { my $w = shift @args; push @words, qr/(?<![A-Za-z0-9_])\Q$w\E(?![A-Za-z0-9_])/ if defined $w && length $w; }
    elsif ($a eq '--forbid-text') { my $w = shift @args; push @texts, qr/\Q$w\E/ if defined $w && length $w; }
    elsif ($a eq '--max-bytes') { $max_bytes = shift @args; }
    else { usage(); }
  }
  my @named = ((map { ['forbidden_expression', $_] } @forbid), (map { ['forbidden_word', $_] } @words), (map { ['forbidden_text', $_] } @texts));
  my @files;
  my $walk;
  $walk = sub {
    my ($d) = @_;
    opendir(my $dh, $d) or do { print STDERR "export_record: cannot read $d\n"; exit 2; };
    my @e = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
    closedir $dh;
    for my $e (@e) {
      my $p = "$d/$e";
      if (-d $p && !-l $p) { $walk->($p); } else { push @files, $p; }
    }
  };
  $walk->($dir);
  my $found = 0;
  my $report = sub {
    my ($id, $rel, $line) = @_;
    $found++;
    print "export_record: forbidden pattern $id in $rel" . (defined $line ? ":$line" : '') . "\n" if $found <= 20;
  };
  for my $p (@files) {
    (my $rel = $p) =~ s{^\Q$dir\E/}{};
    for my $s (@SCAN, @named) { if (scan_hit($s->[1], $rel)) { $report->($s->[0], $rel, undef); last; } }
    if (-l $p) { $report->('symbolic_link', $rel, undef); next; }
    my $size = -s $p;
    $report->('file_too_large', $rel, undef) if $size > $max_bytes;
    open(my $fh, '<', $p) or do { print STDERR "export_record: cannot read $p\n"; exit 2; };
    binmode $fh;
    my $raw = do { local $/; <$fh> };
    close $fh;
    $raw = '' unless defined $raw;
    if ($raw =~ /\0/) { $report->('nul_byte', $rel, undef); next; }
    my $copy = $raw;
    if (!defined eval { Encode::decode('UTF-8', $copy, Encode::FB_CROAK); 1 }) { $report->('not_utf8', $rel, undef); next; }
    my $ln = 0;
    for my $l (split /\n/, $raw, -1) {
      $ln++;
      for my $s (@SCAN, @named) { if (scan_hit($s->[1], $l)) { $report->($s->[0], $rel, $ln); } }
    }
  }
  exit($found ? 3 : 0);
}

my $mode = shift @ARGV;
usage() unless defined $mode;
if ($mode eq 'text') { text_mode(@ARGV); }
elsif ($mode eq 'scan') { scan_mode(@ARGV); }
else { usage(); }
