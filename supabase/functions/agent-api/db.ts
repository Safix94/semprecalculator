// Databasetoegang voor de agent read API.
// Twee aparte verbindingen met elk hun eigen, minimale databaserol:
//   - AGENT_API_READ_DB_URL -> rol agent_api_reader: alleen EXECUTE op de
//     leesfuncties, en elke transactie is READ ONLY.
//   - AGENT_API_LOG_DB_URL  -> rol agent_api_logger: alleen EXECUTE op
//     agent_api.log_call.
// Geen van beide rollen heeft rechten op tabellen.

import postgres from 'npm:postgres@3.4.7';
import type { Deps, ReadFn, TokenRow } from './handler.ts';

const READ_SQL: Record<ReadFn, string> = {
  overzicht: 'select agent_api.overzicht() as r',
  aanvragen:
    'select agent_api.aanvragen($1::int, $2::timestamptz, $3::uuid, $4::timestamptz, $5::text, $6::text, $7::boolean) as r',
  aanvraag: 'select agent_api.aanvraag($1::uuid, $2::uuid) as r',
  offertes: 'select agent_api.offertes($1::int, $2::timestamptz, $3::uuid, $4::timestamptz, $5::uuid, $6::uuid) as r',
  wachten_op_leverancier: 'select agent_api.wachten_op_leverancier($1::int, $2::timestamptz, $3::uuid) as r',
  leveranciers: 'select agent_api.leveranciers($1::int, $2::timestamptz, $3::uuid, $4::timestamptz, $5::boolean) as r',
  prijzen: 'select agent_api.prijzen() as r',
  catalogus: 'select agent_api.catalogus() as r',
  berichten: 'select agent_api.berichten($1::int, $2::timestamptz, $3::uuid, $4::timestamptz, $5::uuid, $6::text) as r',
  bijlagen: 'select agent_api.bijlagen($1::int, $2::timestamptz, $3::uuid, $4::timestamptz, $5::uuid) as r',
};

export interface DbConfig {
  readUrl: string;
  logUrl: string;
  supabaseUrl?: string;
  storageKey?: string;
  rateLimitPerMinute?: number;
}

export function createDeps(cfg: DbConfig) {
  const opts = { prepare: false, max: 2, idle_timeout: 20, connect_timeout: 10, onnotice: () => {} };
  const reader = postgres(cfg.readUrl, opts);
  const logger = postgres(cfg.logUrl, opts);

  const deps: Deps = {
    async tokenLookup(keyId: string): Promise<TokenRow | null> {
      const rows = await reader.unsafe('select * from agent_api.token_lookup($1::text)', [keyId]);
      if (rows.length !== 1) return null;
      const r = rows[0];
      return {
        id: String(r.id),
        naam: String(r.naam),
        token_hash: String(r.token_hash),
        scopes: Array.isArray(r.scopes) ? r.scopes.map(String) : [],
        ingetrokken: Boolean(r.ingetrokken),
      };
    },
    async callsLastMinute(tokenId: string): Promise<number> {
      const rows = await reader.unsafe('select agent_api.calls_last_minute($1::uuid) as n', [tokenId]);
      return Number(rows[0]?.n ?? 0);
    },
    async read(fn: ReadFn, args: unknown[]): Promise<unknown> {
      const sql = READ_SQL[fn];
      if (!sql) throw new Error('unknown read function');
      // deno-lint-ignore no-explicit-any
      const rows = await reader.unsafe(sql, args as any[]);
      return rows[0]?.r ?? null;
    },
    async attachmentPath(id: string) {
      const rows = await reader.unsafe('select storage_path, mime_type from agent_api.bijlage_pad($1::uuid)', [id]);
      if (rows.length !== 1) return null;
      return { storage_path: String(rows[0].storage_path), mime_type: String(rows[0].mime_type) };
    },
    async signAttachmentUrl(storagePath: string, expiresIn: number): Promise<string | null> {
      // Alleen een kortlopende, alleen-lezen downloadlink voor één bestand.
      if (!cfg.supabaseUrl || !cfg.storageKey) return null;
      const encoded = storagePath.split('/').map(encodeURIComponent).join('/');
      const res = await fetch(`${cfg.supabaseUrl}/storage/v1/object/sign/rfq-attachments/${encoded}`, {
        method: 'POST',
        headers: {
          authorization: `Bearer ${cfg.storageKey}`,
          apikey: cfg.storageKey,
          'content-type': 'application/json',
        },
        body: JSON.stringify({ expiresIn }),
      });
      if (!res.ok) return null;
      const body = await res.json() as { signedURL?: string };
      if (!body.signedURL) return null;
      return `${cfg.supabaseUrl}/storage/v1${body.signedURL}`;
    },
    async logCall(tokenId: string | null, method: string, path: string, status: number): Promise<void> {
      await logger.unsafe('select agent_api.log_call($1::uuid, $2::text, $3::text, $4::int)', [
        tokenId, method, path, status,
      ]);
    },
    rateLimitPerMinute: cfg.rateLimitPerMinute ?? 60,
    now: () => new Date(),
  };

  return {
    deps,
    async close() {
      await reader.end({ timeout: 1 });
      await logger.end({ timeout: 1 });
    },
  };
}
