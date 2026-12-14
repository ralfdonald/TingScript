#!/usr/bin/env bash
# Behaviour tests for linux.sh with simulated wget and findmnt (tests/mock).
#
# Usage: tests/run_tests.sh [direct|bash|sh|zsh] [PATTERN]
#   direct  runs ./linux.sh via the shebang (default)
#   bash|sh|zsh  runs "SHELL linux.sh"
#   PATTERN  runs only tests whose name contains PATTERN
set -u
unset TING_BASE_URL

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../linux.sh"
MOCK="$HERE/mock"
RUNNER=${1:-direct}
FILTER=${2:-}

if [ "$RUNNER" = direct ]; then
    RUN=("$SCRIPT")
else
    shell_bin=$(command -v "$RUNNER") || { echo "Shell nicht gefunden: $RUNNER" >&2; exit 1; }
    RUN=("$shell_bin" "$SCRIPT")
fi

# --- Helpers ---------------------------------------------------------------

# setup TBD_CONTENT – new sandbox with a pen at "$SB/media/TING".
# TBD_CONTENT is written with printf %b (\r\n becomes CRLF).
setup() {
    SB=$(mktemp -d)
    MNT="$SB/media/TING"
    TD="$MNT/\$ting"
    mkdir -p "$TD"
    printf '%b' "$1" > "$TD/TBD.TXT"
    LOG="$SB/wget.log"
    : > "$LOG"
    MOCK_FAIL='' MOCK_CORRUPT='' MOCK_SCRIPT='' MOCK_PORTAL='' MOCK_MOUNTS='' MOCK_LABEL_MOUNTS=''
    TEST_PATH="$MOCK:$PATH"
    RUN_DIR=$SB
}

# run [ARG…] – runs the script in the directory $RUN_DIR, sets RC.
# Output goes to $SB/out and $SB/err.
run() {
    (
        cd "$RUN_DIR" &&
        PATH=$TEST_PATH MOCK_LOG=$LOG MOCK_FAIL=$MOCK_FAIL MOCK_CORRUPT=$MOCK_CORRUPT \
        MOCK_SCRIPT=$MOCK_SCRIPT MOCK_PORTAL=$MOCK_PORTAL \
        MOCK_MOUNTS=$MOCK_MOUNTS MOCK_LABEL_MOUNTS=$MOCK_LABEL_MOUNTS \
        "${RUN[@]}" "$@"
    ) > "$SB/out" 2> "$SB/err" < /dev/null
    RC=$?
}

fail() { ERRORS+=("$*"); }

expect_rc() { [ "$RC" -eq "$1" ] || fail "Exitcode $RC statt $1; stderr: $(head -c 300 "$SB/err")"; }

# expect_file PATH CONTENT – file exists with exactly this content (+ newline)
expect_file() {
    printf '%s\n' "$2" | cmp -s - "$1" || fail "${1#"$SB"/}: Inhalt falsch oder Datei fehlt"
}

expect_absent() { [ ! -e "$1" ] || fail "${1#"$SB"/} sollte nicht existieren"; }

# expect_tbd CONTENT – TBD.TXT contains CONTENT byte for byte (printf %b)
expect_tbd() {
    printf '%b' "$1" | cmp -s - "$TD/TBD.TXT" ||
        fail "TBD.TXT ist $(od -An -c "$TD/TBD.TXT" | tr -s ' ')"
}

expect_wget_calls() {
    local n
    n=$(wc -l < "$LOG")
    [ "$n" -eq "$1" ] || fail "wget $n-mal statt $1-mal aufgerufen"
}

expect_log() { grep -qF -- "$1" "$LOG" || fail "keine URL mit '$1' angefragt"; }
expect_err() { grep -qF -- "$1" "$SB/err" || fail "stderr enthält nicht '$1': $(head -c 300 "$SB/err")"; }
expect_out() { grep -qF -- "$1" "$SB/out" || fail "stdout enthält nicht '$1'"; }

# No 0-byte files (except TBD.TXT) and no temp leftovers in the $ting folder
expect_clean_ting() {
    local junk
    junk=$(find "$TD" -type f ! -name TBD.TXT \( -size 0 -o ! \( -name '*_en.txt' \
        -o -name '*_en.png' -o -name '*_en.ouf' -o -name '*_en.script' \) \))
    [ -z "$junk" ] || fail "Reste im \$ting-Ordner: ${junk//"$SB"\//}"
}

# --- Tests -----------------------------------------------------------------

t_normal() {
    setup '00123\r\n00456\r\n00123\r\n'
    run "$MNT"
    expect_rc 0
    expect_file "$TD/00123_en.png" thumb-123
    expect_file "$TD/00123_en.ouf" archive-123
    expect_file "$TD/00456_en.ouf" archive-456
    [ -s "$TD/00123_en.txt" ] || fail "Beschreibung 00123 fehlt"
    expect_tbd ''
    expect_wget_calls 6
    expect_clean_ting
}

# Invocation, pen detection, environment

t_help() {
    setup '00123\r\n'
    run --help
    expect_rc 0
    expect_out 'MOUNTPUNKT'
    expect_wget_calls 0
}

t_too_many_args() {
    setup '00123\r\n'
    run "$MNT" extra
    expect_rc 1
    expect_tbd '00123\r\n'
}

t_bad_path() {
    setup '00123\r\n'
    run "$SB/gibtsnicht"
    expect_rc 1
    expect_err 'Kein Ordner'
    expect_tbd '00123\r\n'
    expect_wget_calls 0
}

t_ting_dir_as_arg() {
    setup '00123\r\n'
    run "$TD"
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
}

t_lowercase_tbd() {
    setup ''
    rm "$TD/TBD.TXT"
    printf '00123\r\n' > "$TD/tbd.txt"
    run "$MNT"
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
}

t_missing_tbd() {
    setup ''
    rm "$TD/TBD.TXT"
    run "$MNT"
    expect_rc 1
    expect_err 'Keine TBD.TXT'
    expect_absent "$TD/TBD.TXT"
    expect_absent "$TD/tbd.txt"
}

t_autodetect_one() {
    setup '00123\r\n'
    MOCK_MOUNTS="/
$MNT"
    run
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
}

t_autodetect_label() {
    setup '00123\r\n'
    mv "$MNT" "$SB/media/stift"
    TD="$SB/media/stift/\$ting"
    MOCK_LABEL_MOUNTS="$SB/media/stift"
    run
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
}

t_autodetect_none() {
    setup '00123\r\n'
    run
    expect_rc 1
    expect_err 'nicht gefunden'
    expect_tbd '00123\r\n'
}

t_autodetect_two() {
    setup '00123\r\n'
    mkdir -p "$SB/zweiter/TING/\$ting"
    MOCK_MOUNTS="$MNT
$SB/zweiter/TING"
    run
    expect_rc 1
    expect_err 'Mehrere TING-Stifte'
    expect_tbd '00123\r\n'
}

t_no_wget() {
    setup '00123\r\n'
    local t
    mkdir "$SB/bin"
    for t in bash env cat grep sort md5sum mktemp mv rm sync findmnt; do
        ln -s "$(command -v "$t")" "$SB/bin/$t"
    done
    TEST_PATH="$SB/bin"
    run "$MNT"
    expect_rc 1
    expect_err 'wget'
    expect_tbd '00123\r\n'
}

t_server_urls() {
    setup '00123\r\n'
    run "$MNT"
    expect_log 'http://13.80.138.170/book-files/get-description/id/123/area/en/type/sn/5497559973888/'
    expect_log 'http://13.80.138.170/book-files/get/id/123/area/en/type/thumb/sn/5497559973888/'
    expect_log 'http://13.80.138.170/book-files/get/id/123/area/en/type/archive/sn/5497559973888/'
}

# Reading TBD.TXT

t_empty_tbd() {
    setup ''
    run "$MNT"
    expect_rc 0
    expect_out 'Kein fehlendes Buch'
    expect_wget_calls 0
}

t_last_line_without_newline() {
    setup '00123\r\n00456'
    run "$MNT"
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
    expect_file "$TD/00456_en.ouf" archive-456
    expect_tbd ''
}

t_single_id_without_newline() {
    setup '00123'
    run "$MNT"
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
    expect_tbd ''
}

t_invalid_lines_skipped() {
    setup '../../../ausbruch\r\n1 2\r\n00123\r\n'
    run "$MNT"
    expect_rc 0
    expect_err 'Ungültige Zeile'
    expect_file "$TD/00123_en.ouf" archive-123
    expect_wget_calls 3
    [ -z "$(find "$SB" -name 'ausbruch*')" ] || fail "Datei außerhalb von \$ting angelegt"
}

t_stale_temp_file_ignored() {
    setup '00123\r\n'
    printf '99999\n' > "$SB/TBD_TEMP.TXT"
    run "$MNT"
    expect_rc 0
    grep -q '/id/99999/' "$LOG" && fail "ID 99999 aus fremder Datei geladen"
}

t_readonly_cwd() {
    setup '00123\r\n'
    RUN_DIR="$SB/schreibgeschuetzt"
    mkdir "$RUN_DIR"
    chmod 555 "$RUN_DIR"
    run "$MNT"
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
}

# Downloads

t_failed_download_leaves_no_empty_file() {
    setup '00123\r\n'
    MOCK_FAIL='*/type/archive/*'
    run "$MNT"
    expect_absent "$TD/00123_en.ouf"
    expect_clean_ting
}

t_md5_mismatch_rejected() {
    setup '00123\r\n'
    MOCK_CORRUPT='*/type/archive/*'
    run "$MNT"
    expect_err 'MD5'
    expect_absent "$TD/00123_en.ouf"
    expect_clean_ting
}

t_existing_file_kept_on_failure() {
    setup '00123\r\n'
    printf 'alt\n' > "$TD/00123_en.ouf"
    MOCK_FAIL='*/type/archive/*'
    run "$MNT"
    expect_file "$TD/00123_en.ouf" alt
}

t_unknown_book() {
    setup '00777\r\n'
    MOCK_FAIL='*/get-description/id/777/*'
    run "$MNT"
    expect_absent "$TD/00777_en.txt"
    expect_wget_calls 1
    expect_clean_ting
}

t_html_instead_of_description() {
    setup '00123\r\n'
    printf 'alt\n' > "$TD/00123_en.txt"
    MOCK_PORTAL=1
    run "$MNT"
    expect_rc 2
    expect_tbd '00123\r\n'
    expect_err 'Keine Buchbeschreibung'
    expect_file "$TD/00123_en.txt" alt
    expect_wget_calls 1
    expect_clean_ting
}

t_script_file() {
    setup '00123\r\n'
    MOCK_SCRIPT=1
    run "$MNT"
    expect_rc 0
    expect_file "$TD/00123_en.script" script-123
}

t_zero_id() {
    setup '0000\r\n'
    run "$MNT"
    expect_log '/get-description/id/0/area/en'
}

t_base_url_override() {
    setup '00123\r\n'
    export TING_BASE_URL=http://example.invalid/bf
    run "$MNT"
    unset TING_BASE_URL
    expect_rc 0
    expect_log 'http://example.invalid/bf/get/id/123/area/en/type/archive/sn/5497559973888/'
}

# Writing TBD.TXT back, exit codes

t_failed_id_stays_in_tbd() {
    setup '00123\r\n00456\r\n'
    MOCK_FAIL='*/id/456/*/type/archive/*'
    run "$MNT"
    expect_rc 2
    expect_tbd '00456\r\n'
    expect_file "$TD/00123_en.ouf" archive-123
    expect_err '00456'
    expect_out '1 von 2'
}

t_all_failed() {
    setup '00123\r\n00456\r\n'
    MOCK_FAIL='*/get-description/*'
    run "$MNT"
    expect_rc 2
    expect_tbd '00123\r\n00456\r\n'
}

t_success_summary() {
    setup '00123\r\n'
    run "$MNT"
    expect_rc 0
    expect_out '1 von 1'
    expect_tbd ''
}

t_space_in_mount_path() {
    setup '00123\r\n'
    mv "$SB/media" "$SB/me dia"
    MNT="$SB/me dia/TING"
    TD="$MNT/\$ting"
    run "$MNT"
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
    expect_tbd ''
}

# Differences between systems

# findmnt prints special characters as \xHH (with LC_ALL=C also umlauts)
t_autodetect_escaped_path() {
    setup '00123\r\n'
    mkdir "$SB/j端"
    mv "$SB/media" "$SB/j端/me dia"
    TD="$SB/j端/me dia/TING/\$ting"
    MOCK_MOUNTS="$SB/j\\xe7\\xab\\xaf/me\\x20dia/TING"
    run
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
}

t_no_findmnt() {
    setup '00123\r\n'
    local t
    mkdir "$SB/bin"
    for t in bash env cat grep sort md5sum mktemp mv rm sync; do
        ln -s "$(command -v "$t")" "$SB/bin/$t"
    done
    ln -s "$MOCK/wget" "$SB/bin/wget"
    TEST_PATH="$SB/bin"
    run
    expect_rc 1
    expect_err 'findmnt'
    grep -q 'nicht gefunden' "$SB/err" && fail "zweite, irreführende Meldung: $(cat "$SB/err")"
    expect_tbd '00123\r\n'
}

t_wget_without_show_progress() {
    setup '00123\r\n'
    export MOCK_OLD_WGET=1
    run "$MNT"
    unset MOCK_OLD_WGET
    expect_rc 0
    expect_file "$TD/00123_en.ouf" archive-123
}

# --- Run -------------------------------------------------------------------

PASS=0 FAILS=0
for t in $(declare -F | awk '$3 ~ /^t_/ {print $3}'); do
    case $t in *"$FILTER"*) ;; *) continue ;; esac
    ERRORS=()
    "$t"
    if [ "${#ERRORS[@]}" -eq 0 ]; then
        PASS=$((PASS + 1))
        printf 'ok    %s\n' "$t"
    else
        FAILS=$((FAILS + 1))
        printf 'FAIL  %s\n' "$t"
        printf '        %s\n' "${ERRORS[@]}"
    fi
    chmod -R u+w "$SB" 2>/dev/null
    rm -rf -- "$SB"
done
printf '\n%s: %d ok, %d fehlgeschlagen\n' "$RUNNER" "$PASS" "$FAILS"
[ "$FAILS" -eq 0 ]
