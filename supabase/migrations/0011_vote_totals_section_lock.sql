-- IIMK Campus Hub, update 11: election choices kept only as totals; batch, section and hostel locked.
-- Run once in Supabase: SQL Editor -> New query -> paste -> Run. Safe to run twice. Needs 0006-0009 first.
-- Supabase will warn about a "destructive operation": this PERMANENTLY DELETES the old per-vote ballots
-- (poll_ballots) after adding them up. The totals are kept. That is the point of this update.

-------------------------------------------------------------------------------
-- 1. Elections: totals instead of ballots
-- Before, each vote was its own row in poll_ballots. It had no name, but Postgres stamps every row with
-- the transaction that wrote it, so anyone with SQL access could pair ballots with voters. Now a vote only
-- raises a counter. Every counter of the poll is rewritten on every vote, so they all carry the same stamp.
-- (Someone with SQL access who watches the totals change while people vote can still work votes out.)
-------------------------------------------------------------------------------

create table if not exists public.poll_totals (
  option_id bigint primary key references public.poll_options (id) on delete cascade,
  poll_id   uuid not null references public.polls (id) on delete cascade,
  votes     int not null default 0
);
create index if not exists poll_totals_poll_idx on public.poll_totals (poll_id);
alter table public.poll_totals enable row level security; -- no policies: only the functions below use it
revoke all on public.poll_totals from anon, authenticated;
grant all on public.poll_totals to service_role;

create or replace function public.poll_create(
  p_title text, p_details text, p_secret boolean, p_year text, p_section text,
  p_closes timestamptz, p_options text[], p_hostel text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  pid uuid;
  opts text[];
begin
  if not public.is_admin() then
    raise exception 'Only council admins can start polls.';
  end if;
  if char_length(trim(coalesce(p_title, ''))) not between 1 and 140 then
    raise exception 'Write the question (up to 140 characters).';
  end if;
  if p_closes is null or p_closes <= now() + interval '5 minutes' or p_closes > now() + interval '60 days' then
    raise exception 'Pick a closing time between a few minutes and 60 days from now.';
  end if;
  if nullif(p_section, '') is not null and nullif(p_year, '') is null then
    raise exception 'Pick the year for a section poll.';
  end if;
  select array_agg(o order by i) into opts
  from (
    select distinct on (lower(trim(o))) left(trim(o), 100) o, i
    from unnest(p_options) with ordinality as t(o, i)
    where trim(coalesce(o, '')) <> ''
    order by lower(trim(o)), i
  ) d;
  if coalesce(array_length(opts, 1), 0) not between 2 and 12 then
    raise exception 'Give between 2 and 12 different options.';
  end if;
  insert into public.polls (title, details, secret, year, section, hostel, closes_at)
  values (trim(p_title), nullif(left(trim(coalesce(p_details, '')), 1000), ''), coalesce(p_secret, false),
          nullif(p_year, ''), nullif(p_section, ''), nullif(p_hostel, ''), p_closes)
  returning id into pid;
  insert into public.poll_options (poll_id, label, sort)
  select pid, o, i from unnest(opts) with ordinality as t(o, i);
  return pid;
end;
$$;

-- Every option of an election gets a counter, however the option was added.
create or replace function public.poll_options_total()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (select 1 from public.polls p where p.id = new.poll_id and p.secret) then
    insert into public.poll_totals (option_id, poll_id) values (new.id, new.poll_id) on conflict (option_id) do nothing;
  end if;
  return new;
end;
$$;
drop trigger if exists poll_options_total on public.poll_options;
create trigger poll_options_total after insert on public.poll_options
  for each row execute function public.poll_options_total();

create or replace function public.poll_vote(p_poll uuid, p_option bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  p public.polls;
  me public.profiles;
begin
  if not public.is_campus_user() then
    raise exception 'Sign in with your campus email to vote.';
  end if;
  select * into me from public.profiles where id = auth.uid();
  if not found then
    raise exception 'Set up your profile first.';
  end if;
  -- One vote at a time per poll (keeps the counters right and the closing time exact).
  select * into p from public.polls where id = p_poll for no key update;
  if not found then
    raise exception 'This poll no longer exists.';
  end if;
  if p.closes_at <= now() then
    raise exception 'Voting has closed.';
  end if;
  if (p.year is not null and p.year <> me.year) or (p.section is not null and p.section <> me.section) then
    raise exception 'This poll is only for Year %.', p.year || coalesce(', Section ' || p.section, '');
  end if;
  if p.hostel is not null and p.hostel is distinct from me.hostel then
    raise exception 'This poll is only for Hostel %.', p.hostel;
  end if;
  if not exists (select 1 from public.poll_options o where o.id = p_option and o.poll_id = p_poll) then
    raise exception 'Pick one of the options.';
  end if;
  if p.secret then
    if exists (select 1 from public.poll_votes v where v.poll_id = p_poll and v.user_id = auth.uid()) then
      raise exception 'You have already voted. Election votes are final.';
    end if;
    insert into public.poll_votes (poll_id, user_id, option_id) values (p_poll, auth.uid(), null);
    update public.poll_totals set votes = votes + (option_id = p_option)::int where poll_id = p_poll;
  else
    insert into public.poll_votes (poll_id, user_id, option_id) values (p_poll, auth.uid(), p_option)
    on conflict (poll_id, user_id) do update set option_id = excluded.option_id;
  end if;
end;
$$;

create or replace function public.poll_tally(p_polls uuid[])
returns table (poll_id uuid, voters int, counts jsonb)
language sql
stable
security definer
set search_path = public
as $$
  select p.id,
         (select count(*) from public.poll_votes v where v.poll_id = p.id)::int,
         case when p.closes_at <= now()
                or (not p.secret and (public.is_admin()
                    or exists (select 1 from public.poll_votes v where v.poll_id = p.id and v.user_id = auth.uid())))
           then (select coalesce(jsonb_object_agg(o.id::text,
                   case when p.secret then coalesce((select t.votes from public.poll_totals t where t.option_id = o.id), 0)::bigint
                        else (select count(*) from public.poll_votes v where v.option_id = o.id) end), '{}'::jsonb)
                 from public.poll_options o where o.poll_id = p.id)
         end
  from public.polls p
  where p.id = any(p_polls) and (public.is_admin() or public.in_audience(p.year, p.section, p.hostel));
$$;

-- Counters for elections that already exist, filled from the old ballots, which are then deleted.
insert into public.poll_totals (option_id, poll_id)
select o.id, o.poll_id from public.poll_options o join public.polls p on p.id = o.poll_id where p.secret
on conflict (option_id) do nothing;
do $$
begin
  if to_regclass('public.poll_ballots') is not null then
    lock table public.poll_ballots in access exclusive mode;
    update public.poll_totals t set votes = t.votes + (select count(*) from public.poll_ballots b where b.option_id = t.option_id);
    drop table public.poll_ballots;
  end if;
end $$;

-------------------------------------------------------------------------------
-- 2. Batch, section and hostel: set once, then changed only with a council admin's approval.
-- They decide which chats, notices, polls and birthdays a student gets, so they can't be self-service.
-------------------------------------------------------------------------------

create table if not exists public.profile_requests (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  year       text not null check (year in ('1', '2')),
  section    text not null references public.sections (code) on update cascade on delete cascade,
  hostel     text references public.hostels (code) on update cascade on delete cascade,
  note       text check (note is null or char_length(note) <= 200),
  status     text not null default 'pending' check (status in ('pending', 'applying', 'approved', 'declined')),
  created_at timestamptz not null default now(),
  decided_by uuid references auth.users (id) on delete set null,
  decided_at timestamptz
);
create unique index if not exists profile_requests_one_pending on public.profile_requests (user_id) where status = 'pending';
alter table public.profile_requests enable row level security;
drop policy if exists "students and admins read profile_requests" on public.profile_requests;
create policy "students and admins read profile_requests" on public.profile_requests
  for select to authenticated using (user_id = auth.uid() or public.is_admin());
-- No write policies: only the functions below write here.
revoke insert, update, delete on public.profile_requests from anon, authenticated;
grant select on public.profile_requests to authenticated;
grant all on public.profile_requests to service_role;

create or replace function public.profiles_group_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.year is not distinct from old.year and new.section is not distinct from old.section
     and new.hostel is not distinct from old.hostel then
    return new;
  end if;
  if auth.uid() is null then
    return new; -- SQL editor
  end if;
  -- A hostel left blank at sign-up can be filled in once.
  if new.year = old.year and new.section = old.section and old.hostel is null and new.hostel is not null then
    return new;
  end if;
  if exists (
    select 1 from public.profile_requests r
    where r.user_id = new.id and r.status = 'applying'
      and r.year = new.year and r.section = new.section and r.hostel is not distinct from new.hostel
  ) then
    return new; -- a council admin is approving exactly this change
  end if;
  raise exception 'Your batch, section and hostel are fixed. Ask the council to change them from your Profile.';
end;
$$;
drop trigger if exists profiles_group_guard on public.profiles;
create trigger profiles_group_guard before update on public.profiles
  for each row execute function public.profiles_group_guard();

-- Since when each student has been in their current section and hostel.
create table if not exists public.group_membership (
  user_id       uuid primary key references public.profiles (id) on delete cascade,
  section_since timestamptz not null default now(),
  hostel_since  timestamptz
);
alter table public.group_membership enable row level security; -- no policies
revoke all on public.group_membership from anon, authenticated;
grant all on public.group_membership to service_role;
insert into public.group_membership (user_id, section_since, hostel_since)
select id, created_at, case when hostel is not null then created_at end from public.profiles
on conflict (user_id) do nothing;

create or replace function public.profiles_membership()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.group_membership (user_id, section_since, hostel_since)
    values (new.id, now(), case when new.hostel is not null then now() end)
    on conflict (user_id) do update set section_since = excluded.section_since, hostel_since = excluded.hostel_since;
  else
    update public.group_membership set
      section_since = case when new.year is distinct from old.year or new.section is distinct from old.section then now() else section_since end,
      hostel_since  = case when new.hostel is distinct from old.hostel then (case when new.hostel is not null then now() end) else hostel_since end
    where user_id = new.id;
  end if;
  return null;
end;
$$;
drop trigger if exists profiles_membership on public.profiles;
create trigger profiles_membership after insert or update on public.profiles
  for each row execute function public.profiles_membership();

-- Chats: members see only messages sent after they joined the room.
create or replace function public.chat_since(p_room text)
returns timestamptz
language sql
stable
security definer
set search_path = public
as $$
  select case when p_room = 'sec:' || me.year || ':' || me.section then m.section_since
              when me.hostel is not null and p_room = 'hostel:' || me.hostel then m.hostel_since end
  from public.profiles me join public.group_membership m on m.user_id = me.id
  where me.id = auth.uid() and public.is_campus_user();
$$;
revoke execute on function public.chat_since(text) from public, anon;
grant execute on function public.chat_since(text) to authenticated;
drop policy if exists "members read chat" on public.chat_messages;
create policy "members read chat" on public.chat_messages
  for select to authenticated using (created_at >= public.chat_since(room));

-- Asking for a change, and deciding on it.
create or replace function public.profile_change_request(p_year text, p_section text, p_hostel text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me public.profiles;
  h text := nullif(p_hostel, '');
begin
  if not public.is_campus_user() then
    raise exception 'Sign in with your campus email.';
  end if;
  select * into me from public.profiles where id = auth.uid();
  if not found then
    raise exception 'Set up your profile first.';
  end if;
  if p_year is null or p_year not in ('1', '2') or not exists (select 1 from public.sections where code = p_section)
     or (h is not null and not exists (select 1 from public.hostels where code = h)) then
    raise exception 'Pick a batch, section and hostel from the lists.';
  end if;
  if me.year = p_year and me.section = p_section and me.hostel is not distinct from h then
    raise exception 'That is already what your profile says.';
  end if;
  delete from public.profile_requests where user_id = auth.uid() and status = 'pending';
  insert into public.profile_requests (user_id, year, section, hostel, note)
  values (auth.uid(), p_year, p_section, h, nullif(left(trim(coalesce(p_note, '')), 200), ''));
end;
$$;

create or replace function public.profile_change_cancel()
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.profile_requests where user_id = auth.uid() and status = 'pending';
$$;

create or replace function public.profile_change_list()
returns table (id bigint, name text, email text, from_year text, from_section text, from_hostel text,
               year text, section text, hostel text, note text, created_at timestamptz, own boolean)
language sql
stable
security definer
set search_path = public
as $$
  select r.id, p.name, u.email::text, p.year, p.section, p.hostel, r.year, r.section, r.hostel, r.note, r.created_at, r.user_id = auth.uid()
  from public.profile_requests r
  join public.profiles p on p.id = r.user_id
  join auth.users u on u.id = r.user_id
  where public.is_admin() and r.status = 'pending'
  order by r.created_at;
$$;

-- Approves or declines requests. Admins can't decide their own, unless they're the only admin.
create or replace function public.profile_change_decide(p_ids bigint[], p_approve boolean)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.profile_requests;
  n int := 0;
  own int := 0;
begin
  if not public.is_admin() then
    raise exception 'Only council admins can decide this.';
  end if;
  for r in select * from public.profile_requests where id = any(p_ids) and status = 'pending' order by id for update loop
    if r.user_id = auth.uid() and (select count(*) from public.admins) > 1 then
      own := own + 1;
      continue;
    end if;
    if p_approve then
      update public.profile_requests set status = 'applying' where id = r.id;
      update public.profiles set year = r.year, section = r.section, hostel = r.hostel, updated_at = now() where id = r.user_id;
    end if;
    update public.profile_requests
    set status = case when p_approve then 'approved' else 'declined' end, decided_by = auth.uid(), decided_at = now()
    where id = r.id;
    n := n + 1;
  end loop;
  return jsonb_build_object('done', n, 'own', own);
end;
$$;

revoke execute on function public.profile_change_request(text, text, text, text) from public, anon;
revoke execute on function public.profile_change_cancel() from public, anon;
revoke execute on function public.profile_change_list() from public, anon;
revoke execute on function public.profile_change_decide(bigint[], boolean) from public, anon;
grant execute on function public.profile_change_request(text, text, text, text) to authenticated;
grant execute on function public.profile_change_cancel() to authenticated;
grant execute on function public.profile_change_list() to authenticated;
grant execute on function public.profile_change_decide(bigint[], boolean) to authenticated;

-------------------------------------------------------------------------------
-- 3. Reporting the same chat message again changes the reason instead of failing.
-------------------------------------------------------------------------------

drop policy if exists "reporters change their reports" on public.chat_reports;
create policy "reporters change their reports" on public.chat_reports
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
grant update on public.chat_reports to authenticated;

-- Tell the student when their request is decided.
do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'profile_requests') then
    alter publication supabase_realtime add table public.profile_requests;
  end if;
end $$;
