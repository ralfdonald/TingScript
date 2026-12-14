#!/usr/bin/env bash
#
# linux.sh – downloads the books that the TING pen reports as missing.
#
# The pen writes the IDs of books that were touched but are not installed to
# $ting/TBD.TXT. For each ID the script downloads the description, thumbnail,
# book file and, if needed, script file, checks the MD5 sums and removes only
# the completely downloaded IDs from TBD.TXT.
#
# Usage:      ./linux.sh [MOUNTPOINT]      (help: ./linux.sh --help)
# Requires:   bash >= 4.4, GNU wget, coreutils, grep, util-linux (findmnt)
# Exit codes: 0  everything downloaded, or nothing to do
#             1  usage or environment error, TBD.TXT unchanged
#             2  at least one book failed, its ID stays in TBD.TXT

# Started with sh or zsh: restart under bash. Must come before any bash syntax.
if [ -z "${BASH_VERSION-}" ]; then
    exec bash "$0" "$@"
fi
# Older bash aborts on empty arrays under "set -u", only after the downloads.
if ((BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] < 404)); then
    echo "Fehler: bash 4.4 oder neuer wird benötigt." >&2
    exit 1
fi

set -u
set -o pipefail

readonly BASE_URL="${TING_BASE_URL:-http://13.80.138.170/book-files}"
readonly AREA=en
# Serial number that the server expects at the end of every URL
readonly URL_SUFFIX=sn/5497559973888/
# shellcheck disable=SC2016  # the folder is really named "$ting"
readonly TING_SUBDIR='$ting'

# Temporary file of the current step; removed whenever the script ends.
TMP_FILE=''
trap '[ -z "$TMP_FILE" ] || rm -f -- "$TMP_FILE"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

usage() {
    cat <<USAGE
Aufruf: ${0##*/} [MOUNTPUNKT]

Lädt die Bücher, die der TING-Stift in \$ting/TBD.TXT als fehlend meldet.

MOUNTPUNKT ist der Ordner, der den Ordner \$ting enthält, zum Beispiel
/run/media/<benutzer>/TING. Der \$ting-Ordner selbst wird ebenfalls
akzeptiert. Ohne Angabe wird der Stift automatisch gesucht.
USAGE
}

die() {
    printf 'Fehler: %s\n' "$*" >&2
    exit 1
}

warn() { printf 'Warnung: %s\n' "$*" >&2; }

# trim TEXT – prints TEXT without leading and trailing whitespace (incl. CR).
trim() {
    local s=$1
    s=${s#"${s%%[![:space:]]*}"}
    s=${s%"${s##*[![:space:]]}"}
    printf '%s' "$s"
}

# --- Find the pen ----------------------------------------------------------

# Candidate mount points: file system label TING or a path ending in /TING.
# Raw output (-r): special characters appear as \xHH, printf %b restores them.
list_ting_mounts() {
    {
        findmnt -n -r -o TARGET -S LABEL=TING
        findmnt -n -r -o TARGET | grep '/TING$'
    } 2> /dev/null | sort -u
}

# resolve_ting_dir [ARG] – prints the path of the $ting folder or aborts.
resolve_ting_dir() {
    local arg=${1-} mount
    local -a found=()

    if [ -n "$arg" ]; then
        arg=${arg%/}
        if [ -d "$arg/$TING_SUBDIR" ]; then
            printf '%s\n' "$arg/$TING_SUBDIR"
        elif [ "${arg##*/}" = "$TING_SUBDIR" ] && [ -d "$arg" ]; then
            printf '%s\n' "$arg"
        else
            die "Kein Ordner $TING_SUBDIR unter '$arg' gefunden."
        fi
        return 0
    fi

    command -v findmnt > /dev/null 2>&1 ||
        die "findmnt (util-linux) fehlt. Bitte den Mountpunkt angeben (siehe --help)."

    while IFS= read -r mount; do
        printf -v mount '%b' "$mount"
        if [ -n "$mount" ] && [ -d "$mount/$TING_SUBDIR" ]; then
            found+=("$mount")
        fi
    done <<< "$(list_ting_mounts)"

    case ${#found[@]} in
        1) printf '%s\n' "${found[0]}/$TING_SUBDIR" ;;
        0) die "TING-Stift nicht gefunden. Bitte den Mountpunkt angeben (siehe --help)." ;;
        *) die "Mehrere TING-Stifte gefunden: ${found[*]}. Bitte einen als Parameter angeben." ;;
    esac
}

# find_tbd TING_DIR – prints the path of TBD.TXT (or tbd.txt).
find_tbd() {
    local f
    for f in "$1/TBD.TXT" "$1/tbd.txt"; do
        if [ -f "$f" ]; then
            printf '%s\n' "$f"
            return 0
        fi
    done
    return 1
}

# --- Read the list ---------------------------------------------------------

# read_ids FILE – fills IDS with the valid book IDs: digits only, without
# duplicates, in original order. Handles CRLF and a last line without a
# line break.
read_ids() {
    local line id
    local -A seen=()
    IDS=()
    while IFS= read -r line || [ -n "$line" ]; do
        id=$(trim "$line")
        case $id in
            '') continue ;;
            *[!0-9]*)
                warn "Ungültige Zeile in TBD.TXT (keine Buch-ID, wird nicht zurückgeschrieben): $id"
                continue
                ;;
        esac
        [ -z "${seen[$id]-}" ] || continue
        seen[$id]=1
        IDS+=("$id")
    done < "$1"
}

# --- Download --------------------------------------------------------------

# md5_of FILE – prints the MD5 sum of FILE.
md5_of() {
    local sum
    sum=$(md5sum < "$1") || return 1
    printf '%s' "${sum%% *}"
}

# desc_value FILE KEY – prints the value of the line "KEY: value".
# Status 1 if the line is missing.
desc_value() {
    local key value
    while IFS=: read -r key value || [ -n "$key" ]; do
        if [ "$key" = "$2" ]; then
            trim "$value"
            return 0
        fi
    done < "$1"
    return 1
}

# fetch URL DEST [MD5] – downloads URL to DEST. DEST is replaced only if the
# download is complete, not empty and verified: with MD5 against that sum,
# without MD5 (book description) by looking for a "Name:" line.
fetch() {
    local url=$1 dest=$2 md5=${3-}
    TMP_FILE=$(mktemp "$dest.XXXXXX") || return 1

    if ! wget "${WGET_OPTS[@]}" --tries=3 --timeout=30 -O "$TMP_FILE" -- "$url"; then
        warn "Download fehlgeschlagen: $url"
    elif [ ! -s "$TMP_FILE" ]; then
        warn "Leere Antwort: $url"
    elif [ -n "$md5" ] && [ "$(md5_of "$TMP_FILE")" != "$md5" ]; then
        warn "MD5-Summe stimmt nicht: $url"
    elif [ -z "$md5" ] && ! desc_value "$TMP_FILE" Name > /dev/null; then
        # e.g. a Wi-Fi login page or a proxy block page
        warn "Keine Buchbeschreibung: $url"
    elif mv -f -- "$TMP_FILE" "$dest"; then
        TMP_FILE=''
        return 0
    fi

    rm -f -- "$TMP_FILE"
    TMP_FILE=''
    return 1
}

# download_book ID – downloads the description and all required files of a book.
# Status 0 only if everything is complete and verified on the pen.
download_book() {
    local id=$1 short desc entry key type ext md5 failed=0

    short=${id#"${id%%[!0]*}"}   # the server expects the ID without leading zeros
    short=${short:-0}
    desc="$TING_DIR/${id}_$AREA.txt"

    printf 'Lade Buch %s\n' "$id"
    fetch "$BASE_URL/get-description/id/$short/area/$AREA/type/$URL_SUFFIX" "$desc" || return 1

    for entry in ThumbMD5:thumb:png FileMD5:archive:ouf ScriptMD5:script:script; do
        IFS=: read -r key type ext <<< "$entry"
        md5=$(desc_value "$desc" "$key") || continue   # field missing: file not needed
        [ -n "$md5" ] || continue                       # field empty: file not needed
        md5=${md5,,}
        if [[ ! $md5 =~ ^[0-9a-f]{32}$ ]]; then
            warn "Ungültiger Wert für $key bei Buch $id: $md5"
            failed=1
            continue
        fi
        fetch "$BASE_URL/get/id/$short/area/$AREA/type/$type/$URL_SUFFIX" \
            "$TING_DIR/${id}_$AREA.$ext" "$md5" || failed=1
    done
    return "$failed"
}

# --- Write TBD.TXT back ----------------------------------------------------

# write_tbd FILE [ID…] – atomically replaces FILE with the IDs (CRLF like the pen).
write_tbd() {
    local file=$1
    shift
    TMP_FILE=$(mktemp "$file.XXXXXX") || return 1
    if [ "$#" -gt 0 ]; then
        printf '%s\r\n' "$@" > "$TMP_FILE" || return 1
    fi
    mv -f -- "$TMP_FILE" "$file" || return 1
    TMP_FILE=''
}

# --- Main ------------------------------------------------------------------

main() {
    local tbd id cmd
    local -a failed=()

    case ${1-} in
        -h | --help)
            usage
            exit 0
            ;;
        -*)
            usage >&2
            exit 1
            ;;
    esac
    if [ "$#" -gt 1 ]; then
        usage >&2
        exit 1
    fi

    for cmd in wget md5sum mktemp; do
        command -v "$cmd" > /dev/null 2>&1 || die "Benötigtes Programm fehlt: $cmd"
    done

    # Show only the progress bar. If wget does not know the option (older
    # wget2), keep the normal output so that progress stays visible.
    WGET_OPTS=()
    case $(wget --help 2>&1) in
        *--show-progress*) WGET_OPTS=(-q --show-progress) ;;
    esac

    TING_DIR=$(resolve_ting_dir "${1-}") || exit 1
    printf 'Ordner des Stifts: %s\n' "$TING_DIR"

    tbd=$(find_tbd "$TING_DIR") || die "Keine TBD.TXT in $TING_DIR gefunden."
    if [ ! -r "$tbd" ] || [ ! -w "$tbd" ]; then
        die "TBD.TXT ist nicht les- und schreibbar: $tbd"
    fi

    read_ids "$tbd"
    if [ "${#IDS[@]}" -eq 0 ]; then
        echo 'Kein fehlendes Buch gefunden.'
        exit 0
    fi

    for id in "${IDS[@]}"; do
        download_book "$id" || failed+=("$id")
    done

    write_tbd "$tbd" "${failed[@]}" || die "TBD.TXT konnte nicht aktualisiert werden: $tbd"
    sync

    printf '\n%d von %d Büchern geladen.\n' "$((${#IDS[@]} - ${#failed[@]}))" "${#IDS[@]}"
    if [ "${#failed[@]}" -gt 0 ]; then
        printf 'Fehlgeschlagen, bleiben in TBD.TXT: %s\n' "${failed[*]}" >&2
        exit 2
    fi
    echo 'Fertig. Den Stift vor dem Abziehen sicher auswerfen.'
}

main "$@"
