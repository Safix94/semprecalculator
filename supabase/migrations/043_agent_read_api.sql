-- ============================================================
-- Agent read API (alleen lezen)
-- ============================================================
-- Een externe AI-agent leest via de Edge Function `agent-api` gegevens uit de
-- calculator. Deze migratie voegt alleen NIEUWE objecten toe, in een eigen
-- schema `agent_api`. Bestaande tabellen, policies en functies blijven
-- ongewijzigd.
--
-- Drie lagen maken dat de agent niets kan wijzigen:
--   1. De Edge Function verbindt als `agent_api_reader`. Die rol heeft geen
--      enkel recht op tabellen, alleen EXECUTE op de leesfuncties hieronder,
--      en elke transactie van die rol is standaard READ ONLY.
--   2. De leesfuncties zijn STABLE: Postgres weigert daarin elke INSERT,
--      UPDATE of DELETE.
--   3. De eigenaar van de leesfuncties (`agent_api_owner`) heeft alleen SELECT,
--      en enkel op de kolommen die de API teruggeeft. Een `select *` of een
--      nieuwe kolom in een bestaande tabel kan dus nooit mee naar buiten.
-- Eén uitzondering schrijft: `agent_api.log_call`, aangeroepen via de aparte
-- rol `agent_api_logger`. Die schrijft alleen in agent_api.call_log en zet
-- agent_api.tokens.last_used_at.
--
-- Sleutels: agent_api.create_token / agent_api.revoke_token, enkel uit te
-- voeren door de projecteigenaar (rol postgres, SQL-editor). De sleutel zelf
-- wordt nergens bewaard, alleen de SHA-256-hash.
--
-- De login-rollen krijgen hier GEEN wachtwoord. Dat zet de beheerder bij het
-- uitrollen (zie docs/agent-api.md); zonder wachtwoord kan niemand inloggen.

create schema if not exists agent_api;

revoke all on schema agent_api from public;
do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on schema agent_api from %I', r);
    end if;
  end loop;
end $$;

-- ------------------------------------------------------------
-- Rollen
-- ------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'agent_api_owner') then
    create role agent_api_owner nologin bypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'agent_api_log_owner') then
    create role agent_api_log_owner nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'agent_api_reader') then
    create role agent_api_reader login noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'agent_api_logger') then
    create role agent_api_logger login noinherit;
  end if;
end $$;

-- De lezer werkt altijd in read-only transacties.
alter role agent_api_reader set default_transaction_read_only = on;
alter role agent_api_reader set statement_timeout = '10s';
alter role agent_api_logger set statement_timeout = '5s';

-- De migratierol moet de eigenaar van de functies kunnen wisselen (SET-recht
-- op de eigenaarsrollen, geen INHERIT: ze krijgt hun rechten niet zelf).
grant agent_api_owner to current_user with set true, inherit false;
grant agent_api_log_owner to current_user with set true, inherit false;
grant create on schema agent_api to agent_api_owner, agent_api_log_owner;

grant usage on schema agent_api to agent_api_owner, agent_api_log_owner, agent_api_reader, agent_api_logger;
grant usage on schema public to agent_api_owner;

-- ------------------------------------------------------------
-- Tabellen
-- ------------------------------------------------------------
create table if not exists agent_api.tokens (
  id uuid primary key default gen_random_uuid(),
  naam text not null unique check (length(naam) between 2 and 80),
  key_id text not null unique check (key_id ~ '^[0-9a-f]{16}$'),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  scopes text[] not null check (
    scopes <@ array['overzicht','aanvragen','offertes','leveranciers','prijzen','catalogus','berichten','bijlagen']::text[]
    and cardinality(scopes) > 0
  ),
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  revoked_at timestamptz
);

comment on table agent_api.tokens is
  'Sleutels voor de agent read API. Alleen de SHA-256-hash wordt bewaard. Eén rij per agent.';

create table if not exists agent_api.call_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  token_id uuid references agent_api.tokens(id) on delete set null,
  token_naam text,
  method text not null,
  path text not null,
  status integer not null
);

create index if not exists idx_agent_api_call_log_token_at on agent_api.call_log (token_id, at desc);
create index if not exists idx_agent_api_call_log_at on agent_api.call_log (at desc);

comment on table agent_api.call_log is
  'Eén rij per aanroep van de agent read API: tijdstip, sleutelnaam, methode, pad, statuscode. Nooit de sleutel.';

alter table agent_api.tokens enable row level security;
alter table agent_api.call_log enable row level security;

revoke all on agent_api.tokens, agent_api.call_log from public;

-- ------------------------------------------------------------
-- Kolomrechten van de leeseigenaar (alleen SELECT, alleen deze kolommen)
-- ------------------------------------------------------------
grant select (id, created_at, customer_name, material, length, width, height, thickness, shape, notes,
              status, sent_at, finish, material_id, product_type, quantity, material_id_table_top,
              material_id_table_foot, material_table_top, material_table_foot, finish_table_top,
              finish_table_foot, finish_top, finish_edge, finish_color, usage_environment, model,
              deleted_at, own_fabric_id, own_fabric, stain_stop)
  on public.rfqs to agent_api_owner;

grant select (id, rfq_id, supplier_id, expires_at, used_at, revoked_at, last_access_at, created_at, invite_part)
  on public.rfq_invites to agent_api_owner;

grant select (id, rfq_id, supplier_id, base_price, volume_m3, shipping_cost_calculated, final_price_calculated,
              currency, lead_time_days, comment, submitted_at, area_m2, pricing_method, pricing_formula_version,
              product_price_after_margin, transport_cost_calculated, cost_including_transport,
              retail_multiplier_factor, pricing_settings_snapshot, transport_adjusted_base_price,
              truck_multiplier_factor, supplier_input_price, supplier_input_currency,
              supplier_input_exchange_rate_idr_per_eur, supplier_input_converted_at,
              supplier_input_exchange_rate_per_eur, fabric_meters, fabric_price_per_meter_eur, fabric_cost_eur)
  on public.rfq_quotes to agent_api_owner;

grant select (id, name, email, materials, is_active, created_at, preferred_language, additional_emails, quote_price_currency)
  on public.suppliers to agent_api_owner;

grant select (id, supplier_id, transport_mode, formula_version, container_price_eur, container_volume_m3,
              product_margin_factor, retail_multiplier_factor, truck_multiplier_factor, updated_at)
  on public.supplier_pricing_profiles to agent_api_owner;

grant select (id, supplier_id, material_id, shape_kind, thickness_cm, surface_type, base_price_per_m2_eur,
              discount_percentage, net_price_per_m2_eur, is_supported, unsupported_reason, updated_at)
  on public.supplier_special_pricing_bluestone_rates to agent_api_owner;

grant select (id, container_price_eur, container_volume_m3, product_margin_factor, shipping_margin_factor,
              usd_per_eur_rate, idr_per_eur_rate, updated_at)
  on public.pricing_settings to agent_api_owner;

grant select (id, name, finish_options, is_active, finish_options_top, finish_options_edge, finish_options_color)
  on public.materials to agent_api_owner;

grant select (material_id, product_type_id) on public.material_product_types to agent_api_owner;
grant select (material_id, supplier_id) on public.material_suppliers to agent_api_owner;
grant select (id, name, sort_order, detail_fields) on public.product_types to agent_api_owner;
grant select (id, name, abbreviation, sort_order, is_active, formula_percentage) on public.finish_options to agent_api_owner;
grant select (id, name, price_per_meter_eur, is_active) on public.own_fabrics to agent_api_owner;
grant select (id, rfq_id, storage_path, file_name, mime_type, created_at) on public.rfq_attachments to agent_api_owner;
grant select (id, rfq_id, supplier_id, author_type, author_email, body, created_at) on public.rfq_comments to agent_api_owner;
grant select (id, rfq_id, author_email, body, created_at) on public.rfq_internal_messages to agent_api_owner;

grant select (id, naam, key_id, token_hash, scopes, revoked_at) on agent_api.tokens to agent_api_owner;
grant select (token_id, at) on agent_api.call_log to agent_api_owner;

-- De logeigenaar: alleen loggen en last_used_at bijwerken.
grant select (id, naam) on agent_api.tokens to agent_api_log_owner;
grant update (last_used_at) on agent_api.tokens to agent_api_log_owner;
grant insert (token_id, token_naam, method, path, status) on agent_api.call_log to agent_api_log_owner;

create policy agent_api_owner_read_tokens on agent_api.tokens for select to agent_api_owner using (true);
create policy agent_api_owner_read_log on agent_api.call_log for select to agent_api_owner using (true);
create policy agent_api_log_owner_read_tokens on agent_api.tokens for select to agent_api_log_owner using (true);
create policy agent_api_log_owner_touch_tokens on agent_api.tokens for update to agent_api_log_owner using (true) with check (true);
create policy agent_api_log_owner_insert_log on agent_api.call_log for insert to agent_api_log_owner with check (true);

-- ------------------------------------------------------------
-- Hulpfuncties
-- ------------------------------------------------------------
create or replace function agent_api.rfq_code(p_id uuid)
returns text
language sql immutable
set search_path = ''
as $$ select 'RFQ-' || upper(left(p_id::text, 8)) $$;

-- Sleutel opzoeken op het publieke key_id-deel. De hash-vergelijking in
-- constante tijd gebeurt in de Edge Function.
create or replace function agent_api.token_lookup(p_key_id text)
returns table (id uuid, naam text, token_hash text, scopes text[], ingetrokken boolean)
language sql stable security definer
set search_path = ''
as $$
  select t.id, t.naam, t.token_hash, t.scopes, t.revoked_at is not null
  from agent_api.tokens t
  where t.key_id = p_key_id
$$;

create or replace function agent_api.calls_last_minute(p_token_id uuid)
returns integer
language sql stable security definer
set search_path = ''
as $$
  select count(*)::int
  from agent_api.call_log l
  where l.token_id = p_token_id
    and l.at > now() - interval '1 minute'
$$;

-- ------------------------------------------------------------
-- Leesfuncties (STABLE, SECURITY DEFINER, eigenaar agent_api_owner)
-- Elk antwoord wordt veld per veld opgebouwd.
-- ------------------------------------------------------------

create or replace function agent_api.overzicht()
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'aanvragen_per_status', coalesce((
      select jsonb_object_agg(s.status, s.n)
      from (select r.status, count(*) n from public.rfqs r where r.deleted_at is null group by r.status) s
    ), '{}'::jsonb),
    'aanvragen_totaal', (select count(*) from public.rfqs r where r.deleted_at is null),
    'aanvragen_laatste_30_dagen', (select count(*) from public.rfqs r where r.deleted_at is null and r.created_at > now() - interval '30 days'),
    'offertes_laatste_7_dagen', (
      select count(*) from public.rfq_quotes q join public.rfqs r on r.id = q.rfq_id
      where r.deleted_at is null and q.submitted_at > now() - interval '7 days'),
    'offertes_laatste_30_dagen', (
      select count(*) from public.rfq_quotes q join public.rfqs r on r.id = q.rfq_id
      where r.deleted_at is null and q.submitted_at > now() - interval '30 days'),
    'uitnodigingen_wachtend', (
      select count(*) from public.rfq_invites i join public.rfqs r on r.id = i.rfq_id
      where r.deleted_at is null and i.used_at is null and i.revoked_at is null and i.expires_at > now()
        and not exists (select 1 from public.rfq_quotes q where q.rfq_id = i.rfq_id and q.supplier_id = i.supplier_id)),
    'leveranciers_actief', (select count(*) from public.suppliers s where s.is_active),
    'gegenereerd_op', now()
  )
$$;

create or replace function agent_api.aanvragen(
  p_limit integer,
  p_cursor_at timestamptz,
  p_cursor_id uuid,
  p_sinds timestamptz,
  p_status text,
  p_producttype text,
  p_inclusief_verwijderd boolean
)
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with lim as (select least(greatest(p_limit, 1), 100) n),
  page as (
    select x.*, row_number() over (order by x.created_at desc, x.id desc) rn
    from (
      select r.id, r.created_at, r.customer_name, r.product_type, r.model, r.material, r.quantity,
             r.status, r.sent_at, r.deleted_at
      from public.rfqs r
      where (p_inclusief_verwijderd or r.deleted_at is null)
        and (p_sinds is null or r.created_at >= p_sinds)
        and (p_status is null or r.status = p_status)
        and (p_producttype is null or r.product_type = p_producttype)
        and (p_cursor_at is null or (r.created_at, r.id) < (p_cursor_at, p_cursor_id))
      order by r.created_at desc, r.id desc
      limit (select n from lim) + 1
    ) x
  )
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id,
        'code', agent_api.rfq_code(p.id),
        'klant', p.customer_name,
        'producttype', p.product_type,
        'model', p.model,
        'materiaal', p.material,
        'aantal', p.quantity,
        'status', p.status,
        'aangemaakt_op', p.created_at,
        'verstuurd_op', p.sent_at,
        'verwijderd_op', p.deleted_at,
        'aantal_uitnodigingen', (select count(*) from public.rfq_invites i where i.rfq_id = p.id),
        'aantal_offertes', (select count(*) from public.rfq_quotes q where q.rfq_id = p.id),
        'aantal_bijlagen', (select count(*) from public.rfq_attachments a where a.rfq_id = p.id)
      ) order by p.created_at desc, p.id desc) filter (where p.rn <= (select n from lim)), '[]'::jsonb),
    'heeft_meer', count(*) > (select n from lim),
    'laatste', (select jsonb_build_object('t', x.created_at, 'id', x.id) from page x where x.rn = (select n from lim))
  )
  from page p
$$;

create or replace function agent_api.aanvraag(p_id_lo uuid, p_id_hi uuid)
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with m as (
    select r.id, r.customer_name, r.product_type, r.model, r.material, r.material_id, r.finish, r.quantity,
           r.status, r.created_at, r.sent_at, r.deleted_at, r.length, r.width, r.height, r.thickness, r.shape,
           r.material_table_top, r.material_id_table_top, r.finish_table_top, r.material_table_foot,
           r.material_id_table_foot, r.finish_table_foot, r.finish_top, r.finish_edge, r.finish_color,
           r.usage_environment, r.stain_stop, r.own_fabric_id, r.own_fabric, r.notes
    from public.rfqs r
    where r.id between p_id_lo and p_id_hi
    order by r.id
    limit 2
  )
  select jsonb_build_object(
    'aantal_treffers', (select count(*) from m),
    'aanvraag', (
      select jsonb_build_object(
        'id', r.id,
        'code', agent_api.rfq_code(r.id),
        'klant', r.customer_name,
        'producttype', r.product_type,
        'model', r.model,
        'materiaal', r.material,
        'materiaal_id', r.material_id,
        'afwerking', r.finish,
        'aantal', r.quantity,
        'status', r.status,
        'aangemaakt_op', r.created_at,
        'verstuurd_op', r.sent_at,
        'verwijderd_op', r.deleted_at,
        'afmetingen_cm', jsonb_build_object(
          'lengte', r.length, 'breedte', r.width, 'hoogte', r.height, 'dikte', r.thickness, 'vorm', r.shape),
        'tafelblad', jsonb_build_object(
          'materiaal', r.material_table_top, 'materiaal_id', r.material_id_table_top, 'afwerking', r.finish_table_top),
        'tafelvoet', jsonb_build_object(
          'materiaal', r.material_table_foot, 'materiaal_id', r.material_id_table_foot, 'afwerking', r.finish_table_foot),
        'afwerking_top', r.finish_top,
        'afwerking_rand', r.finish_edge,
        'afwerking_kleur', r.finish_color,
        'gebruiksomgeving', r.usage_environment,
        'vlekstop', r.stain_stop,
        'eigen_stof', case when r.own_fabric_id is null and r.own_fabric is null then null
                           else jsonb_build_object('id', r.own_fabric_id, 'naam', r.own_fabric) end,
        'aantal_offertes', (select count(*) from public.rfq_quotes q where q.rfq_id = r.id),
        'aantal_bijlagen', (select count(*) from public.rfq_attachments a where a.rfq_id = r.id),
        'aantal_berichten', (select count(*) from public.rfq_comments c where c.rfq_id = r.id)
                          + (select count(*) from public.rfq_internal_messages im where im.rfq_id = r.id),
        'uitnodigingen', coalesce((
          select jsonb_agg(jsonb_build_object(
              'leverancier_id', i.supplier_id,
              'leverancier', s.name,
              'deel', i.invite_part,
              'status', case
                  when q.id is not null or i.used_at is not null then 'beantwoord'
                  when i.revoked_at is not null then 'ingetrokken'
                  when i.expires_at <= now() then 'verlopen'
                  else 'open' end,
              'uitgenodigd_op', i.created_at,
              'vervalt_op', i.expires_at,
              'laatst_geopend_op', i.last_access_at,
              'beantwoord_op', coalesce(q.submitted_at, i.used_at),
              'ingetrokken_op', i.revoked_at
            ) order by i.created_at)
          from public.rfq_invites i
          join public.suppliers s on s.id = i.supplier_id
          left join public.rfq_quotes q on q.rfq_id = i.rfq_id and q.supplier_id = i.supplier_id
          where i.rfq_id = r.id
        ), '[]'::jsonb),
        'vrije_tekst_onbetrouwbaar', jsonb_build_object('notities', r.notes)
      )
      from m r
      where (select count(*) from m) = 1
    )
  )
$$;

create or replace function agent_api.offertes(
  p_limit integer,
  p_cursor_at timestamptz,
  p_cursor_id uuid,
  p_sinds timestamptz,
  p_aanvraag uuid,
  p_leverancier uuid
)
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with lim as (select least(greatest(p_limit, 1), 100) n),
  page as (
    select q.*, row_number() over (order by q.submitted_at desc, q.id desc) rn
    from (
      select q.id, q.rfq_id, q.supplier_id, q.base_price, q.volume_m3, q.shipping_cost_calculated,
             q.final_price_calculated, q.currency, q.lead_time_days, q.comment, q.submitted_at, q.area_m2,
             q.pricing_method, q.pricing_formula_version, q.product_price_after_margin,
             q.transport_cost_calculated, q.cost_including_transport, q.retail_multiplier_factor,
             q.pricing_settings_snapshot, q.transport_adjusted_base_price, q.truck_multiplier_factor,
             q.supplier_input_price, q.supplier_input_currency, q.supplier_input_exchange_rate_idr_per_eur,
             q.supplier_input_converted_at, q.supplier_input_exchange_rate_per_eur, q.fabric_meters,
             q.fabric_price_per_meter_eur, q.fabric_cost_eur
      from public.rfq_quotes q
      join public.rfqs r on r.id = q.rfq_id and r.deleted_at is null
      where (p_sinds is null or q.submitted_at >= p_sinds)
        and (p_aanvraag is null or q.rfq_id = p_aanvraag)
        and (p_leverancier is null or q.supplier_id = p_leverancier)
        and (p_cursor_at is null or (q.submitted_at, q.id) < (p_cursor_at, p_cursor_id))
      order by q.submitted_at desc, q.id desc
      limit (select n from lim) + 1
    ) q
  )
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id,
        'aanvraag_id', p.rfq_id,
        'aanvraag_code', agent_api.rfq_code(p.rfq_id),
        'leverancier_id', p.supplier_id,
        'leverancier', (select s.name from public.suppliers s where s.id = p.supplier_id),
        'ingediend_op', p.submitted_at,
        'levertijd_dagen', p.lead_time_days,
        'berekeningswijze', p.pricing_method,
        'formuleversie', p.pricing_formula_version,
        'inkoop', jsonb_build_object(
          'prijs_leverancier', p.supplier_input_price,
          'munt_leverancier', p.supplier_input_currency,
          'wisselkoers_per_eur', p.supplier_input_exchange_rate_per_eur,
          'wisselkoers_idr_per_eur', p.supplier_input_exchange_rate_idr_per_eur,
          'omgerekend_op', p.supplier_input_converted_at,
          'basisprijs_eur', p.base_price),
        'volume_m3', p.volume_m3,
        'oppervlakte_m2', p.area_m2,
        'stof', case when p.fabric_meters is null and p.fabric_cost_eur is null then null
                     else jsonb_build_object('meters', p.fabric_meters,
                                             'prijs_per_meter_eur', p.fabric_price_per_meter_eur,
                                             'kost_eur', p.fabric_cost_eur) end,
        'berekening', jsonb_build_object(
          'product_na_marge_eur', p.product_price_after_margin,
          'transportkost_eur', p.transport_cost_calculated,
          'verzendkost_eur', p.shipping_cost_calculated,
          'kost_incl_transport_eur', p.cost_including_transport,
          'transport_aangepaste_basisprijs_eur', p.transport_adjusted_base_price,
          'retail_factor', p.retail_multiplier_factor,
          'truck_factor', p.truck_multiplier_factor),
        'berekening_details', p.pricing_settings_snapshot,
        'verkoopprijs', p.final_price_calculated,
        'munt', p.currency,
        'vrije_tekst_onbetrouwbaar', jsonb_build_object('opmerking_leverancier', p.comment)
      ) order by p.submitted_at desc, p.id desc) filter (where p.rn <= (select n from lim)), '[]'::jsonb),
    'heeft_meer', count(*) > (select n from lim),
    'laatste', (select jsonb_build_object('t', x.submitted_at, 'id', x.id) from page x where x.rn = (select n from lim))
  )
  from page p
$$;

create or replace function agent_api.wachten_op_leverancier(
  p_limit integer,
  p_cursor_at timestamptz,
  p_cursor_id uuid
)
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with lim as (select least(greatest(p_limit, 1), 100) n),
  page as (
    select x.*, row_number() over (order by x.created_at desc, x.id desc) rn
    from (
      select i.id, i.rfq_id, i.supplier_id, i.invite_part, i.created_at, i.expires_at, i.last_access_at
      from public.rfq_invites i
      join public.rfqs r on r.id = i.rfq_id and r.deleted_at is null
      where i.used_at is null and i.revoked_at is null and i.expires_at > now()
        and not exists (select 1 from public.rfq_quotes q where q.rfq_id = i.rfq_id and q.supplier_id = i.supplier_id)
        and (p_cursor_at is null or (i.created_at, i.id) < (p_cursor_at, p_cursor_id))
      order by i.created_at desc, i.id desc
      limit (select n from lim) + 1
    ) x
  )
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(jsonb_build_object(
        'uitnodiging_id', p.id,
        'aanvraag_id', p.rfq_id,
        'aanvraag_code', agent_api.rfq_code(p.rfq_id),
        'leverancier_id', p.supplier_id,
        'leverancier', (select s.name from public.suppliers s where s.id = p.supplier_id),
        'deel', p.invite_part,
        'uitgenodigd_op', p.created_at,
        'vervalt_op', p.expires_at,
        'laatst_geopend_op', p.last_access_at,
        'dagen_wachtend', floor(extract(epoch from (now() - p.created_at)) / 86400)::int
      ) order by p.created_at desc, p.id desc) filter (where p.rn <= (select n from lim)), '[]'::jsonb),
    'heeft_meer', count(*) > (select n from lim),
    'laatste', (select jsonb_build_object('t', x.created_at, 'id', x.id) from page x where x.rn = (select n from lim))
  )
  from page p
$$;

create or replace function agent_api.leveranciers(
  p_limit integer,
  p_cursor_at timestamptz,
  p_cursor_id uuid,
  p_sinds timestamptz,
  p_alleen_actief boolean
)
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with lim as (select least(greatest(p_limit, 1), 100) n),
  page as (
    select x.*, row_number() over (order by x.created_at desc, x.id desc) rn
    from (
      select s.id, s.name, s.email, s.additional_emails, s.materials, s.is_active, s.created_at,
             s.preferred_language, s.quote_price_currency
      from public.suppliers s
      where (not p_alleen_actief or s.is_active)
        and (p_cursor_at is null or (s.created_at, s.id) < (p_cursor_at, p_cursor_id))
      order by s.created_at desc, s.id desc
      limit (select n from lim) + 1
    ) x
  )
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id,
        'naam', p.name,
        'email', p.email,
        'extra_emails', to_jsonb(p.additional_emails),
        'actief', p.is_active,
        'materialen', to_jsonb(p.materials),
        'gekoppelde_materialen', coalesce((
          select jsonb_agg(m.name order by m.name)
          from public.material_suppliers ms join public.materials m on m.id = ms.material_id
          where ms.supplier_id = p.id), '[]'::jsonb),
        'taal', p.preferred_language,
        'offertemunt', p.quote_price_currency,
        'aangemaakt_op', p.created_at,
        'prijsprofiel', (
          select jsonb_build_object(
            'transportwijze', pp.transport_mode,
            'formuleversie', pp.formula_version,
            'containerprijs_eur', pp.container_price_eur,
            'containervolume_m3', pp.container_volume_m3,
            'productmarge_factor', pp.product_margin_factor,
            'retail_factor', pp.retail_multiplier_factor,
            'truck_factor', pp.truck_multiplier_factor,
            'bijgewerkt_op', pp.updated_at)
          from public.supplier_pricing_profiles pp where pp.supplier_id = p.id),
        'statistiek', (
          select jsonb_build_object(
            'uitnodigingen', count(*),
            'antwoorden', count(q.id),
            'mediaan_antwoordtijd_dagen', round((percentile_cont(0.5) within group (
                order by extract(epoch from (q.submitted_at - i.created_at)) / 86400)
              filter (where q.id is not null and q.submitted_at >= i.created_at))::numeric, 1),
            'laatste_antwoord_op', max(q.submitted_at),
            'sinds', p_sinds)
          from public.rfq_invites i
          join public.rfqs r on r.id = i.rfq_id and r.deleted_at is null
          left join public.rfq_quotes q on q.rfq_id = i.rfq_id and q.supplier_id = i.supplier_id
          where i.supplier_id = p.id and (p_sinds is null or i.created_at >= p_sinds))
      ) order by p.created_at desc, p.id desc) filter (where p.rn <= (select n from lim)), '[]'::jsonb),
    'heeft_meer', count(*) > (select n from lim),
    'laatste', (select jsonb_build_object('t', x.created_at, 'id', x.id) from page x where x.rn = (select n from lim))
  )
  from page p
$$;

create or replace function agent_api.prijzen()
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'algemeen', (
      select jsonb_build_object(
        'containerprijs_eur', ps.container_price_eur,
        'containervolume_m3', ps.container_volume_m3,
        'productmarge_factor', ps.product_margin_factor,
        'verzendmarge_factor', ps.shipping_margin_factor,
        'usd_per_eur', ps.usd_per_eur_rate,
        'idr_per_eur', ps.idr_per_eur_rate,
        'bijgewerkt_op', ps.updated_at)
      from public.pricing_settings ps where ps.id = 1),
    'leveranciersprofielen', coalesce((
      select jsonb_agg(jsonb_build_object(
          'leverancier_id', pp.supplier_id,
          'leverancier', s.name,
          'transportwijze', pp.transport_mode,
          'formuleversie', pp.formula_version,
          'containerprijs_eur', pp.container_price_eur,
          'containervolume_m3', pp.container_volume_m3,
          'productmarge_factor', pp.product_margin_factor,
          'retail_factor', pp.retail_multiplier_factor,
          'truck_factor', pp.truck_multiplier_factor,
          'bijgewerkt_op', pp.updated_at) order by s.name)
      from (select x.supplier_id, x.transport_mode, x.formula_version, x.container_price_eur, x.container_volume_m3, x.product_margin_factor, x.retail_multiplier_factor, x.truck_multiplier_factor, x.updated_at from public.supplier_pricing_profiles x limit 500) pp
      join public.suppliers s on s.id = pp.supplier_id), '[]'::jsonb),
    'blauwsteen_tarieven', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', b.id,
          'leverancier_id', b.supplier_id,
          'leverancier', s.name,
          'materiaal_id', b.material_id,
          'materiaal', m.name,
          'vorm', b.shape_kind,
          'dikte_cm', b.thickness_cm,
          'oppervlakte', b.surface_type,
          'basisprijs_per_m2_eur', b.base_price_per_m2_eur,
          'korting_pct', b.discount_percentage,
          'nettoprijs_per_m2_eur', b.net_price_per_m2_eur,
          'ondersteund', b.is_supported,
          'reden_niet_ondersteund', b.unsupported_reason,
          'bijgewerkt_op', b.updated_at) order by s.name, m.name, b.shape_kind, b.thickness_cm)
      from (select x.id, x.supplier_id, x.material_id, x.shape_kind, x.thickness_cm, x.surface_type, x.base_price_per_m2_eur, x.discount_percentage, x.net_price_per_m2_eur, x.is_supported, x.unsupported_reason, x.updated_at from public.supplier_special_pricing_bluestone_rates x limit 500) b
      join public.suppliers s on s.id = b.supplier_id
      join public.materials m on m.id = b.material_id), '[]'::jsonb),
    'eigen_stoffen', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', f.id, 'naam', f.name, 'prijs_per_meter_eur', f.price_per_meter_eur, 'actief', f.is_active)
        order by f.name)
      from (select x.id, x.name, x.price_per_meter_eur, x.is_active from public.own_fabrics x limit 500) f), '[]'::jsonb),
    'afwerkingspercentages', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', fo.id, 'naam', fo.name, 'afkorting', fo.abbreviation, 'formulepercentage', fo.formula_percentage)
        order by fo.sort_order, fo.name)
      from (select x.id, x.name, x.abbreviation, x.sort_order, x.formula_percentage from public.finish_options x where x.formula_percentage is not null limit 500) fo), '[]'::jsonb)
  )
$$;

create or replace function agent_api.catalogus()
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'materialen', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', m.id,
          'naam', m.name,
          'actief', m.is_active,
          'afwerkingen', to_jsonb(m.finish_options),
          'afwerkingen_top', to_jsonb(m.finish_options_top),
          'afwerkingen_rand', to_jsonb(m.finish_options_edge),
          'afwerkingen_kleur', to_jsonb(m.finish_options_color),
          'producttypes', coalesce((
            select jsonb_agg(pt.name order by pt.sort_order, pt.name)
            from public.material_product_types mpt join public.product_types pt on pt.id = mpt.product_type_id
            where mpt.material_id = m.id), '[]'::jsonb),
          'leveranciers', coalesce((
            select jsonb_agg(s.name order by s.name)
            from public.material_suppliers ms join public.suppliers s on s.id = ms.supplier_id
            where ms.material_id = m.id), '[]'::jsonb)
        ) order by m.name)
      from (select x.id, x.name, x.is_active, x.finish_options, x.finish_options_top, x.finish_options_edge, x.finish_options_color from public.materials x limit 500) m), '[]'::jsonb),
    'producttypes', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', pt.id, 'naam', pt.name, 'volgorde', pt.sort_order, 'detailvelden', pt.detail_fields)
        order by pt.sort_order, pt.name)
      from (select x.id, x.name, x.sort_order, x.detail_fields from public.product_types x limit 500) pt), '[]'::jsonb),
    'afwerkingsopties', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', fo.id, 'naam', fo.name, 'afkorting', fo.abbreviation, 'actief', fo.is_active,
          'volgorde', fo.sort_order, 'formulepercentage', fo.formula_percentage)
        order by fo.sort_order, fo.name)
      from (select x.id, x.name, x.abbreviation, x.is_active, x.sort_order, x.formula_percentage from public.finish_options x limit 500) fo), '[]'::jsonb),
    'eigen_stoffen', coalesce((
      select jsonb_agg(jsonb_build_object('id', f.id, 'naam', f.name, 'actief', f.is_active) order by f.name)
      from (select x.id, x.name, x.price_per_meter_eur, x.is_active from public.own_fabrics x limit 500) f), '[]'::jsonb)
  )
$$;

create or replace function agent_api.berichten(
  p_limit integer,
  p_cursor_at timestamptz,
  p_cursor_id uuid,
  p_sinds timestamptz,
  p_aanvraag uuid,
  p_soort text
)
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with lim as (select least(greatest(p_limit, 1), 100) n),
  alle as (
    (select c.id, 'leverancier'::text soort, c.rfq_id, c.supplier_id, c.author_type, c.author_email, c.body, c.created_at
     from public.rfq_comments c
     join public.rfqs r on r.id = c.rfq_id and r.deleted_at is null
     where (p_soort is null or p_soort = 'leverancier')
       and (p_aanvraag is null or c.rfq_id = p_aanvraag)
       and (p_sinds is null or c.created_at >= p_sinds)
       and (p_cursor_at is null or (c.created_at, c.id) < (p_cursor_at, p_cursor_id))
     order by c.created_at desc, c.id desc
     limit (select n from lim) + 1)
    union all
    (select im.id, 'intern'::text, im.rfq_id, null::uuid, 'internal'::text, im.author_email, im.body, im.created_at
     from public.rfq_internal_messages im
     join public.rfqs r on r.id = im.rfq_id and r.deleted_at is null
     where (p_soort is null or p_soort = 'intern')
       and (p_aanvraag is null or im.rfq_id = p_aanvraag)
       and (p_sinds is null or im.created_at >= p_sinds)
       and (p_cursor_at is null or (im.created_at, im.id) < (p_cursor_at, p_cursor_id))
     order by im.created_at desc, im.id desc
     limit (select n from lim) + 1)
  ),
  page as (
    select a.*, row_number() over (order by a.created_at desc, a.id desc) rn
    from alle a
    order by a.created_at desc, a.id desc
    limit (select n from lim) + 1
  )
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id,
        'soort', p.soort,
        'aanvraag_id', p.rfq_id,
        'aanvraag_code', agent_api.rfq_code(p.rfq_id),
        'leverancier_id', p.supplier_id,
        'leverancier', (select s.name from public.suppliers s where s.id = p.supplier_id),
        'auteur_type', case p.author_type when 'supplier' then 'leverancier' else 'sempre' end,
        'auteur_email', p.author_email,
        'aangemaakt_op', p.created_at,
        'vrije_tekst_onbetrouwbaar', jsonb_build_object('tekst', p.body)
      ) order by p.created_at desc, p.id desc) filter (where p.rn <= (select n from lim)), '[]'::jsonb),
    'heeft_meer', count(*) > (select n from lim),
    'laatste', (select jsonb_build_object('t', x.created_at, 'id', x.id) from page x where x.rn = (select n from lim))
  )
  from page p
$$;

create or replace function agent_api.bijlagen(
  p_limit integer,
  p_cursor_at timestamptz,
  p_cursor_id uuid,
  p_sinds timestamptz,
  p_aanvraag uuid
)
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  with lim as (select least(greatest(p_limit, 1), 100) n),
  page as (
    select x.*, row_number() over (order by x.created_at desc, x.id desc) rn
    from (
      select a.id, a.rfq_id, a.file_name, a.mime_type, a.created_at
      from public.rfq_attachments a
      join public.rfqs r on r.id = a.rfq_id and r.deleted_at is null
      where (p_aanvraag is null or a.rfq_id = p_aanvraag)
        and (p_sinds is null or a.created_at >= p_sinds)
        and (p_cursor_at is null or (a.created_at, a.id) < (p_cursor_at, p_cursor_id))
      order by a.created_at desc, a.id desc
      limit (select n from lim) + 1
    ) x
  )
  select jsonb_build_object(
    'items', coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id,
        'aanvraag_id', p.rfq_id,
        'aanvraag_code', agent_api.rfq_code(p.rfq_id),
        'type', p.mime_type,
        'aangemaakt_op', p.created_at,
        'vrije_tekst_onbetrouwbaar', jsonb_build_object('bestandsnaam', p.file_name)
      ) order by p.created_at desc, p.id desc) filter (where p.rn <= (select n from lim)), '[]'::jsonb),
    'heeft_meer', count(*) > (select n from lim),
    'laatste', (select jsonb_build_object('t', x.created_at, 'id', x.id) from page x where x.rn = (select n from lim))
  )
  from page p
$$;

-- Opslagpad van één bijlage. Wordt alleen binnen de Edge Function gebruikt om
-- een kortlopende downloadlink te maken; het pad gaat nooit naar buiten.
create or replace function agent_api.bijlage_pad(p_id uuid)
returns table (storage_path text, mime_type text)
language sql stable security definer
set search_path = ''
as $$
  select a.storage_path, a.mime_type
  from public.rfq_attachments a
  join public.rfqs r on r.id = a.rfq_id and r.deleted_at is null
  where a.id = p_id
$$;

-- ------------------------------------------------------------
-- Enige schrijvende functie: aanroep loggen en last_used_at bijwerken
-- ------------------------------------------------------------
create or replace function agent_api.log_call(
  p_token_id uuid,
  p_method text,
  p_path text,
  p_status integer
)
returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_naam text;
begin
  if p_token_id is not null then
    select t.naam into v_naam from agent_api.tokens t where t.id = p_token_id;
    if p_status < 400 then
      update agent_api.tokens set last_used_at = now() where id = p_token_id;
    end if;
  end if;
  insert into agent_api.call_log (token_id, token_naam, method, path, status)
  values (p_token_id, v_naam, left(coalesce(p_method, ''), 10), left(coalesce(p_path, ''), 200), p_status);
end;
$$;

-- ------------------------------------------------------------
-- Sleutelbeheer (alleen voor de projecteigenaar, via de SQL-editor)
-- ------------------------------------------------------------
create or replace function agent_api.create_token(p_naam text, p_scopes text[])
returns text
language plpgsql volatile
set search_path = ''
as $$
declare
  v_key_id text := left(replace(gen_random_uuid()::text, '-', ''), 16);
  v_secret text := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  v_key text;
begin
  v_key := 'smpr_agent_' || v_key_id || '_' || v_secret;
  insert into agent_api.tokens (naam, key_id, token_hash, scopes)
  values (p_naam, v_key_id, encode(sha256(convert_to(v_key, 'UTF8')), 'hex'), p_scopes);
  -- Eén keer getoond; daarna bestaat alleen de hash nog.
  return v_key;
end;
$$;

create or replace function agent_api.revoke_token(p_naam text)
returns text
language plpgsql volatile
set search_path = ''
as $$
declare
  v_n integer;
begin
  update agent_api.tokens set revoked_at = now() where naam = p_naam and revoked_at is null;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return 'Geen actieve sleutel met naam ' || p_naam;
  end if;
  return 'Ingetrokken: ' || p_naam;
end;
$$;

-- ------------------------------------------------------------
-- Uitvoerrechten (eerst, zolang de migratierol nog eigenaar is), dan eigenaars
-- ------------------------------------------------------------
revoke execute on all functions in schema agent_api from public;
do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke execute on all functions in schema agent_api from %I', r);
    end if;
  end loop;
end $$;

grant execute on function agent_api.rfq_code(uuid) to agent_api_owner;
grant execute on function
  agent_api.token_lookup(text),
  agent_api.calls_last_minute(uuid),
  agent_api.overzicht(),
  agent_api.aanvragen(integer, timestamptz, uuid, timestamptz, text, text, boolean),
  agent_api.aanvraag(uuid, uuid),
  agent_api.offertes(integer, timestamptz, uuid, timestamptz, uuid, uuid),
  agent_api.wachten_op_leverancier(integer, timestamptz, uuid),
  agent_api.leveranciers(integer, timestamptz, uuid, timestamptz, boolean),
  agent_api.prijzen(),
  agent_api.catalogus(),
  agent_api.berichten(integer, timestamptz, uuid, timestamptz, uuid, text),
  agent_api.bijlagen(integer, timestamptz, uuid, timestamptz, uuid),
  agent_api.bijlage_pad(uuid)
to agent_api_reader;

grant execute on function agent_api.log_call(uuid, text, text, integer) to agent_api_logger;

-- Bij het wisselen van eigenaar gaan de rechten hierboven mee over.
alter function agent_api.rfq_code(uuid) owner to agent_api_owner;
alter function agent_api.token_lookup(text) owner to agent_api_owner;
alter function agent_api.calls_last_minute(uuid) owner to agent_api_owner;
alter function agent_api.overzicht() owner to agent_api_owner;
alter function agent_api.aanvragen(integer, timestamptz, uuid, timestamptz, text, text, boolean) owner to agent_api_owner;
alter function agent_api.aanvraag(uuid, uuid) owner to agent_api_owner;
alter function agent_api.offertes(integer, timestamptz, uuid, timestamptz, uuid, uuid) owner to agent_api_owner;
alter function agent_api.wachten_op_leverancier(integer, timestamptz, uuid) owner to agent_api_owner;
alter function agent_api.leveranciers(integer, timestamptz, uuid, timestamptz, boolean) owner to agent_api_owner;
alter function agent_api.prijzen() owner to agent_api_owner;
alter function agent_api.catalogus() owner to agent_api_owner;
alter function agent_api.berichten(integer, timestamptz, uuid, timestamptz, uuid, text) owner to agent_api_owner;
alter function agent_api.bijlagen(integer, timestamptz, uuid, timestamptz, uuid) owner to agent_api_owner;
alter function agent_api.bijlage_pad(uuid) owner to agent_api_owner;
alter function agent_api.log_call(uuid, text, text, integer) owner to agent_api_log_owner;

-- Tijdelijk CREATE-recht dat alleen nodig was voor het wisselen van eigenaar.
revoke create on schema agent_api from agent_api_owner, agent_api_log_owner;
