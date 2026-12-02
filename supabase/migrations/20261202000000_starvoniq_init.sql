-- StarVoniq Client Inquiry Agent
-- Initial schema: clients, conversations, messages, requirements, agent runs.
-- Run this in the Supabase SQL editor, or apply it as a migration.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table if not exists public.clients (
  id uuid primary key default gen_random_uuid(),
  email text not null unique,
  name text,
  company text,
  phone text,
  status text not null default 'active'
    check (status in ('active', 'archived')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.clients(id) on delete cascade,
  gmail_thread_id text not null unique,
  subject text,
  status text not null default 'open'
    check (status in (
      'open',
      'qualifying',
      'awaiting_client',
      'consultation_requested',
      'needs_human',
      'closed'
    )),
  summary text,
  last_message_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  gmail_message_id text not null unique,
  direction text not null check (direction in ('inbound', 'outbound')),
  from_email text not null,
  to_email text,
  subject text,
  body_text text,
  body_html text,
  raw jsonb,
  sent_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.project_requirements (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null unique
    references public.conversations(id) on delete cascade,
  client_id uuid not null references public.clients(id) on delete cascade,
  service_type text,
  project_summary text,
  goals text[] not null default '{}',
  features jsonb not null default '[]'::jsonb,
  budget_min numeric,
  budget_max numeric,
  currency text not null default 'KES',
  timeline text,
  tech_constraints text[] not null default '{}',
  missing_fields text[] not null default '{}',
  confidence numeric check (confidence between 0 and 1),
  consultation_requested boolean not null default false,
  source_message_id uuid references public.messages(id) on delete set null,
  extracted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.agent_runs (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid references public.conversations(id) on delete cascade,
  message_id uuid references public.messages(id) on delete set null,
  workflow text not null,
  status text not null
    check (status in ('started', 'succeeded', 'failed', 'skipped')),
  model text,
  tokens_in integer,
  tokens_out integer,
  error text,
  metadata jsonb not null default '{}'::jsonb,
  started_at timestamptz not null default now(),
  finished_at timestamptz
);

-- ---------------------------------------------------------------------------
-- Indexes
-- ---------------------------------------------------------------------------

create index if not exists conversations_client_idx
  on public.conversations (client_id);

create index if not exists conversations_status_idx
  on public.conversations (status);

create index if not exists messages_conversation_idx
  on public.messages (conversation_id);

create index if not exists messages_sent_idx
  on public.messages (sent_at desc);

create index if not exists agent_runs_conversation_idx
  on public.agent_runs (conversation_id, started_at desc);

-- ---------------------------------------------------------------------------
-- updated_at trigger
-- ---------------------------------------------------------------------------

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists clients_set_updated_at on public.clients;
create trigger clients_set_updated_at
  before update on public.clients
  for each row execute function public.set_updated_at();

drop trigger if exists conversations_set_updated_at on public.conversations;
create trigger conversations_set_updated_at
  before update on public.conversations
  for each row execute function public.set_updated_at();

drop trigger if exists requirements_set_updated_at on public.project_requirements;
create trigger requirements_set_updated_at
  before update on public.project_requirements
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- RPC: upsert an inbound inquiry and return the ids the workflow needs.
-- Idempotent on Gmail message id, so n8n retries do not duplicate rows.
-- ---------------------------------------------------------------------------

create or replace function public.upsert_inquiry(
  p_email text,
  p_thread_id text,
  p_message_id text,
  p_from_email text,
  p_name text default null,
  p_subject text default null,
  p_to_email text default null,
  p_body_text text default null,
  p_sent_at timestamptz default now()
)
returns table (client_id uuid, conversation_id uuid, message_id uuid)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_client_id uuid;
  v_conversation_id uuid;
  v_message_id uuid;
begin
  insert into public.clients (email, name)
  values (lower(trim(p_email)), nullif(trim(p_name), ''))
  on conflict (email) do update
    set name = coalesce(excluded.name, public.clients.name),
        updated_at = now()
  returning id into v_client_id;

  insert into public.conversations (
    client_id, gmail_thread_id, subject, last_message_at
  ) values (
    v_client_id, p_thread_id, p_subject, coalesce(p_sent_at, now())
  )
  on conflict (gmail_thread_id) do update
    set last_message_at = greatest(
          public.conversations.last_message_at,
          excluded.last_message_at
        ),
        subject = coalesce(public.conversations.subject, excluded.subject),
        updated_at = now()
  returning id into v_conversation_id;

  insert into public.messages (
    conversation_id, gmail_message_id, direction, from_email,
    to_email, subject, body_text, sent_at
  ) values (
    v_conversation_id, p_message_id, 'inbound',
    lower(trim(p_from_email)), nullif(trim(p_to_email), ''),
    p_subject, p_body_text, coalesce(p_sent_at, now())
  )
  on conflict (gmail_message_id) do nothing
  returning id into v_message_id;

  if v_message_id is null then
    select m.id into v_message_id
    from public.messages m
    where m.gmail_message_id = p_message_id;
  end if;

  return query select v_client_id, v_conversation_id, v_message_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC: persist the model result and update the conversation state.
-- ---------------------------------------------------------------------------

create or replace function public.save_agent_result(
  p_conversation_id uuid,
  p_client_id uuid,
  p_message_id uuid,
  p_result jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_req jsonb := coalesce(p_result->'requirements', '{}'::jsonb);
  v_status text := coalesce(p_result->>'status', 'qualifying');
  v_requirement_id uuid;
begin
  insert into public.project_requirements (
    conversation_id, client_id, service_type, project_summary,
    goals, features, budget_min, budget_max, currency, timeline,
    tech_constraints, missing_fields, confidence, consultation_requested,
    source_message_id, extracted_at, updated_at
  ) values (
    p_conversation_id,
    p_client_id,
    nullif(v_req->>'service_type', ''),
    nullif(v_req->>'project_summary', ''),
    array(select jsonb_array_elements_text(coalesce(v_req->'goals', '[]'::jsonb))),
    coalesce(v_req->'features', '[]'::jsonb),
    nullif(v_req->>'budget_min', '')::numeric,
    nullif(v_req->>'budget_max', '')::numeric,
    coalesce(nullif(v_req->>'currency', ''), 'KES'),
    nullif(v_req->>'timeline', ''),
    array(select jsonb_array_elements_text(coalesce(v_req->'tech_constraints', '[]'::jsonb))),
    array(select jsonb_array_elements_text(coalesce(v_req->'missing_fields', '[]'::jsonb))),
    nullif(v_req->>'confidence', '')::numeric,
    coalesce((v_req->>'consultation_requested')::boolean, false),
    p_message_id,
    now(),
    now()
  )
  on conflict (conversation_id) do update set
    service_type = excluded.service_type,
    project_summary = excluded.project_summary,
    goals = excluded.goals,
    features = excluded.features,
    budget_min = excluded.budget_min,
    budget_max = excluded.budget_max,
    currency = excluded.currency,
    timeline = excluded.timeline,
    tech_constraints = excluded.tech_constraints,
    missing_fields = excluded.missing_fields,
    confidence = excluded.confidence,
    consultation_requested = excluded.consultation_requested,
    source_message_id = excluded.source_message_id,
    extracted_at = now(),
    updated_at = now()
  returning id into v_requirement_id;

  update public.conversations
  set status = case
        when coalesce((v_req->>'consultation_requested')::boolean, false)
          then 'consultation_requested'
        when v_status in (
          'open', 'qualifying', 'awaiting_client',
          'consultation_requested', 'needs_human', 'closed'
        ) then v_status
        else 'qualifying'
      end,
      summary = coalesce(nullif(p_result->>'summary', ''), summary),
      updated_at = now()
  where id = p_conversation_id;

  insert into public.agent_runs (
    conversation_id, message_id, workflow, status, model,
    tokens_in, tokens_out, metadata, finished_at
  ) values (
    p_conversation_id,
    p_message_id,
    'inquiry-intake-v1',
    'succeeded',
    nullif(p_result->>'model', ''),
    nullif(p_result->>'tokens_in', '')::integer,
    nullif(p_result->>'tokens_out', '')::integer,
    p_result,
    now()
  );

  return v_requirement_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Access control
-- Supabase's service_role bypasses RLS. The workflow uses the service role
-- only on the server. Anonymous clients get no policies.
-- ---------------------------------------------------------------------------

alter table public.clients enable row level security;
alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.project_requirements enable row level security;
alter table public.agent_runs enable row level security;

grant usage on schema public to service_role;
grant select, insert, update, delete on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to service_role;
grant execute on all functions in schema public to service_role;
grant execute on function public.upsert_inquiry(
  text, text, text, text, text, text, text, text, timestamptz
) to service_role;
grant execute on function public.save_agent_result(
  uuid, uuid, uuid, jsonb
) to service_role;
