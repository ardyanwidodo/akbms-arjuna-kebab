#!/usr/bin/env bash
set -euo pipefail

db_args=(-h localhost -U postgres -d akbms_test -v ON_ERROR_STOP=1)
actor="00000000-0000-0000-0000-000000000001"
branch="10000000-0000-0000-0000-000000000001"
request="30000000-0000-0000-0000-000000000009"
query="select set_config('request.jwt.claim.sub','${actor}',false); set role authenticated; select public.akbms_create_pos_transaction_idempotent('${branch}',current_date,'QRIS','[]'::jsonb,'parallel retry','${request}');"

psql "${db_args[@]}" -At -c "${query}" | tail -n 1 > /tmp/akbms-pos-request-a &
pid_a=$!
psql "${db_args[@]}" -At -c "${query}" | tail -n 1 > /tmp/akbms-pos-request-b &
pid_b=$!

wait "${pid_a}"
wait "${pid_b}"

id_a="$(cat /tmp/akbms-pos-request-a)"
id_b="$(cat /tmp/akbms-pos-request-b)"
if [[ -z "${id_a}" || "${id_a}" != "${id_b}" ]]; then
  echo "Concurrent retry returned different transaction IDs: '${id_a}' vs '${id_b}'" >&2
  exit 1
fi

count="$(psql "${db_args[@]}" -At -c "select count(*) from public.pos_transaction_requests where branch_id='${branch}' and created_by='${actor}' and request_id='${request}' and transaction_id='${id_a}'")"
tx_count="$(psql "${db_args[@]}" -At -c "select count(*) from public.pos_transactions where id='${id_a}'")"
if [[ "${count}" != "1" || "${tx_count}" != "1" ]]; then
  echo "Expected one request ledger row and one transaction; got request=${count}, tx=${tx_count}" >&2
  exit 1
fi

echo "Concurrent POS retries returned the same transaction ID: ${id_a}"
