#!/bin/bash
#
# Excluded images are kept, and REMOVE_ASSOCIATED_VOLUME controls whether the
# volumes of a container are removed. MINIMUM_IMAGES_TO_SAVE counts images, not
# tags. Uses a fake docker, so nothing is removed
# from the machine that runs it.

set -euo pipefail

cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

cat > "$work/docker" <<'EOF'
#!/bin/bash
old='2020-01-01 00:00:00 +0000 UTC'
case "$*" in
  'ps -a -q --no-trunc') echo c1 ;;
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
    ;;
  inspect*FinishedAt*) echo '"2020-01-01T00:00:00Z"' ;;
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
echo OK
