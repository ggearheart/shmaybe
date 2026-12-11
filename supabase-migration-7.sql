-- ===========================================================================
-- Shmaybe — migration 7: the final call
--
-- Safe to re-run. Supabase → SQL Editor → New query → paste → Run.
--
-- Planning ends whether or not it converged. This is the broadcast after it:
-- the host posts the details as they actually stand — which need not be what
-- the date-finder recommended — and gets a short link that says "this is
-- happening, join if you can."
--
-- The link is its own credential. It carries no plan slug, so somebody who
-- was never part of the planning can open it, see what and when and where,
-- and say they'll try, without ever seeing the roster's constraints or being
-- counted in a date search that is already over.
-- ===========================================================================

-- --- Repair first ---------------------------------------------------------
-- An earlier edit of supabase-schema.sql left the pre-migration-6 create_plan
-- in place alongside the new one. Two overloads both accept the five original
-- arguments, so PostgREST cannot choose between them and every attempt to
-- create a plan fails with PGRST203. Drop the old one.
drop function if exists public.create_plan(text, date, date, text, text);

alter table public.activities add column if not exists final_code   text unique;
alter table public.activities add column if not exists finalized_at timestamptz;
alter table public.activities add column if not exists final_note   text not null default '';

-- Short enough to read aloud or retype, from an alphabet with no 0/O/1/l/I.
create or replace function public.shmaybe_code()
returns text language sql volatile as $$
  select string_agg(
    substr('abcdefghjkmnpqrstuvwxyz23456789',
           1 + floor(random() * 30)::int, 1), '')
  from generate_series(1, 7);
$$;

-- Anyone who opens the final link can say they're coming, including people
-- who were never in the plan. They are kept apart from participants on
-- purpose: the date search is over, and a walk-up with no availability on
-- record would otherwise be counted as a constraint on a decision already made.
create table if not exists public.final_rsvps (
  id          uuid primary key default gen_random_uuid(),
  activity_id uuid not null references public.activities(id) on delete cascade,
  name        text not null,
  response    text not null default 'trying',   -- 'coming' | 'trying' | 'cant'
  note        text not null default '',
  edit_token  uuid not null default gen_random_uuid(),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists final_rsvps_activity_idx on public.final_rsvps(activity_id);

alter table public.final_rsvps enable row level security;
revoke all on public.final_rsvps from anon, authenticated;

-- --- Posting the final details -------------------------------------------
-- The host can say what is happening regardless of what the solver concluded,
-- so every detail is settable here in one call.
create or replace function public.finalize_activity(
  p_slug text, p_token uuid, p_activity uuid,
  p_note text default '',
  p_date date default null, p_start_time time default null, p_end_time time default null,
  p_location text default null, p_capacity int default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  v_part uuid := public.shmaybe_auth(p_slug, p_token);
  v_name text;
  v_code text;
  v_date date;
begin
  if v_part is null then raise exception 'Join the plan first'; end if;
  select name into v_name from public.participants where id = v_part;

  if not exists (select 1 from public.activities a
                 where a.id = p_activity and a.plan_id = public.shmaybe_plan_id(p_slug)
                   and (a.proposed_by = v_name or coalesce(a.proposed_by, '') = '')) then
    raise exception 'Only the person who put this up can post the final details';
  end if;

  update public.activities set
    decided_date = coalesce(p_date, decided_date),
    start_time   = coalesce(p_start_time, start_time),
    end_time     = coalesce(p_end_time, end_time),
    location     = coalesce(p_location, location),
    capacity     = case when p_capacity is null then capacity else nullif(p_capacity, 0) end,
    final_note   = coalesce(trim(p_note), final_note)
  where id = p_activity
  returning decided_date into v_date;

  -- "Final" with no date is not a final call; it's still a question.
  if v_date is null then
    raise exception 'A final call needs a date — that is the one detail people act on';
  end if;

  loop
    select final_code into v_code from public.activities where id = p_activity;
    exit when v_code is not null;
    begin
      update public.activities set final_code = public.shmaybe_code() where id = p_activity;
    exception when unique_violation then
      null;   -- astronomically unlikely; just draw again
    end;
  end loop;

  update public.activities set finalized_at = coalesce(finalized_at, now()) where id = p_activity;

  -- Keep the date inside the window so it stays visible in candidate lists.
  update public.plans set
    window_start = least(window_start, v_date),
    window_end   = greatest(window_end, v_date),
    updated_at   = now()
  where id = public.shmaybe_plan_id(p_slug);

  return jsonb_build_object('code', v_code, 'date', v_date);
end;
$$;

create or replace function public.unfinalize_activity(p_slug text, p_token uuid, p_activity uuid)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  v_part uuid := public.shmaybe_auth(p_slug, p_token);
  v_name text;
begin
  if v_part is null then raise exception 'Join the plan first'; end if;
  select name into v_name from public.participants where id = v_part;

  -- The code is kept, so an old link starts working again if it is reposted
  -- rather than silently pointing at nothing forever.
  update public.activities set finalized_at = null
   where id = p_activity and plan_id = public.shmaybe_plan_id(p_slug)
     and (proposed_by = v_name or coalesce(proposed_by, '') = '');

  if not found then raise exception 'Only the person who put this up can take it back'; end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- --- The public page ------------------------------------------------------
-- Deliberately narrow: what, when, where, who is coming. No plan slug, no
-- constraints, no roster internals.
create or replace function public.get_final(p_code text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'code', a.final_code,
    'title', a.title,
    'detail', a.detail,
    'notes', a.notes,
    'finalNote', a.final_note,
    'date', a.decided_date,
    'startTime', a.start_time,
    'endTime', a.end_time,
    'location', a.location,
    'locationUrl', a.location_url,
    'capacity', a.capacity,
    'host', a.proposed_by,
    'finalizedAt', a.finalized_at,
    -- People from the plan who said yes, by first name only.
    'fromPlan', coalesce((
      select jsonb_agg(p.name order by p.name)
      from public.interests i
      join public.participants p on p.id = i.participant_id
      where i.activity_id = a.id and i.level = 'yes'), '[]'::jsonb),
    'walkUps', coalesce((
      select jsonb_agg(jsonb_build_object('name', f.name, 'response', f.response, 'note', f.note)
             order by f.created_at)
      from public.final_rsvps f
      where f.activity_id = a.id and f.response <> 'cant'), '[]'::jsonb)
  )
  from public.activities a
  where a.final_code = p_code and a.finalized_at is not null and not a.archived;
$$;

create or replace function public.final_rsvp(
  p_code text, p_name text, p_response text default 'trying', p_note text default '')
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  v_act uuid;
  v_id uuid;
  v_token uuid;
begin
  if coalesce(trim(p_name), '') = '' then raise exception 'What should we call you?'; end if;
  if p_response not in ('coming', 'trying', 'cant') then
    raise exception 'Unknown response %', p_response;
  end if;

  select id into v_act from public.activities
   where final_code = p_code and finalized_at is not null and not archived;
  if v_act is null then raise exception 'That link is not live'; end if;

  insert into public.final_rsvps (activity_id, name, response, note)
  values (v_act, trim(p_name), p_response, coalesce(trim(p_note), ''))
  returning id, edit_token into v_id, v_token;

  return jsonb_build_object('id', v_id, 'token', v_token);
end;
$$;

create or replace function public.update_final_rsvp(
  p_code text, p_token uuid, p_response text, p_note text default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare v_act uuid;
begin
  if p_response not in ('coming', 'trying', 'cant') then
    raise exception 'Unknown response %', p_response;
  end if;
  select id into v_act from public.activities
   where final_code = p_code and finalized_at is not null and not archived;
  if v_act is null then raise exception 'That link is not live'; end if;

  update public.final_rsvps set
    response = p_response,
    note = coalesce(p_note, note),
    updated_at = now()
  where activity_id = v_act and edit_token = p_token;

  if not found then raise exception 'That reply is not yours'; end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- The activity page needs to know whether a final call is posted, and its code.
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
               'finalCode', a.final_code, 'finalizedAt', a.finalized_at,
               'finalNote', a.final_note,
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

-- --- Grants ---------------------------------------------------------------
revoke execute on function
  public.shmaybe_code(),
  public.finalize_activity(text, uuid, uuid, text, date, time, time, text, int),
  public.unfinalize_activity(text, uuid, uuid),
  public.get_final(text),
  public.final_rsvp(text, text, text, text),
  public.update_final_rsvp(text, uuid, text, text)
from public;

grant execute on function
  public.finalize_activity(text, uuid, uuid, text, date, time, time, text, int),
  public.unfinalize_activity(text, uuid, uuid),
  public.get_final(text),
  public.final_rsvp(text, text, text, text),
  public.update_final_rsvp(text, uuid, text, text)
to anon, authenticated;
-- shmaybe_code stays internal.
