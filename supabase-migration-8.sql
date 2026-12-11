-- ===========================================================================
-- Shmaybe — migration 8: cards for the home page
--
-- Safe to re-run. Supabase → SQL Editor → New query → paste → Run.
--
-- The browser remembers which plans it is in, but only their names as they
-- were when it joined — no dates, so it cannot tell what is coming up from
-- what already happened. One call turns a list of slugs into the few facts
-- the home page needs, instead of fetching every plan in full.
-- ===========================================================================

create or replace function public.get_plan_cards(p_slugs text[])
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(card), '[]'::jsonb) from (
    select jsonb_build_object(
             'slug', pl.slug,
             'activityId', a.id,
             'title', a.title,
             'detail', a.detail,
             'date', a.decided_date,
             'startTime', a.start_time,
             'location', a.location,
             'mode', a.mode,
             'finalCode', case when a.finalized_at is not null then a.final_code end,
             'activityCount', (select count(*) from public.activities x
                                where x.plan_id = pl.id and not x.archived),
             'peopleCount', (select count(*) from public.participants p
                              where p.plan_id = pl.id),
             'comingCount', (select count(*) from public.interests i
                              where i.activity_id = a.id and i.level = 'yes')
           ) as card
    from public.plans pl
    join unnest(p_slugs[1:60]) as want(slug) on want.slug = pl.slug
    -- One representative activity per plan: whatever is happening next. A
    -- plan still being worked out has no date, which is not the same as being
    -- over, so undated sorts ahead of anything already past.
    cross join lateral (
      select x.* from public.activities x
      where x.plan_id = pl.id and not x.archived
      order by
        (case when x.decided_date is null then 1
              when x.decided_date >= current_date then 0
              else 2 end),
        (case when x.decided_date >= current_date then x.decided_date end) asc nulls last,
        (case when x.decided_date <  current_date then x.decided_date end) desc nulls last,
        x.created_at asc
      limit 1
    ) a
  ) cards;
$$;

revoke execute on function public.get_plan_cards(text[]) from public;
grant execute on function public.get_plan_cards(text[]) to anon, authenticated;
