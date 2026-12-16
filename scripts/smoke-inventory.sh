#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
origin="http://127.0.0.1:${LAB_PORT:-8080}"
page=$(curl -fsS --retry 30 --retry-connrefused --retry-delay 1 --max-time 10 "$origin")
grep -q 'SecureCloud service inventory' <<< "$page"
body=$(curl -fsS --retry 30 --retry-connrefused --retry-delay 1 --max-time 10 "$origin/api/v1/inventory")
python3 - "$body" <<'PY'
import json
import sys
rows = json.loads(sys.argv[1])
assert [row["serviceName"] for row in rows] == [
    "artifact-registry", "deployment-controller", "incident-dashboard"
], rows
PY
[[ "$(curl -sS -o /dev/null -w '%{http_code}' "$origin/actuator/health")" == 404 ]]
[[ "$(curl -sS -X POST -o /dev/null -w '%{http_code}' "$origin/api/v1/inventory")" == 403 ]]
read_only=$(docker compose --env-file .lab-env exec -T db \
  psql --username postgres --dbname securecloud -At -c \
  "SELECT has_table_privilege('inventory_reader','inventory.service_catalog','SELECT')
   AND NOT has_table_privilege('inventory_reader','inventory.service_catalog','INSERT')
   AND NOT has_table_privilege('inventory_reader','inventory.service_catalog','UPDATE')
   AND NOT has_table_privilege('inventory_reader','inventory.service_catalog','DELETE')")
[[ "$read_only" == t ]]
printf 'Browser entrypoint, PostgreSQL-backed API, blocked management path, and database grants verified.\n'
