#!/usr/bin/env bash
set -euo pipefail
psql --no-password --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  --set ON_ERROR_STOP=1 --set reader_password="$LAB_READER_PASSWORD" <<'SQL'
BEGIN;
CREATE ROLE inventory_reader LOGIN PASSWORD :'reader_password';
REVOKE CONNECT, TEMP ON DATABASE securecloud FROM PUBLIC;
GRANT CONNECT ON DATABASE securecloud TO inventory_reader;
CREATE SCHEMA inventory;
CREATE TABLE inventory.service_catalog (
  service_name text PRIMARY KEY,
  owner_team text NOT NULL,
  criticality text NOT NULL CHECK (criticality IN ('standard', 'critical'))
);
INSERT INTO inventory.service_catalog (service_name, owner_team, criticality) VALUES
  ('artifact-registry', 'Platform Security', 'critical'),
  ('deployment-controller', 'Platform Engineering', 'critical'),
  ('incident-dashboard', 'Reliability Engineering', 'standard');
GRANT USAGE ON SCHEMA inventory TO inventory_reader;
GRANT SELECT ON TABLE inventory.service_catalog TO inventory_reader;
COMMIT;
SQL
