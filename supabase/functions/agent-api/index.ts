// Supabase Edge Function: agent read API (alleen lezen).
// Uitrollen met: supabase functions deploy agent-api --no-verify-jwt
// (de functie controleert zelf de agent-sleutel; een Supabase-JWT is niet nodig).
//
// Vereiste secrets (nooit in git):
//   AGENT_API_READ_DB_URL  verbinding als rol agent_api_reader
//   AGENT_API_LOG_DB_URL   verbinding als rol agent_api_logger
// Automatisch aanwezig in Supabase: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY
// (alleen gebruikt om een downloadlink van 5 minuten voor één bijlage te maken).
// Optioneel: AGENT_API_RATE_LIMIT_PER_MINUTE (standaard 60).

import { createDeps } from './db.ts';
import { handle } from './handler.ts';

const readUrl = Deno.env.get('AGENT_API_READ_DB_URL');
const logUrl = Deno.env.get('AGENT_API_LOG_DB_URL');

const runtime = readUrl && logUrl
  ? createDeps({
    readUrl,
    logUrl,
    supabaseUrl: Deno.env.get('SUPABASE_URL') ?? undefined,
    storageKey: Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? undefined,
    rateLimitPerMinute: Number(Deno.env.get('AGENT_API_RATE_LIMIT_PER_MINUTE') ?? '60') || 60,
  })
  : null;

Deno.serve((req) => {
  if (!runtime) {
    console.error('agent-api: database-secrets ontbreken');
    return new Response(JSON.stringify({ fout: 'Interne fout.' }), {
      status: 500,
      headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
    });
  }
  return handle(req, runtime.deps);
});
