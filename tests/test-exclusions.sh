#!/bin/bash
#
# Excluded images are kept, and REMOVE_ASSOCIATED_VOLUME controls whether the
# volumes of a container are removed. MINIMUM_IMAGES_TO_SAVE counts images, not
# tags. Nothing is removed if a docker listing fails. Uses a fake docker, so
# nothing is removed from the machine that runs it.

set -euo pipefail

cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

cat > "$work/docker" <<'EOF'
#!/bin/bash
old='2020-01-01 00:00:00 +0000 UTC'
# shellcheck disable=SC2053
[[ -z ${FAIL:-} || "$*" != $FAIL ]] || exit 1
case "$*" in
  'ps -a -q --no-trunc') printf '%s\n' c1 c2 ;;
  'ps -q --no-trunc') echo c2 ;;
  ps*--no-trunc*status=dead*) echo c1 ;;
  ps*status=dead*) echo c ;; # shortened
  'ps -a') echo 'c2 name' ;;
  inspect*.Image*) echo sha256:eeeeeeeeeeee5555 ;;
  images*dangling=true*) ;;
  "images --format={{.Repository}}") printf '%s\n' first redis other ;;
  images*CreatedAt*first) echo "sha256:aaaaaaaaaaaa1111 $old" ;;
  images*CreatedAt*redis)
    # The newest image has two tags
    echo "sha256:bbbbbbbbbbbb2222 $old"
    echo "sha256:dddddddddddd4444 ${old/2020/2021}"
    echo "sha256:dddddddddddd4444 ${old/2020/2021}"
    ;;
  images*CreatedAt*other)
    # The newest image of redis is also here, and is not the newest one
    echo "sha256:dddddddddddd4444 ${old/2020/2021}"
    echo "sha256:cccccccccccc3333 ${old/2020/2022}"
    ;;
  'images --format'*)
    # No header and no padding, like the real one
    printf '%s\n' 'first:latest aaaaaaaaaaaa' 'redis:latest bbbbbbbbbbbb' 'other:latest cccccccccccc'
    # More than a pipe holds, so a reader that exits early is noticed
    seq -f 'filler:%g ffffffffffff' 10000
    ;;
  inspect*FinishedAt*) [[ -z ${CREATED:-} ]] || { echo '"0001-01-01T00:00:00Z"'; exit; }; echo '"2020-01-01T00:00:00Z"' ;;
  inspect*json*Created*c1) echo "\"$CREATED\"" ;;
  inspect*Created*) echo '2020-01-01T00:00:00Z' ;;
  rm*) echo "$*" >> "$RM_LOG" ;;
esac
EOF
chmod +x "$work/docker"

# check <excludes> <REMOVE_ASSOCIATED_VOLUME> <expected docker rm and rmi calls> [<MINIMUM_IMAGES_TO_SAVE>]
check() {
  printf '%s\n' "$1" > "$work/exclude"
  : > "$work/removed"
  RM_LOG="$work/removed" DOCKER="$work/docker" STATE_DIR="$work/state" PID_DIR="$work" \
    EXCLUDE_FROM_GC="$work/exclude" EXCLUDE_CONTAINERS_FROM_GC=/dev/null \
    REMOVE_ASSOCIATED_VOLUME=$2 MINIMUM_IMAGES_TO_SAVE=${4:-0} ./docker-gc > /dev/null
  if [ "$(cat "$work/removed")" != "$3" ]; then
    echo "excludes '$1', REMOVE_ASSOCIATED_VOLUME=$2, MINIMUM_IMAGES_TO_SAVE=${4:-0}: expected"
    echo "$3"
    echo "but got"
    cat "$work/removed"
    exit 1
  fi
}

a='rmi sha256:aaaaaaaaaaaa1111'
b='rmi sha256:bbbbbbbbbbbb2222'
c='rmi sha256:cccccccccccc3333'
d='rmi sha256:dddddddddddd4444'
check '' 1 "$(printf '%s\n' 'rm -v c1' "$a" "$b" "$c" "$d")"
check '' 0 "$(printf '%s\n' 'rm c1' "$a" "$b" "$c" "$d")"
check 'first:latest' 1 "$(printf '%s\n' 'rm -v c1' "$b" "$c" "$d")"      # the first image listed
check 'redis:.*' 1 "$(printf '%s\n' 'rm -v c1' "$a" "$c" "$d")"          # a pattern
check 'cccccccccccc' 1 "$(printf '%s\n' 'rm -v c1' "$a" "$b" "$d")"      # an image id
check 'edis:latest' 1 "$(printf '%s\n' 'rm -v c1' "$a" "$b" "$c" "$d")"  # only whole names match
check '' 1 "$(printf '%s\n' 'rm -v c1' "$b")" 1                         # the newest of each repository
EXCLUDE_DEAD=1 check '' 1 "$(printf '%s\n' "$a" "$b" "$c" "$d")"        # c1 is dead
# c1 was never started: kept while it is new, removed later
CREATED=$(date -u +%FT%TZ) check '' 1 "$(printf '%s\n' "$a" "$b" "$c" "$d")"
CREATED=2020-01-01T00:00:00Z check '' 1 "$(printf '%s\n' 'rm -v c1' "$a" "$b" "$c" "$d")"

# check_failure <pattern of the docker call that fails> [<excluded containers>]
check_failure() {
  : > "$work/removed"
  printf '%s\n' "${2:-}" > "$work/exclude-containers"
  echo first:latest > "$work/exclude"
  if FAIL=$1 RM_LOG="$work/removed" DOCKER="$work/docker" STATE_DIR="$work/state" PID_DIR="$work" \
    EXCLUDE_FROM_GC="$work/exclude" EXCLUDE_CONTAINERS_FROM_GC="$work/exclude-containers" \
    ./docker-gc > /dev/null || [ -s "$work/removed" ]; then
    echo "a failure of 'docker $1' did not stop the script"
    cat "$work/removed"
    exit 1
  fi
}

check_failure 'ps -a -q --no-trunc'
check_failure 'ps -q --no-trunc'
check_failure 'ps -a' name
check_failure 'images --format {{.Repository}}:*'
check_failure 'images --format={{.Repository}}'
check_failure 'images*CreatedAt*redis'
check_failure 'images*dangling=true*'
check_failure 'inspect*{{.Image}}*'
echo OK
