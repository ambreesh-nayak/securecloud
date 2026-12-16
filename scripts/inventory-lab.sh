#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-up}" in
  up)
    if [[ ! -f .lab-env ]]; then
      umask 077
      db_password=$(openssl rand -hex 24)
      reader_password=$(openssl rand -hex 24)
      (set -o noclobber; printf 'LAB_DB_PASSWORD=%s\nLAB_READER_PASSWORD=%s\n' "$db_password" "$reader_password" > .lab-env)
    fi
    docker compose --env-file .lab-env up --build -d
    ;;
  down)
    docker compose --env-file .lab-env down
    ;;
  *)
    printf 'Usage: bash scripts/inventory-lab.sh [up|down]\n' >&2
    exit 2
    ;;
esac
