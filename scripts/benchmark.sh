#!/bin/bash
set -euo pipefail

# Repeatable TinyFlow baseline benchmark.
# Usage: scripts/benchmark.sh
# Environment overrides:
#   BLOOD_BIN      Blood compiler path (default: ~/.blood/bin/blood)
#   BENCH_RUNS     repeated runs per fixture (default: 5)
#   BENCH_PHRASES  number of synthetic phrases to use (1..5, default: 5)
#
# This script runs tests/build/smoke (which updates existing dist/ build
# artifacts), measures artifact sizes, then benchmarks cold CLI and warm
# in-process transcription on synthetic speech generated in a temp dir.
# All temporary harnesses, audio, and logs stay in a mktemp directory.

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

blood="${BLOOD_BIN:-$HOME/.blood/bin/blood}"
if [[ ! -x "$blood" ]]; then
    blood="$(command -v blood || true)"
fi
if [[ -z "$blood" || ! -x "$blood" ]]; then
    echo "Blood compiler not found. Set BLOOD_BIN or install ~/.blood/bin/blood." >&2
    exit 1
fi

runs="${BENCH_RUNS:-5}"
max_phrases="${BENCH_PHRASES:-5}"
if ! [[ "$runs" =~ ^[1-9][0-9]*$ ]]; then
    echo "BENCH_RUNS must be a positive integer." >&2
    exit 1
fi
if ! [[ "$max_phrases" =~ ^[1-9][0-9]*$ ]] || (( max_phrases > 5 )); then
    echo "BENCH_PHRASES must be between 1 and 5." >&2
    exit 1
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tinyflow-benchmark.XXXXXX")"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

app="$root/dist/TinyFlow.app"
bin="$app/Contents/MacOS/TinyFlow"
cache="$root/.build/tinyasr"
failures=0

section() {
    printf '\n== %s ==\n' "$1"
}

# Run a command with /usr/bin/time -p, print its output, status, and timing.
run_step() {
    local name="$1"
    shift
    local log="$tmp/step.log"
    local rc=0
    printf -- '--- %s: %s\n' "$name" "$*"
    /usr/bin/time -p "$@" >"$log" 2>&1 || rc=$?
    local real user sys
    real="$(awk '/^real /{v=$2} END{print v}' "$log")"
    user="$(awk '/^user /{v=$2} END{print v}' "$log")"
    sys="$(awk '/^sys /{v=$2} END{print v}' "$log")"
    grep -vE '^(real|user|sys) [0-9]' "$log" | sed 's/^/  /' || true
    if (( rc == 0 )); then
        printf 'RESULT %s: PASS real=%ss user=%ss sys=%ss\n' "$name" "${real:-?}" "${user:-?}" "${sys:-?}"
    else
        printf 'RESULT %s: FAIL rc=%s real=%ss user=%ss sys=%ss\n' "$name" "$rc" "${real:-?}" "${user:-?}" "${sys:-?}"
        failures=$((failures + 1))
    fi
}

section "Environment"
printf 'commit: %s\n' "$(git rev-parse HEAD 2>/dev/null || echo unknown)"
printf 'branch: %s\n' "$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
printf 'macOS: %s\n' "$(sw_vers -productVersion 2>/dev/null || echo unknown) ($(sw_vers -buildVersion 2>/dev/null || echo unknown))"
printf 'kernel: %s\n' "$(uname -srm)"
printf 'chip: %s\n' "$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo unknown)"
printf 'arch: %s\n' "$(uname -m)"
printf 'blood: %s\n' "$("$blood" --version 2>&1 | head -n 1)"
printf 'git status at start:\n'
git status --porcelain 2>/dev/null | sed 's/^/  /' || true
if [[ -d .build ]]; then
    printf 'build cache before run: .build present'
    if [[ -f "$cache/libtinyasr.a" ]]; then
        printf '; .build/tinyasr/libtinyasr.a present (mtime %s)' "$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$cache/libtinyasr.a")"
    fi
    printf '\n'
else
    printf 'build cache before run: .build absent\n'
fi

section "Tests, build, and smoke"
run_step "blood test" "$blood" test
run_step "build" "$root/scripts/build.sh"
run_step "smoke" "$root/scripts/smoke.sh"

section "Artifact sizes"
if [[ ! -x "$bin" ]]; then
    echo "FAIL: missing built binary: $bin" >&2
    failures=$((failures + 1))
else
    printf 'app du -sh: %s\n' "$(du -sh "$app" | awk '{print $1}')"
    app_kb="$(du -sk "$app" | awk '{print $1}')"
    app_files="$(find "$app" -type f -exec stat -f '%z' {} \; | awk '{s+=$1} END{printf "%.0f", s}')"
    printf 'app du -sk: %s KiB (%s bytes allocated)\n' "$app_kb" "$((app_kb * 1024))"
    printf 'app sum of regular file sizes: %s bytes (%.2f MiB)\n' "$app_files" "$(awk -v b="$app_files" 'BEGIN{printf "%.2f", b/1048576}')"

    size_row() {
        local label="$1" path="$2"
        if [[ ! -f "$path" ]]; then
            printf '%-42s MISSING (%s)\n' "$label" "$path"
            failures=$((failures + 1))
            return
        fi
        local bytes
        bytes="$(stat -f '%z' "$path")"
        printf '%-42s %12s bytes  %8.2f MiB  %s\n' "$label" "$bytes" "$(awk -v b="$bytes" 'BEGIN{printf "%.2f", b/1048576}')" "$path"
    }
    size_row "TinyFlow-0.2.0-macos-arm64.zip" "$root/dist/TinyFlow-0.2.0-macos-arm64.zip"
    size_row "TinyFlow-0.2.0-macos-arm64.dmg" "$root/dist/TinyFlow-0.2.0-macos-arm64.dmg"
    size_row "TinyFlow.icns" "$app/Contents/Resources/TinyFlow.icns"
    size_row "en.bin (build cache, not bundled)" "$root/.build/tinyasr/en.bin"
    size_row "silero_vad.onnx" "$app/Contents/Resources/silero_vad.onnx"
    size_row "TinyFlow binary" "$app/Contents/MacOS/TinyFlow"
fi

section "Synthetic fixtures"
phrases=(
    "Hello, this is a quick dictation smoke test."
    "The quick brown fox jumps over the lazy dog."
    "Please remind me to call the dentist tomorrow morning at nine o'clock."
    "Open the settings window and check the microphone permissions."
    "TinyFlow transcribes speech entirely on this Mac without sending audio to a server, and it should remain accurate for both short notes and longer sentences."
)
printf 'fixtures: %s, runs per fixture: %s\n' "$max_phrases" "$runs"
for ((i = 0; i < max_phrases; i++)); do
    aiff="$tmp/fixture_$i.aiff"
    wav="$tmp/fixture_$i.wav"
    say -o "$aiff" "${phrases[$i]}"
    afconvert -f WAVE -d LEI16@16000 -c 1 "$aiff" "$wav"
    printf 'fixture %d: %s\n' "$i" "${phrases[$i]}"
done

if [[ ! -x "$bin" ]]; then
    echo "Skipping transcription measurements: binary missing." >&2
    exit 1
fi

section "Cold CLI transcription (fresh process per run)"
model="$root/.build/tinyasr/en.bin"
cold_tsv="$tmp/cold_cli.tsv"
: > "$cold_tsv"
rss_tsv="$tmp/rss.tsv"
: > "$rss_tsv"
for ((i = 0; i < max_phrases; i++)); do
    wav="$tmp/fixture_$i.wav"
    transcript="$tmp/cli_transcript_$i.txt"
    # High-resolution wall time around fork/exec + process exit.
    perl -MTime::HiRes=time -e '
        my ($fixture, $runs, $bin, $wav, $model, $outpath, $tsv) = @ARGV;
        open(my $tsv_fh, ">>", $tsv) or die $!;
        for my $r (1 .. $runs) {
            my $t0 = time;
            open(my $fh, "-|", $bin, "--transcribe", $wav, "--model", $model) or die $!;
            local $/;
            my $out = <$fh>;
            close $fh;
            my $rc = $? >> 8;
            my $dt = time - $t0;
            die "transcription failed rc=$rc" if $rc != 0;
            if ($r == 1) {
                open(my $ofh, ">", $outpath) or die $!;
                print $ofh defined($out) ? $out : "";
                close $ofh;
            }
            printf $tsv_fh "%d\t%d\t%.6f\n", $fixture, $r, $dt;
        }
        close $tsv_fh;
    ' "$i" "$runs" "$bin" "$wav" "$model" "$transcript" "$cold_tsv"
    # Peak RSS via /usr/bin/time -l for one cold run.
    rss_log="$tmp/rss_$i.log"
    /usr/bin/time -l "$bin" --transcribe "$wav" --model "$model" >/dev/null 2>"$rss_log"
    rss_bytes="$(awk '/maximum resident set size/{print $1}' "$rss_log" | tail -n 1)"
    printf '%d\t%s\n' "$i" "${rss_bytes:-0}" >> "$rss_tsv"
    printf 'fixture %d transcript: %s\n' "$i" "$(tr '\n' ' ' < "$transcript" | sed 's/[[:space:]]*$//')"
done

section "Warm in-process transcription (tf_asr_transcribe_pcm)"
harness="$tmp/asr_harness"
cat > "$tmp/asr_harness.m" <<'OBJC'
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>

int32_t tf_asr_preload(const char *model_path);
int32_t tf_asr_transcribe_pcm(const char *model_path, const char *language,
                              const char * _Nullable context, const float *samples,
                              size_t sample_count, uint8_t *out, size_t capacity);

static double mono_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static int read_wav_pcm16(const char *path, float **out_samples, size_t *out_count) {
    FILE *f = fopen(path, "rb");
    if (!f) return -1;
    if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return -1; }
    long size = ftell(f);
    if (size < 44) { fclose(f); return -1; }
    if (fseek(f, 0, SEEK_SET) != 0) { fclose(f); return -1; }
    unsigned char *buf = malloc((size_t)size);
    if (!buf) { fclose(f); return -1; }
    if (fread(buf, 1, (size_t)size, f) != (size_t)size) { free(buf); fclose(f); return -1; }
    fclose(f);
    if (memcmp(buf, "RIFF", 4) != 0 || memcmp(buf + 8, "WAVE", 4) != 0) {
        free(buf); return -1;
    }
    int fmt_ok = 0;
    const unsigned char *data = NULL;
    uint32_t data_size = 0;
    size_t pos = 12;
    while (pos + 8 <= (size_t)size) {
        uint32_t chunk_size = (uint32_t)buf[pos + 4] |
                              ((uint32_t)buf[pos + 5] << 8) |
                              ((uint32_t)buf[pos + 6] << 16) |
                              ((uint32_t)buf[pos + 7] << 24);
        const unsigned char *body = buf + pos + 8;
        if (pos + 8 + chunk_size > (size_t)size) break;
        if (memcmp(buf + pos, "fmt ", 4) == 0 && chunk_size >= 16) {
            uint16_t format = (uint16_t)(body[0] | (body[1] << 8));
            uint16_t channels = (uint16_t)(body[2] | (body[3] << 8));
            uint32_t rate = (uint32_t)body[4] | ((uint32_t)body[5] << 8) |
                            ((uint32_t)body[6] << 16) | ((uint32_t)body[7] << 24);
            uint16_t bits = (uint16_t)(body[14] | (body[15] << 8));
            fmt_ok = (format == 1 && channels == 1 && rate == 16000 && bits == 16);
        } else if (memcmp(buf + pos, "data", 4) == 0) {
            data = body;
            data_size = chunk_size;
        }
        pos += 8 + chunk_size + (chunk_size & 1u);
    }
    if (!fmt_ok || data == NULL) { free(buf); return -1; }
    size_t frames = data_size / 2u;
    float *samples = malloc(frames * sizeof(float));
    if (!samples) { free(buf); return -1; }
    for (size_t i = 0; i < frames; i++) {
        int16_t s = (int16_t)(data[i * 2] | (data[i * 2 + 1] << 8));
        samples[i] = (float)s / 32768.0f;
    }
    free(buf);
    *out_samples = samples;
    *out_count = frames;
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 6) {
            fprintf(stderr, "usage: %s <model> <language> <runs> <wav> <transcript_out> [preload]\n", argv[0]);
            return 2;
        }
        const char *model = argv[1];
        const char *language = argv[2];
        int runs = atoi(argv[3]);
        const char *wav = argv[4];
        const char *outpath = argv[5];
        int preload_mode = (argc >= 7 && strcmp(argv[6], "preload") == 0);

        float *samples = NULL;
        size_t count = 0;
        if (read_wav_pcm16(wav, &samples, &count) != 0) {
            fprintf(stderr, "failed to read wav: %s\n", wav);
            return 1;
        }
        uint8_t *out = malloc(256u * 1024u);
        if (!out) { free(samples); return 1; }

        if (preload_mode) {
            double p0 = mono_sec();
            int32_t preload_rc = tf_asr_preload(model);
            double preload_dt = mono_sec() - p0;
            if (preload_rc != 0) {
                fprintf(stderr, "preload failed code %d\n", preload_rc);
                free(out); free(samples);
                return 1;
            }
            double r0 = mono_sec();
            int32_t bytes = tf_asr_transcribe_pcm(model, language, NULL, samples, count, out, 256u * 1024u);
            double release_dt = mono_sec() - r0;
            if (bytes < 0) {
                fprintf(stderr, "transcription failed code %d\n", bytes);
                free(out); free(samples);
                return 1;
            }
            if (outpath != NULL) {
                FILE *of = fopen(outpath, "wb");
                if (of) {
                    if (bytes > 0) fwrite(out, 1, (size_t)bytes, of);
                    fclose(of);
                }
            }
            printf("preload\t%.6f\n", preload_dt);
            printf("release\t%.6f\n", release_dt);
            free(out);
            free(samples);
            return 0;
        }

        for (int r = 1; r <= runs + 1; r++) {
            double t0 = mono_sec();
            int32_t bytes = tf_asr_transcribe_pcm(model, language, NULL, samples, count, out, 256u * 1024u);
            double dt = mono_sec() - t0;
            if (bytes < 0) {
                fprintf(stderr, "transcription failed code %d\n", bytes);
                free(out); free(samples);
                return 1;
            }
            if (r == 1 && outpath != NULL) {
                FILE *of = fopen(outpath, "wb");
                if (of) {
                    if (bytes > 0) fwrite(out, 1, (size_t)bytes, of);
                    fclose(of);
                }
            }
            if (r == 1) {
                printf("first\t%.6f\n", dt);
            } else {
                printf("warm\t%.6f\n", dt);
            }
        }
        free(out);
        free(samples);
    }
    return 0;
}
OBJC

xcrun clang -arch arm64 -mmacosx-version-min=15.0 -O2 -fobjc-arc \
    -I "$root/include" -I "$root/native" -I "$cache/include" \
    "$tmp/asr_harness.m" "$root/native/asr.m" "$cache/libtinyasr.a" \
    -framework Foundation -framework AudioToolbox -framework CoreFoundation \
    -framework CoreAudio -framework AppKit -framework AVFoundation \
    -framework ApplicationServices -framework Carbon -framework CoreGraphics \
    -framework CoreMedia -framework QuartzCore -lz \
    -o "$harness"

warm_tsv="$tmp/warm.tsv"
: > "$warm_tsv"
for ((i = 0; i < max_phrases; i++)); do
    wav="$tmp/fixture_$i.wav"
    warm_transcript="$tmp/warm_transcript_$i.txt"
    "$harness" "$model" "en" "$runs" "$wav" "$warm_transcript" > "$tmp/harness_$i.txt"
    first="$(awk '$1=="first"{print $2}' "$tmp/harness_$i.txt")"
    printf '%d\t%s\t' "$i" "$first" >> "$warm_tsv"
    awk '$1=="warm"{printf "%s\t", $2}' "$tmp/harness_$i.txt" >> "$warm_tsv"
    printf '\n' >> "$warm_tsv"
    warm_text="$(tr '\n' ' ' < "$warm_transcript" | sed 's/[[:space:]]*$//')"
    cli_text="$(tr '\n' ' ' < "$tmp/cli_transcript_$i.txt" | sed 's/[[:space:]]*$//')"
    if [[ "$warm_text" != "$cli_text" ]]; then
        printf 'NOTE fixture %d warm/CLI transcripts differ\n' "$i"
    fi
    printf 'fixture %d first_call=%.1f ms warm_calls=%s\n' "$i" \
        "$(awk -v s="$first" 'BEGIN{printf "%.1f", s*1000}')" \
        "$(awk '$1=="warm"{printf "%.1f ", $2*1000}' "$tmp/harness_$i.txt")"
done

section "Preloaded in-process transcription (tf_asr_preload then tf_asr_transcribe_pcm)"
preload_tsv="$tmp/preload.tsv"
: > "$preload_tsv"
preload_mismatches=0
for ((i = 0; i < max_phrases; i++)); do
    wav="$tmp/fixture_$i.wav"
    preload_transcript="$tmp/preload_transcript_$i.txt"
    for ((r = 1; r <= runs; r++)); do
        "$harness" "$model" "en" 1 "$wav" "$preload_transcript" preload > "$tmp/preload_${i}_${r}.txt"
        preload_s="$(awk '$1=="preload"{print $2}' "$tmp/preload_${i}_${r}.txt")"
        release_s="$(awk '$1=="release"{print $2}' "$tmp/preload_${i}_${r}.txt")"
        printf '%d\t%d\t%s\t%s\n' "$i" "$r" "$preload_s" "$release_s" >> "$preload_tsv"
    done
    preload_text="$(tr '\n' ' ' < "$preload_transcript" | sed 's/[[:space:]]*$//')"
    cli_text="$(tr '\n' ' ' < "$tmp/cli_transcript_$i.txt" | sed 's/[[:space:]]*$//')"
    if [[ "$preload_text" != "$cli_text" ]]; then
        preload_mismatches=$((preload_mismatches + 1))
        printf 'NOTE fixture %d preload/CLI transcripts differ\n' "$i"
    fi
    printf 'fixture %d preload_ms=%s release_ms=%s transcript_match=%s\n' "$i" \
        "$(awk -v f="$i" '$1==f{printf "%.1f ", $3*1000}' "$preload_tsv")" \
        "$(awk -v f="$i" '$1==f{printf "%.1f ", $4*1000}' "$preload_tsv")" \
        "$([[ "$preload_text" == "$cli_text" ]] && echo yes || echo no)"
done
if (( preload_mismatches > 0 )); then
    printf 'WARNING: %d fixture(s) had preload/CLI transcript differences\n' "$preload_mismatches"
else
    printf 'Preload-path transcripts matched CLI transcripts on all %d fixtures.\n' "$max_phrases"
fi

section "Latency summary (ms; p50 median, p95 nearest-rank)"
cat > "$tmp/stats.pl" <<'PERL'
use strict;
use warnings;

sub percentile {
    my ($values_ref, $p) = @_;
    my @s = sort { $a <=> $b } @$values_ref;
    my $n = scalar @s;
    return undef unless $n;
    my $idx = int($p * $n + 0.999999) - 1; # nearest-rank
    $idx = 0 if $idx < 0;
    $idx = $n - 1 if $idx >= $n;
    return $s[$idx];
}
sub median { return percentile($_[0], 0.5); }

my ($cold_tsv, $warm_tsv, $rss_tsv) = @ARGV;
my %cold;
open(my $cf, "<", $cold_tsv) or die $!;
while (<$cf>) {
    chomp;
    my ($f, $r, $s) = split /\t/;
    push @{$cold{$f}}, $s + 0;
}
close $cf;

my %first;
my %warm;
open(my $wf, "<", $warm_tsv) or die $!;
while (<$wf>) {
    chomp;
    my @cols = split /\t/;
    my $f = shift @cols;
    $first{$f} = shift(@cols) + 0;
    @cols = grep { $_ ne "" } @cols;
    $warm{$f} = [ map { $_ + 0 } @cols ];
}
close $wf;

my %rss;
open(my $rf, "<", $rss_tsv) or die $!;
while (<$rf>) {
    chomp;
    my ($f, $b) = split /\t/;
    $rss{$f} = $b + 0;
}
close $rf;

print "fixture | cold_cli p50 | cold_cli p95 | first_call_ms | warm p50 | warm p95 | peak_rss_mib\n";
for my $f (sort { $a <=> $b } keys %cold) {
    my $cp50 = median($cold{$f}) * 1000;
    my $cp95 = percentile($cold{$f}, 0.95) * 1000;
    my $wp50 = median($warm{$f}) * 1000;
    my $wp95 = percentile($warm{$f}, 0.95) * 1000;
    printf "%-7s | %12.1f | %12.1f | %13.1f | %8.1f | %8.1f | %12.1f\n",
        $f, $cp50, $cp95, $first{$f} * 1000, $wp50, $wp95, $rss{$f} / 1048576.0;
}
PERL
perl "$tmp/stats.pl" "$cold_tsv" "$warm_tsv" "$rss_tsv"

cat > "$tmp/preload_stats.pl" <<'PERL'
use strict;
use warnings;

sub percentile {
    my ($values_ref, $p) = @_;
    my @s = sort { $a <=> $b } @$values_ref;
    my $n = scalar @s;
    return undef unless $n;
    my $idx = int($p * $n + 0.999999) - 1;
    $idx = 0 if $idx < 0;
    $idx = $n - 1 if $idx >= $n;
    return $s[$idx];
}
sub median { return percentile($_[0], 0.5); }

my ($preload_tsv, $warm_tsv) = @ARGV;
my %first;
open(my $wf, "<", $warm_tsv) or die $!;
while (<$wf>) {
    chomp;
    my @cols = split /\t/;
    my $f = shift @cols;
    $first{$f} = shift(@cols) + 0;
}
close $wf;

my (%preload, %release, @all_preload, @all_release, @all_first);
open(my $pf, "<", $preload_tsv) or die $!;
while (<$pf>) {
    chomp;
    my ($f, $r, $preload_s, $release_s) = split /\t/;
    push @{$preload{$f}}, $preload_s + 0;
    push @{$release{$f}}, $release_s + 0;
    push @all_preload, $preload_s + 0;
    push @all_release, $release_s + 0;
}
close $pf;
@all_first = map { $first{$_} } sort { $a <=> $b } keys %first;

print "fixture | preload p50 | preload p95 | release p50 | release p95 | baseline first_call | release vs baseline\n";
for my $f (sort { $a <=> $b } keys %preload) {
    my $pp50 = median($preload{$f}) * 1000;
    my $pp95 = percentile($preload{$f}, 0.95) * 1000;
    my $rp50 = median($release{$f}) * 1000;
    my $rp95 = percentile($release{$f}, 0.95) * 1000;
    my $base = $first{$f} * 1000;
    my $delta = $base > 0 ? ($rp50 - $base) / $base * 100 : 0;
    printf "%-7s | %11.1f | %11.1f | %11.1f | %11.1f | %19.1f | %+6.1f%%\n",
        $f, $pp50, $pp95, $rp50, $rp95, $base, $delta;
}
my $op50 = median(\@all_preload) * 1000;
my $op95 = percentile(\@all_preload, 0.95) * 1000;
my $or50 = median(\@all_release) * 1000;
my $or95 = percentile(\@all_release, 0.95) * 1000;
my $obase = median(\@all_first) * 1000;
printf "%-7s | %11.1f | %11.1f | %11.1f | %11.1f | %19.1f | %+6.1f%%\n",
    "overall", $op50, $op95, $or50, $or95, $obase,
    $obase > 0 ? ($or50 - $obase) / $obase * 100 : 0;
print "preload = tf_asr_preload call time (model load into cache, no decode); release = tf_asr_transcribe_pcm after preload completed; baseline first_call = fresh-process first tf_asr_transcribe_pcm (includes model load + decode).\n";
PERL
perl "$tmp/preload_stats.pl" "$preload_tsv" "$warm_tsv"

section "Accuracy (WER/CER against synthetic fixtures)"
cat > "$tmp/accuracy.pl" <<'PERL'
use strict;
use warnings;

my ($count, $phrase_file, $transcript_prefix) = @ARGV;
open(my $pf, "<", $phrase_file) or die $!;
my @refs = <$pf>;
close $pf;
chomp @refs;

sub normalize {
    my ($text) = @_;
    $text = lc($text // "");
    $text =~ s/[^a-z0-9]+/ /g;
    $text =~ s/^\s+|\s+$//g;
    return $text;
}

sub edit_distance {
    my ($a, $b) = @_;
    my @x = @$a;
    my @y = @$b;
    my ($n, $m) = (scalar @x, scalar @y);
    my @prev = (0 .. $m);
    for my $i (1 .. $n) {
        my @cur = ($i);
        for my $j (1 .. $m) {
            my $cost = ($x[$i - 1] eq $y[$j - 1]) ? 0 : 1;
            my $del = $prev[$j] + 1;
            my $ins = $cur[$j - 1] + 1;
            my $sub = $prev[$j - 1] + $cost;
            my $best = $del < $ins ? $del : $ins;
            $best = $sub if $sub < $best;
            push @cur, $best;
        }
        @prev = @cur;
    }
    return $prev[$m];
}

my ($total_wer_edits, $total_ref_words, $total_cer_edits, $total_ref_chars) = (0, 0, 0, 0);
print "fixture | WER    | CER    | hypothesis\n";
for my $i (0 .. $count - 1) {
    my $ref_norm = normalize($refs[$i]);
    my $hyp_raw = "";
    open(my $hf, "<", "$transcript_prefix$i.txt") or die $!;
    { local $/; $hyp_raw = <$hf>; }
    close $hf;
    my $hyp_norm = normalize($hyp_raw);
    my @ref_words = split / /, $ref_norm;
    my @hyp_words = split / /, $hyp_norm;
    my $wer_edits = edit_distance(\@ref_words, \@hyp_words);
    my $wer = @ref_words ? $wer_edits / scalar(@ref_words) : 0;
    my $ref_chars = join("", @ref_words);
    my $hyp_chars = join("", @hyp_words);
    my @rc = split //, $ref_chars;
    my @hc = split //, $hyp_chars;
    my $cer_edits = edit_distance(\@rc, \@hc);
    my $cer = @rc ? $cer_edits / scalar(@rc) : 0;
    $total_wer_edits += $wer_edits;
    $total_ref_words += scalar @ref_words;
    $total_cer_edits += $cer_edits;
    $total_ref_chars += scalar @rc;
    $hyp_norm =~ s/\s+$//;
    printf "%-7d | %5.1f%% | %5.1f%% | %s\n", $i, $wer * 100, $cer * 100, $hyp_norm;
}
printf "overall | %5.1f%% | %5.1f%% | %d word edits / %d ref words; %d char edits / %d ref chars\n",
    $total_ref_words ? 100 * $total_wer_edits / $total_ref_words : 0,
    $total_ref_chars ? 100 * $total_cer_edits / $total_ref_chars : 0,
    $total_wer_edits, $total_ref_words, $total_cer_edits, $total_ref_chars;
PERL
: > "$tmp/phrases.txt"
for ((i = 0; i < max_phrases; i++)); do
    printf '%s\n' "${phrases[$i]}" >> "$tmp/phrases.txt"
done
printf 'normalization: lowercase, non-alphanumeric -> space, collapse/strip whitespace; WER on words, CER on space-free characters\n'
printf 'note: synthetic TTS regression fixtures, not a real-world accuracy claim\n'
perl "$tmp/accuracy.pl" "$max_phrases" "$tmp/phrases.txt" "$tmp/cli_transcript_"
if (( preload_mismatches == 0 )); then
    printf 'Preload-path accuracy: identical to CLI transcripts on all fixtures (WER/CER unchanged).\n'
else
    printf 'Preload-path accuracy: %d fixture transcript difference(s) vs CLI; see notes above.\n' "$preload_mismatches"
fi

section "Summary"
if (( failures > 0 )); then
    printf 'FAILURES: %d\n' "$failures"
    exit 1
fi
printf 'All benchmark steps completed.\n'
