-- Toast Test sync backend. ADDITIVE ONLY: creates the `toast_test` schema and `public.toast_test_*` functions.
-- It does not alter or drop any existing schema, table, policy, function or auth setting.
-- Clients reach data only through the SECURITY DEFINER RPCs below (granted to `authenticated` only);
-- the schema itself is not exposed through the Data API, and RLS is on for every table as defense in depth.

create schema if not exists toast_test;
revoke all on schema toast_test from public, anon, authenticated;

create sequence if not exists toast_test.server_seq;

create table if not exists toast_test.businesses (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 120),
  created_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists toast_test.business_members (
  business_id uuid not null references toast_test.businesses(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'manager', 'member')),
  created_at timestamptz not null default now(),
  primary key (business_id, user_id)
);
create index if not exists business_members_user_idx on toast_test.business_members(user_id);

create table if not exists toast_test.records (
  business_id uuid not null references toast_test.businesses(id) on delete cascade,
  entity text not null check (entity in ('order','menu','settings','employee','drawerShift','trainingResult','trainingScenario','auditEvent')),
  record_id text not null check (char_length(record_id) between 1 and 200),
  version integer not null check (version >= 0),
  updated_at_ms bigint not null,
  deleted boolean not null default false,
  device_id text not null default '',
  payload jsonb,
  server_seq bigint not null default nextval('toast_test.server_seq'),
  primary key (business_id, entity, record_id)
);
create index if not exists records_pull_idx on toast_test.records(business_id, server_seq);

create table if not exists toast_test.applied_ops (
  business_id uuid not null references toast_test.businesses(id) on delete cascade,
  op_id text not null check (char_length(op_id) between 1 and 128),
  applied_at timestamptz not null default now(),
  primary key (business_id, op_id)
);

alter table toast_test.businesses enable row level security;
alter table toast_test.business_members enable row level security;
alter table toast_test.records enable row level security;
alter table toast_test.applied_ops enable row level security;

-- Membership helper (definer so policies can use it without recursion).
create or replace function toast_test.is_member(p_business uuid, p_roles text[] default array['owner','manager','member'])
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from toast_test.business_members m
    where m.business_id = p_business and m.user_id = (select auth.uid()) and m.role = any (p_roles)
  );
$$;
revoke all on function toast_test.is_member(uuid, text[]) from public, anon;

-- Read-only policies (no direct write policies: all writes go through the RPCs).
drop policy if exists "members read businesses" on toast_test.businesses;
create policy "members read businesses" on toast_test.businesses for select to authenticated
  using (toast_test.is_member(id));
drop policy if exists "members read membership" on toast_test.business_members;
create policy "members read membership" on toast_test.business_members for select to authenticated
  using (toast_test.is_member(business_id));
drop policy if exists "members read records" on toast_test.records;
create policy "members read records" on toast_test.records for select to authenticated
  using (toast_test.is_member(business_id));
drop policy if exists "members read applied ops" on toast_test.applied_ops;
create policy "members read applied ops" on toast_test.applied_ops for select to authenticated
  using (toast_test.is_member(business_id));

-- ---------------------------------------------------------------------------
-- RPCs (public schema so PostgREST exposes them; every one checks auth.uid()).

create or replace function public.toast_test_my_businesses()
returns table (id uuid, name text, role text)
language sql stable security definer set search_path = ''
as $$
  select b.id, b.name, m.role
  from toast_test.business_members m
  join toast_test.businesses b on b.id = m.business_id
  where m.user_id = (select auth.uid())
  order by b.created_at;
$$;

create or replace function public.toast_test_create_business(p_name text)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_id uuid;
  v_name text := btrim(coalesce(p_name, ''));
begin
  if v_uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if v_name = '' or char_length(v_name) > 120 then raise exception 'business name must be 1-120 characters' using errcode = '22023'; end if;
  if (select count(*) from toast_test.business_members where user_id = v_uid and role = 'owner') >= 20 then
    raise exception 'too many businesses' using errcode = '54000';
  end if;
  insert into toast_test.businesses (name, created_by) values (v_name, v_uid) returning id into v_id;
  insert into toast_test.business_members (business_id, user_id, role) values (v_id, v_uid, 'owner');
  return v_id;
end;
$$;

create or replace function public.toast_test_add_member(p_business uuid, p_email text, p_role text default 'member')
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_user uuid;
begin
  if (select auth.uid()) is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if not toast_test.is_member(p_business, array['owner','manager']) then
    raise exception 'only owners and managers can add members' using errcode = '42501';
  end if;
  if p_role not in ('manager', 'member') then raise exception 'role must be manager or member' using errcode = '22023'; end if;
  select u.id into v_user from auth.users u where lower(u.email) = lower(btrim(p_email)) limit 1;
  if v_user is null then raise exception 'no account with that email; ask them to sign up first' using errcode = 'P0002'; end if;
  insert into toast_test.business_members (business_id, user_id, role) values (p_business, v_user, p_role)
  on conflict (business_id, user_id) do update
    set role = case when toast_test.business_members.role = 'owner' then 'owner' else excluded.role end;
end;
$$;

-- Push: idempotent by op_id. Higher version wins; ties break on updated_at_ms, then device_id.
-- Every op is acknowledged (applied, already applied, or superseded by a newer server copy).
create or replace function public.toast_test_push(p_business uuid, p_records jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  r jsonb;
  v_acked text[] := '{}';
  v_op text;
  v_entity text;
  v_id text;
  v_version integer;
  v_ms bigint;
  v_device text;
  cur record;
begin
  if (select auth.uid()) is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if not toast_test.is_member(p_business) then raise exception 'not a member of this business' using errcode = '42501'; end if;
  if jsonb_typeof(p_records) <> 'array' then raise exception 'p_records must be an array' using errcode = '22023'; end if;
  if jsonb_array_length(p_records) > 500 then raise exception 'at most 500 records per push' using errcode = '54000'; end if;

  -- Serialize pushes per business so server_seq order matches commit order (pull never skips a record).
  perform pg_advisory_xact_lock(hashtextextended('toast_test:' || p_business::text, 0));

  for r in select * from jsonb_array_elements(p_records) loop
    v_op := r->>'op_id';
    v_entity := r->>'entity';
    v_id := r->>'record_id';
    v_version := (r->>'version')::integer;
    v_ms := (r->>'updated_at_ms')::bigint;
    v_device := coalesce(r->>'device_id', '');
    if v_op is null or v_entity is null or v_id is null or v_version is null or v_ms is null then
      raise exception 'record missing op_id, entity, record_id, version or updated_at_ms' using errcode = '22023';
    end if;
    if pg_column_size(r->'payload') > 2000000 then raise exception 'payload too large' using errcode = '54000'; end if;

    if exists (select 1 from toast_test.applied_ops a where a.business_id = p_business and a.op_id = v_op) then
      v_acked := v_acked || v_op;
      continue;
    end if;

    select version, updated_at_ms, device_id into cur
    from toast_test.records
    where business_id = p_business and entity = v_entity and record_id = v_id
    for update;

    if not found then
      insert into toast_test.records (business_id, entity, record_id, version, updated_at_ms, deleted, device_id, payload)
      values (p_business, v_entity, v_id, v_version, v_ms, coalesce((r->>'deleted')::boolean, false), v_device, r->'payload');
    elsif (v_version, v_ms, v_device) > (cur.version, cur.updated_at_ms, cur.device_id) then
      update toast_test.records
      set version = v_version, updated_at_ms = v_ms, deleted = coalesce((r->>'deleted')::boolean, false),
          device_id = v_device, payload = r->'payload', server_seq = nextval('toast_test.server_seq')
      where business_id = p_business and entity = v_entity and record_id = v_id;
    end if;

    insert into toast_test.applied_ops (business_id, op_id) values (p_business, v_op) on conflict do nothing;
    v_acked := v_acked || v_op;
  end loop;

  return jsonb_build_object('acknowledged', to_jsonb(v_acked));
end;
$$;

-- Pull: records changed after a server sequence cursor.
create or replace function public.toast_test_pull(p_business uuid, p_since bigint default 0, p_limit integer default 500)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_limit integer := greatest(1, least(coalesce(p_limit, 500), 1000));
  v_rows jsonb;
  v_count integer;
  v_cursor bigint;
begin
  if (select auth.uid()) is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if not toast_test.is_member(p_business) then raise exception 'not a member of this business' using errcode = '42501'; end if;

  with page as (
    select * from toast_test.records
    where business_id = p_business and server_seq > coalesce(p_since, 0)
    order by server_seq
    limit v_limit + 1
  ), kept as (
    select * from page order by server_seq limit v_limit
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'entity', entity, 'record_id', record_id, 'version', version, 'updated_at_ms', updated_at_ms,
           'deleted', deleted, 'device_id', device_id, 'payload', payload, 'server_seq', server_seq) order by server_seq), '[]'::jsonb),
         (select count(*) from page),
         max(server_seq)
    into v_rows, v_count, v_cursor
  from kept;

  return jsonb_build_object('records', v_rows, 'cursor', coalesce(v_cursor, coalesce(p_since, 0)), 'has_more', v_count > v_limit);
end;
$$;

revoke all on function public.toast_test_my_businesses() from public, anon;
revoke all on function public.toast_test_create_business(text) from public, anon;
revoke all on function public.toast_test_add_member(uuid, text, text) from public, anon;
revoke all on function public.toast_test_push(uuid, jsonb) from public, anon;
revoke all on function public.toast_test_pull(uuid, bigint, integer) from public, anon;
grant execute on function public.toast_test_my_businesses() to authenticated;
grant execute on function public.toast_test_create_business(text) to authenticated;
grant execute on function public.toast_test_add_member(uuid, text, text) to authenticated;
grant execute on function public.toast_test_push(uuid, jsonb) to authenticated;
grant execute on function public.toast_test_pull(uuid, bigint, integer) to authenticated;
