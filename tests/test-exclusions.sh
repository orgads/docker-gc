#!/bin/bash
#
# Excluded images are kept, and REMOVE_ASSOCIATED_VOLUME controls whether the
# volumes of a container are removed. Uses a fake docker, so nothing is removed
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
  images*CreatedAt*redis) echo "sha256:bbbbbbbbbbbb2222 $old" ;;
  images*CreatedAt*other) echo "sha256:cccccccccccc3333 $old" ;;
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

# check <excludes> <REMOVE_ASSOCIATED_VOLUME> <expected docker rm and rmi calls>
check() {
  printf '%s\n' "$1" > "$work/exclude"
  : > "$work/removed"
  RM_LOG="$work/removed" DOCKER="$work/docker" STATE_DIR="$work/state" PID_DIR="$work" \
    EXCLUDE_FROM_GC="$work/exclude" EXCLUDE_CONTAINERS_FROM_GC=/dev/null \
    REMOVE_ASSOCIATED_VOLUME=$2 ./docker-gc > /dev/null
  if [ "$(cat "$work/removed")" != "$3" ]; then
    echo "excludes '$1', REMOVE_ASSOCIATED_VOLUME=$2: expected"
    echo "$3"
    echo "but got"
    cat "$work/removed"
    exit 1
  fi
}

a='rmi sha256:aaaaaaaaaaaa1111'
b='rmi sha256:bbbbbbbbbbbb2222'
c='rmi sha256:cccccccccccc3333'
check '' 1 $'rm -v c1\n'"$a"$'\n'"$b"$'\n'"$c"
check '' 0 $'rm c1\n'"$a"$'\n'"$b"$'\n'"$c"
check 'first:latest' 1 $'rm -v c1\n'"$b"$'\n'"$c"      # the first image listed
check 'redis:.*' 1 $'rm -v c1\n'"$a"$'\n'"$c"          # a pattern
check 'cccccccccccc' 1 $'rm -v c1\n'"$a"$'\n'"$b"      # an image id
check 'edis:latest' 1 $'rm -v c1\n'"$a"$'\n'"$b"$'\n'"$c"  # only whole names match
echo OK
