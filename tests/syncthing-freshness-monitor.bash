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

repo_directory="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
monitor_script="$repo_directory/70-syncthing/opt/scripts/syncthing-freshness-monitor.bash"
test_directory="$(mktemp -d)"
trap 'rm -rf -- "$test_directory"' EXIT

mkdir -p "$test_directory/bin" "$test_directory/exports/recent/nested" \
    "$test_directory/exports/phone-exports/nested-source" \
    "$test_directory/exports/older" "$test_directory/exports/temporary" \
    "$test_directory/exports/versions/.stversions" "$test_directory/exports/conflicts" \
    "$test_directory/exports/future" "$test_directory/exports/space in name"
cat > "$test_directory/bin/curl" << 'EOF'
#!/usr/bin/env bash
set -euo pipefail
status=''
message=''
url=''
for argument in "$@"; do
    case $argument in
        status=*) status="$argument" ;;
        msg=*) message="$argument" ;;
        http://*) url="$argument" ;;
    esac
done
printf '%s\t%s\t%s\n' "${url##*/}" "$status" "$message" >> "$MONITOR_TEST_LOG"
[[ $url != */broken ]]
EOF
chmod +x "$test_directory/bin/curl"

touch "$test_directory/exports/recent/nested/backup" \
    "$test_directory/exports/phone-exports/nested-source/backup" \
    "$test_directory/exports/temporary/.stignore" \
    "$test_directory/exports/temporary/.stfolder" \
    "$test_directory/exports/temporary/.syncthing.backup.tmp" \
    "$test_directory/exports/temporary/~syncthing~backup.tmp" \
    "$test_directory/exports/versions/.stversions/backup" \
    "$test_directory/exports/conflicts/backup.sync-conflict-20261207.txt" \
    "$test_directory/exports/space in name/backup"
touch -d '26 hours ago' "$test_directory/exports/older/backup"
touch -d '1 day' "$test_directory/exports/future/backup"
printf '%s\t%s\t%s\n' \
    'recent' '24' 'recent' \
    'phone-exports/nested-source' '24' 'nested-source' \
    'older' '24' 'expired' \
    'older' '72' 'allowed' \
    'temporary' '24' 'temporary' \
    'versions' '24' 'versions' \
    'conflicts' '24' 'conflicts' \
    'future' '24' 'future' \
    'missing' '24' 'missing' \
    'space in name' '24' 'spaces' > "$test_directory/monitors.tsv"

PATH="$test_directory/bin:$PATH" MONITOR_TEST_LOG="$test_directory/pushes" \
    "$monitor_script" "$test_directory/exports" "$test_directory/monitors.tsv"
diff -u <(printf '%s\t%s\t%s\n' \
    'recent' 'status=up' 'msg=recent file found' \
    'nested-source' 'status=up' 'msg=recent file found' \
    'expired' 'status=down' 'msg=no recent file' \
    'allowed' 'status=up' 'msg=recent file found' \
    'temporary' 'status=down' 'msg=no recent file' \
    'versions' 'status=down' 'msg=no recent file' \
    'conflicts' 'status=down' 'msg=no recent file' \
    'future' 'status=down' 'msg=no recent file' \
    'missing' 'status=down' 'msg=folder missing or inaccessible' \
    'spaces' 'status=up' 'msg=recent file found') "$test_directory/pushes"

: > "$test_directory/pushes"
printf '%s\t%s\t%s\n' \
    '../outside' '24' 'invalid' \
    'recent' '24' 'broken' \
    'recent' '24' 'continued' > "$test_directory/monitors.tsv"
if PATH="$test_directory/bin:$PATH" MONITOR_TEST_LOG="$test_directory/pushes" \
    "$monitor_script" "$test_directory/exports" "$test_directory/monitors.tsv" 2> "$test_directory/errors"; then
    printf 'expected invalid configuration and failed pushes to fail the service\n' >&2
    exit 1
fi
diff -u <(printf '%s\t%s\t%s\n' \
    'broken' 'status=up' 'msg=recent file found' \
    'continued' 'status=up' 'msg=recent file found') "$test_directory/pushes"

if [[ $(id -u) != 0 ]]; then
    mkdir "$test_directory/exports/unreadable"
    chmod 000 "$test_directory/exports/unreadable"
    printf 'unreadable\t24\tunreadable\n' > "$test_directory/monitors.tsv"
    : > "$test_directory/pushes"
    PATH="$test_directory/bin:$PATH" MONITOR_TEST_LOG="$test_directory/pushes" \
        "$monitor_script" "$test_directory/exports" "$test_directory/monitors.tsv" 2> "$test_directory/errors"
    diff -u <(printf 'unreadable\tstatus=down\tmsg=folder could not be scanned\n') "$test_directory/pushes"
    chmod 700 "$test_directory/exports/unreadable"
fi

printf '# no monitors configured\n' > "$test_directory/monitors.tsv"
if PATH="$test_directory/bin:$PATH" MONITOR_TEST_LOG="$test_directory/pushes" \
    "$monitor_script" "$test_directory/exports" "$test_directory/monitors.tsv" 2> "$test_directory/errors"; then
    printf 'expected an empty configuration to fail the service\n' >&2
    exit 1
fi
printf 'syncthing freshness monitor checks passed\n'
