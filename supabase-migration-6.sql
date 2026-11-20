-- ===========================================================================
-- Shmaybe — migration 6: the activity page
--
-- Safe to re-run. Supabase → SQL Editor → New query → paste → Run.
--
-- Until now an activity was a title and a line of detail, and the app's whole
-- job was finding a date. The activity is now the thing itself: it carries a
-- time, a place, notes and a cap, and it can be *set* — which is what every
-- path here is trying to reach.
--
-- Two ways in, chosen once when the activity is created:
--   'fixed' — you know when; everyone says yes / no / maybe to that date, and
--             anyone who can't make it can counter with a date that works.
--   'open'  — you only know what; the date-finder grows a date out of
--             everyone's constraints, and the host sets it when it's clear.
-- ===========================================================================

alter table public.activities add column if not exists mode          text not null default 'open';
alter table public.activities add column if not exists decided_date  date;
alter table public.activities add column if not exists start_time    time;
alter table public.activities add column if not exists end_time      time;
alter table public.activities add column if not exists location      text not null default '';
alter table public.activities add column if not exists location_url  text not null default '';
alter table public.activities add column if not exists notes         text not null default '';
alter table public.activities add column if not exists capacity      int;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'activities_mode_chk') then
    alter table public.activities
      add constraint activities_mode_chk check (mode in ('fixed', 'open'));
  end if;
end $$;

-- A counter-proposal: "can't do the 5th, but the 12th works." It never changes
-- the activity on its own — it tells the host what a different date would buy
-- them, and they decide.
create table if not exists public.date_proposals (
  id             uuid primary key default gen_random_uuid(),
  activity_id    uuid not null references public.activities(id) on delete cascade,
  participant_id uuid not null references public.participants(id) on delete cascade,
  proposed_date  date not null,
  start_time     time,
  note           text not null default '',
  created_at     timestamptz not null default now(),
  unique (activity_id, participant_id, proposed_date)
);
create index if not exists date_proposals_activity_idx on public.date_proposals(activity_id);

alter table public.date_proposals enable row level security;
revoke all on public.date_proposals from anon, authenticated;

-- --- Creating -------------------------------------------------------------
-- Extra parameters all carry defaults, so a client that only knows the old
-- five keeps working.
drop function if exists public.create_plan(text, date, date, text, text);

create or replace function public.create_plan(
  p_title text, p_start date, p_end date, p_activity text, p_name text,
  p_mode text default 'open',
  p_date date default null,
  p_start_time time default null,
  p_end_time time default null,
  p_location text default '',
  p_notes text default '',
  p_capacity int default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  v_slug text; v_plan uuid; v_act uuid; v_part uuid;
  v_token uuid := gen_random_uuid();
  v_name text := coalesce(nullif(trim(p_activity), ''), nullif(trim(p_title), ''));
  v_mode text := case when p_mode = 'fixed' then 'fixed' else 'open' end;
  v_from date := p_start;
  v_to   date := p_end;
begin
  if coalesce(v_name, '') = '' then raise exception 'Say what you want to do'; end if;

  -- A fixed activity needs its date; the window is only there so the solver
  -- has something to work with if it ever opens up.
  if v_mode = 'fixed' then
    if p_date is null then raise exception 'A date is needed when you already know when'; end if;
    v_from := least(coalesce(v_from, p_date), p_date);
    v_to   := greatest(coalesce(v_to, p_date), p_date);
  end if;
  if v_from is null or v_to is null then raise exception 'When could this happen?'; end if;
  if v_to < v_from then raise exception 'The window ends before it starts'; end if;

  loop
    v_slug := public.shmaybe_slug();
    exit when not exists (select 1 from public.plans where slug = v_slug);
  end loop;

  insert into public.plans (slug, title, window_start, window_end)
  values (v_slug, v_name, v_from, v_to) returning id into v_plan;

  insert into public.activities (plan_id, title, proposed_by, mode, decided_date,
                                 start_time, end_time, location, notes, capacity)
  values (v_plan, v_name, coalesce(trim(p_name), ''), v_mode, p_date,
          p_start_time, p_end_time, coalesce(trim(p_location), ''),
          coalesce(trim(p_notes), ''), nullif(p_capacity, 0))
  returning id into v_act;

  if coalesce(trim(p_name), '') <> '' then
    insert into public.participants (plan_id, name, claim_token)
    values (v_plan, trim(p_name), v_token) returning id into v_part;
    insert into public.interests (participant_id, activity_id, level)
    values (v_part, v_act, 'yes');
    update public.plans set created_by = v_part where id = v_plan;
  end if;

  return jsonb_build_object('slug', v_slug, 'participantId', v_part,
                            'token', v_token, 'activityId', v_act);
end;
$$;

-- An alternative put up later inherits the window's openness by default; the
-- caller says if it already has a date.
create or replace function public.add_activity(
  p_slug text, p_token uuid, p_title text, p_detail text default '',
  p_mode text default 'open', p_date date default null, p_start_time time default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  v_part uuid := public.shmaybe_auth(p_slug, p_token);
  v_plan uuid := public.shmaybe_plan_id(p_slug);
  v_name text;
  v_act  uuid;
  v_mode text := case when p_mode = 'fixed' then 'fixed' else 'open' end;
begin
  if v_part is null then raise exception 'Join the plan before proposing something'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'The activity needs a name'; end if;
  if v_mode = 'fixed' and p_date is null then raise exception 'A fixed activity needs its date'; end if;
  if (select count(*) from public.activities where plan_id = v_plan and not archived) >= 12 then
    raise exception 'That is already a dozen options — retire one first';
  end if;

  select name into v_name from public.participants where id = v_part;

  insert into public.activities (plan_id, title, detail, proposed_by, mode, decided_date, start_time)
  values (v_plan, trim(p_title), coalesce(trim(p_detail), ''), v_name, v_mode, p_date, p_start_time)
  returning id into v_act;

  insert into public.interests (participant_id, activity_id, level)
  values (v_part, v_act, 'yes') on conflict do nothing;

  return jsonb_build_object('activityId', v_act);
end;
$$;

-- --- Editing the activity itself ------------------------------------------
-- One patch call for everything on the page. Whoever put the idea up owns it;
-- an idea nobody claims belongs to the plan.
create or replace function public.update_activity_details(
  p_slug text, p_token uuid, p_activity uuid, p_patch jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  v_part uuid := public.shmaybe_auth(p_slug, p_token);
  v_name text;
begin
  if v_part is null then raise exception 'Join the plan first'; end if;
  select name into v_name from public.participants where id = v_part;

  update public.activities set
    title        = coalesce(nullif(trim(p_patch->>'title'), ''), title),
    detail       = coalesce(p_patch->>'detail', detail),
    notes        = coalesce(p_patch->>'notes', notes),
    location     = coalesce(p_patch->>'location', location),
    location_url = coalesce(p_patch->>'locationUrl', location_url),
    capacity     = case when p_patch ? 'capacity'
                     then nullif((p_patch->>'capacity')::int, 0) else capacity end,
    decided_date = case when p_patch ? 'date'
                     then nullif(p_patch->>'date', '')::date else decided_date end,
    start_time   = case when p_patch ? 'startTime'
                     then nullif(p_patch->>'startTime', '')::time else start_time end,
    end_time     = case when p_patch ? 'endTime'
                     then nullif(p_patch->>'endTime', '')::time else end_time end
  where id = p_activity
    and plan_id = public.shmaybe_plan_id(p_slug)
    and (proposed_by = v_name or coalesce(proposed_by, '') = '');

  if not found then raise exception 'Only the person who put this up can edit it'; end if;

  -- Setting a date outside the search window would hide it from every view
  -- that lists candidates, so widen the window to contain it.
  if p_patch ? 'date' and nullif(p_patch->>'date', '') is not null then
    update public.plans set
      window_start = least(window_start, (p_patch->>'date')::date),
      window_end   = greatest(window_end, (p_patch->>'date')::date),
      updated_at   = now()
    where id = public.shmaybe_plan_id(p_slug);
  end if;

  return jsonb_build_object('ok', true);
end;
$$;

-- --- Counter-proposals ----------------------------------------------------
create or replace function public.propose_date(
  p_slug text, p_token uuid, p_activity uuid, p_date date,
  p_start_time time default null, p_note text default '')
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare v_part uuid := public.shmaybe_auth(p_slug, p_token);
begin
  if v_part is null then raise exception 'Join before suggesting a date'; end if;
  if p_date is null then raise exception 'Which date?'; end if;
  if not exists (select 1 from public.activities a
                 where a.id = p_activity and a.plan_id = public.shmaybe_plan_id(p_slug)) then
    raise exception 'That activity is not part of this plan';
  end if;

  insert into public.date_proposals (activity_id, participant_id, proposed_date, start_time, note)
  values (p_activity, v_part, p_date, p_start_time, coalesce(trim(p_note), ''))
  on conflict (activity_id, participant_id, proposed_date) do update
    set start_time = excluded.start_time, note = excluded.note;

  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.withdraw_date_proposal(
  p_slug text, p_token uuid, p_proposal uuid)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare v_part uuid := public.shmaybe_auth(p_slug, p_token);
begin
  if v_part is null then raise exception 'Not yours to withdraw'; end if;
  delete from public.date_proposals where id = p_proposal and participant_id = v_part;
  if not found then raise exception 'That suggestion is not yours'; end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- --- Reading --------------------------------------------------------------
create or replace function public.get_plan(p_slug text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', pl.id,
    'slug', pl.slug,
    'title', coalesce((
      select a.title from public.activities a
      where a.plan_id = pl.id and not a.archived
      order by a.created_at limit 1), pl.title),
    'ownerId', public.shmaybe_owner(pl.id),
    'window', jsonb_build_object('start', pl.window_start, 'end', pl.window_end),
    'updatedAt', pl.updated_at,
    'activities', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'title', a.title, 'detail', a.detail,
               'proposedBy', a.proposed_by, 'createdAt', a.created_at,
               'mode', a.mode,
               'date', a.decided_date,
               'startTime', a.start_time, 'endTime', a.end_time,
               'location', a.location, 'locationUrl', a.location_url,
               'notes', a.notes, 'capacity', a.capacity,
               'proposals', coalesce((
                 select jsonb_agg(jsonb_build_object(
                          'id', dp.id, 'participantId', dp.participant_id,
                          'date', dp.proposed_date, 'startTime', dp.start_time,
                          'note', dp.note) order by dp.proposed_date)
                 from public.date_proposals dp where dp.activity_id = a.id), '[]'::jsonb))
             order by a.created_at)
      from public.activities a
      where a.plan_id = pl.id and not a.archived), '[]'::jsonb),
    'participants', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'name', p.name,
               'claimed', p.claim_token is not null,
               'invitedBy', p.invited_by,
               'weekdays', p.weekdays, 'blackouts', p.blackouts,
               'blackoutRanges', p.blackout_ranges, 'onlyDates', p.only_dates,
               'noticeDays', p.notice_days, 'note', p.note, 'unlocks', p.unlocks,
               'updatedAt', p.updated_at,
               'interests', coalesce((
                 select jsonb_object_agg(i.activity_id,
                          jsonb_build_object('level', i.level, 'note', i.note))
                 from public.interests i where i.participant_id = p.id), '{}'::jsonb))
             order by p.created_at)
      from public.participants p
      where p.plan_id = pl.id), '[]'::jsonb)
  )
  from public.plans pl
  where pl.slug = p_slug;
$$;

create or replace function public.plan_pulse(p_slug text)
returns timestamptz language sql stable security definer set search_path = public as $$
  select greatest(
    pl.updated_at,
    coalesce((select max(p.updated_at) from public.participants p where p.plan_id = pl.id), pl.updated_at),
    coalesce((select max(i.updated_at) from public.interests i
              join public.participants p on p.id = i.participant_id
              where p.plan_id = pl.id), pl.updated_at),
    coalesce((select max(a.created_at) from public.activities a where a.plan_id = pl.id), pl.updated_at),
    coalesce((select max(dp.created_at) from public.date_proposals dp
              join public.activities a on a.id = dp.activity_id
              where a.plan_id = pl.id), pl.updated_at))
  from public.plans pl where pl.slug = p_slug;
$$;

-- --- Grants ---------------------------------------------------------------
revoke execute on function
  public.create_plan(text, date, date, text, text, text, date, time, time, text, text, int),
  public.add_activity(text, uuid, text, text, text, date, time),
  public.update_activity_details(text, uuid, uuid, jsonb),
  public.propose_date(text, uuid, uuid, date, time, text),
  public.withdraw_date_proposal(text, uuid, uuid)
from public;

grant execute on function
  public.create_plan(text, date, date, text, text, text, date, time, time, text, text, int),
  public.add_activity(text, uuid, text, text, text, date, time),
  public.update_activity_details(text, uuid, uuid, jsonb),
  public.propose_date(text, uuid, uuid, date, time, text),
  public.withdraw_date_proposal(text, uuid, uuid)
to anon, authenticated;
