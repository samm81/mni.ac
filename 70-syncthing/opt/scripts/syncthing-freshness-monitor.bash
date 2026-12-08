#!/usr/bin/env bash
# unofficial strict mode
# note bash<=4.3 chokes on empty arrays with set -o nounset
# http://redsymbol.net/articles/unofficial-bash-strict-mode/
# https://sharats.me/posts/shell-script-best-practices/
set -o errexit
set -o nounset
set -o pipefail

IFS=$'\n\t'
shopt -s nullglob globstar

[[ "${TRACE:-0}" == '1' ]] && set -o xtrace

if [[ $# -ne 2 ]]; then
    printf 'usage: %s SYNCTHING_DIRECTORY MONITORS_FILE\n' "$0" >&2
    exit 2
fi

syncthing_directory="$1"
monitors_file="$2"
if [[ ! -r $monitors_file ]]; then
    printf 'error: cannot read %s; copy monitors.example.tsv and add your monitors\n' "$monitors_file" >&2
    exit 1
fi
if ! command -v curl > /dev/null 2>&1; then
    printf 'error: curl is required; install curl to report to uptime kuma\n' >&2
    exit 1
fi

result='0'
line_number='0'
monitor_count='0'
while IFS=$'\t' read -r folder_relative age_hours push_token extra || [[ -n $folder_relative ]]; do
    line_number="$((line_number + 1))"
    [[ -z $folder_relative || $folder_relative == \#* ]] && continue

    if [[ $folder_relative == /* || "/$folder_relative/" == *'/../'* ||
        "/$folder_relative/" == *'/./'* || ! $age_hours =~ ^[1-9][0-9]{0,4}$ ||
        ! $push_token =~ ^[a-zA-Z0-9_-]+$ || -n $extra ]]; then
        printf 'error: invalid monitor on line %s of %s\n' "$line_number" "$monitors_file" >&2
        result='1'
        continue
    fi
    monitor_count="$((monitor_count + 1))"

    folder_path="$syncthing_directory/$folder_relative"
    status='down'
    message='no recent file'
    if [[ ! -d $folder_path ]]; then
        message='folder missing or inaccessible'
    # ponytail: each check scans the folder; use an event index if scans become slow.
    elif ! file_recent="$(find "$folder_path" \
        \( -type d \( -name '.stversions' -o -name '.stfolder' \) -prune \) -o \
        \( -type f ! -name '.stignore' ! -name '.stfolder' \
        ! -name '.syncthing.*' ! -name '~syncthing~*' \
        ! -name '*.sync-conflict-*' -mmin "-$((age_hours * 60))" \
        ! -newermt now -print -quit \))"; then
        message='folder could not be scanned'
    elif [[ -n $file_recent ]]; then
        status='up'
        message='recent file found'
    fi

    if ! curl --fail --silent --show-error --noproxy 127.0.0.1 \
        --connect-timeout 5 --max-time 10 --get \
        --data-urlencode "status=$status" --data-urlencode "msg=$message" \
        --output /dev/null "http://127.0.0.1:3001/api/push/$push_token"; then
        printf 'error: could not report monitor on line %s of %s\n' "$line_number" "$monitors_file" >&2
        result='1'
    fi
done < "$monitors_file"

if ((monitor_count == 0)); then
    printf 'error: add at least one monitor to %s\n' "$monitors_file" >&2
    exit 1
fi
exit "$result"
