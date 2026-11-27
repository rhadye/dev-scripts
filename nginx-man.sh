#!/usr/bin/env bash
# Switch the active nginx site config under sites-enabled.
set -euo pipefail

AVAILABLE="/etc/nginx/sites-available"
ENABLED="/etc/nginx/sites-enabled"

die() {
  echo "nginx-man: $*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Usage:
  sudo nginx-man.sh list
  sudo nginx-man.sh set <config.file>

list  Print every config in /etc/nginx/sites-available.
set   Enable one config: clear /etc/nginx/sites-enabled, symlink the
      named file from sites-available, run nginx -t, and restart nginx
      only when the test passes. A failed test restores the previous
      sites-enabled contents.
EOF
  exit 1
}

require_root() {
  if [[ ${EUID} -ne 0 ]]; then
    die "must be run as root (use sudo)"
  fi
}

require_dirs() {
  [[ -d "$AVAILABLE" ]] || die "missing directory: $AVAILABLE"
  [[ -d "$ENABLED" ]] || die "missing directory: $ENABLED"
}

cmd_list() {
  local entry base found=0

  while IFS= read -r entry; do
    base=$(basename "$entry")
    found=1
    if [[ -e "${ENABLED}/${base}" || -L "${ENABLED}/${base}" ]]; then
      printf '%s (enabled)\n' "$base"
    else
      printf '%s\n' "$base"
    fi
  done < <(find "$AVAILABLE" -mindepth 1 -maxdepth 1 \( -type f -o -type l \) -print | sort)

  if [[ "$found" -eq 0 ]]; then
    echo "No configs in ${AVAILABLE}"
  fi
}

clear_enabled() {
  find "$ENABLED" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
}

restore_enabled() {
  clear_enabled
  cp -a "${backup}/." "${ENABLED}/"
}

cmd_set() {
  local name=$1
  local src dest backup

  if [[ -z "$name" || "$name" == */* || "$name" == "." || "$name" == ".." || "$name" == -* ]]; then
    die "invalid config name: ${name}"
  fi

  src="${AVAILABLE}/${name}"
  dest="${ENABLED}/${name}"

  if [[ ! -f "$src" ]]; then
    die "config not found: ${src}"
  fi

  # Subshell so the backup directory is removed on every exit path,
  # including nginx -t failure after sites-enabled has been replaced.
  (
    backup=$(mktemp -d)
    trap 'rm -rf -- "$backup"' EXIT

    cp -a "${ENABLED}/." "${backup}/"
    clear_enabled
    if ! ln -s -- "$src" "$dest"; then
      restore_enabled
      die "failed to link ${src}"
    fi

    if ! nginx -t; then
      restore_enabled
      die "config test failed; restored previous sites-enabled"
    fi

    if ! systemctl restart nginx; then
      die "enabled ${name}, but nginx failed to restart"
    fi

    echo "Enabled ${name} and restarted nginx."
  )
}

main() {
  local cmd=${1:-}
  case "$cmd" in
    list)
      [[ $# -eq 1 ]] || usage
      require_root
      require_dirs
      cmd_list
      ;;
    set)
      [[ $# -eq 2 ]] || usage
      require_root
      require_dirs
      cmd_set "$2"
      ;;
    *)
      usage
      ;;
  esac
}

main "$@"
