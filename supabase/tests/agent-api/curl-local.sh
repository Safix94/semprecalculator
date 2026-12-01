#!/usr/bin/env bash
# Start de echte Edge Function (index.ts) lokaal en roept ze aan met curl,
# zoals de agent dat zal doen. Gebruikt de testdatabase van run-local.sh.
# De testsleutels bestaan alleen in die lokale database en worden niet getoond.
set -euo pipefail
cd "$(dirname "$0")/../../.."
DENO="${DENO:-deno}"
DB=agent_api_test
ADMIN="postgres://supa_postgres:local-only@127.0.0.1:5432/$DB"
TMP="$(mktemp -d)"
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$TMP"' EXIT

psql "$ADMIN" -qAt -c "delete from agent_api.call_log; delete from agent_api.tokens;"
psql "$ADMIN" -qAt -c "select agent_api.create_token('agent-test', array['overzicht','aanvragen','offertes','leveranciers','prijzen','catalogus','berichten','bijlagen'])" > "$TMP/key"
psql "$ADMIN" -qAt -c "select agent_api.create_token('agent-ingetrokken', array['overzicht'])" > "$TMP/revoked"
psql "$ADMIN" -qAt -c "select agent_api.revoke_token('agent-ingetrokken')" >/dev/null

# Nep-opslag die alleen het ondertekenen van een downloadlink nabootst.
cat > "$TMP/storage.ts" <<'EOF'
Deno.serve({ port: 38788, onListen() {} }, (req) => {
  const u = new URL(req.url);
  if (req.method === 'POST' && u.pathname.startsWith('/storage/v1/object/sign/')) {
    return Response.json({ signedURL: '/object/sign/rfq-attachments/x?token=lokaal' });
  }
  return new Response('nee', { status: 404 });
});
EOF
"$DENO" run --allow-net "$TMP/storage.ts" &

AGENT_API_READ_DB_URL="postgres://agent_api_reader:local-reader@127.0.0.1:5432/$DB" \
AGENT_API_LOG_DB_URL="postgres://agent_api_logger:local-logger@127.0.0.1:5432/$DB" \
SUPABASE_URL="http://127.0.0.1:38788" SUPABASE_SERVICE_ROLE_KEY="lokaal-nep" \
DENO_SERVE_ADDRESS="tcp:127.0.0.1:38787" "$DENO" run --allow-net --allow-env --config supabase/functions/agent-api/deno.json \
  supabase/functions/agent-api/index.ts >"$TMP/serve.log" 2>&1 &
for _ in $(seq 1 50); do curl -s -o /dev/null http://127.0.0.1:38787/ && break; sleep 0.2; done

BASE="http://127.0.0.1:38787/agent-api"
KEY="$(cat "$TMP/key")"; REVOKED="$(cat "$TMP/revoked")"
show() { printf '%-58s -> %s\n' "$1" "$2"; }
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

echo "== Fouten"
show "GET /v1/overzicht zonder sleutel" "$(code "$BASE/v1/overzicht")"
show "GET /v1/overzicht met ingetrokken sleutel" "$(code -H "Authorization: Bearer $REVOKED" "$BASE/v1/overzicht")"
show "GET /v1/overzicht met verzonnen sleutel" "$(code -H "Authorization: Bearer smpr_agent_0000000000000000_$(printf 'a%.0s' $(seq 1 64))" "$BASE/v1/overzicht")"
for m in POST PUT DELETE PATCH; do
  show "$m /v1/aanvragen (geldige sleutel)" "$(code -X "$m" -H "Authorization: Bearer $KEY" "$BASE/v1/aanvragen")"
done
show "GET /v1/bestaat-niet" "$(code -H "Authorization: Bearer $KEY" "$BASE/v1/bestaat-niet")"
show "GET /v1/aanvragen?limit=500" "$(code -H "Authorization: Bearer $KEY" "$BASE/v1/aanvragen?limit=500")"
echo "== Headers van een geldig antwoord"
curl -s -D - -o /dev/null -H "Authorization: Bearer $KEY" "$BASE/v1/overzicht" | tr -d '\r' | grep -iv '^date' | sed '/^$/d'
echo "== Geldige aanroepen"
for p in /v1 /v1/overzicht "/v1/aanvragen?limit=2" /v1/aanvragen/44444444-0000-4000-8000-000000000003 \
         "/v1/offertes?limit=1" /v1/wachten-op-leverancier /v1/leveranciers /v1/prijzen /v1/catalogus \
         "/v1/berichten?soort=intern" /v1/bijlagen; do
  show "GET $p" "$(code -H "Authorization: Bearer $KEY" "$BASE$p")"
done
BID="$(curl -s -H "Authorization: Bearer $KEY" "$BASE/v1/bijlagen" | "$DENO" eval 'const b=JSON.parse(await new Response(Deno.stdin.readable).text()); console.log(b.items[0].id)')"
show "GET /v1/bijlagen/{id}/download" "$(code -H "Authorization: Bearer $KEY" "$BASE/v1/bijlagen/$BID/download")"
echo "== Voorbeeldantwoord GET /v1/offertes?limit=1"
curl -s -H "Authorization: Bearer $KEY" "$BASE/v1/offertes?limit=1"; echo
echo "== Log (laatste 6 regels)"
psql "$ADMIN" -qAt -F ' | ' -c "select to_char(at,'HH24:MI:SS'), coalesce(token_naam,'(geen)'), method, path, status from agent_api.call_log order by id desc limit 6"
echo "== Komt de sleutel ergens in de log of in de functielogs voor?"
if psql "$ADMIN" -qAt -c "select string_agg(token_naam||path,'') from agent_api.call_log" | grep -q "${KEY:28}"; then echo "JA (fout)"; else echo "nee"; fi
if grep -q "${KEY:28}" "$TMP/serve.log"; then echo "JA in functielog (fout)"; else echo "nee (functielog)"; fi
