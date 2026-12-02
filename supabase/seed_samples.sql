-- Sample posts (Buy & sell, Events, Polls), marked "Sample" and posted as the first admin. Added once.
-- Run after making yourself admin. Remove them all in Admin -> Overview before launch.

do $$
declare
  owner uuid;
  t date := public.ist_today();
  pid uuid;
begin
  if exists (select 1 from public.settings where key = 'samples_loaded') then
    return;
  end if;
  select a.user_id into owner from public.admins a join public.profiles p on p.id = a.user_id order by a.added_at limit 1;
  if owner is null then
    return; -- no admin with a profile yet: run this file again after setting one up
  end if;

  insert into public.listings (user_id, kind, title, price, unit, category, condition, description, sample) values
    (owner, 'sell', 'Kotler & Keller, Marketing Management (16th ed.)', 450, null, 'Books', 'Like new', 'A few highlights in the first four chapters. Pick up from the hostel.', true),
    (owner, 'sell', 'Casio fx-991EX scientific calculator', 900, null, 'Electronics', 'Like new', 'Used for one term, with cover.', true),
    (owner, 'rent', 'Air cooler (Symphony, 30 L)', 800, 'month', 'Appliances', 'Used', 'Works well. Rent for the summer term.', true),
    (owner, 'sell', 'Hero Sprint cycle with lock', 3500, null, 'Cycles', 'Used', 'New tyres last month. Lock and key included.', true),
    (owner, 'sell', 'Electric kettle, 1.5 L', 500, null, 'Appliances', 'Used', null, true),
    (owner, 'sell', 'Study table lamp (LED, 3 brightness levels)', 350, null, 'Furniture & room', 'Like new', null, true),
    (owner, 'want', 'Formal blazer, size 40, for placement week', 1500, null, 'Clothing', 'Any', 'Buy or rent for two weeks.', true),
    (owner, 'sell', 'Mattress topper, single bed', 700, null, 'Furniture & room', 'Used', 'Clean, with cover.', true);

  insert into public.events (user_id, title, organiser, venue, event_date, starts, ends, description, sample) values
    (owner, 'Finance Club: DCF valuation workshop', 'Finance Club', 'CR B2', t + 2, '18:00', '19:30', 'Hands-on session. Bring a laptop with Excel.', true),
    (owner, 'Inter-section cricket: Section A vs Section C', 'Sports Committee', 'Sports complex', t + 3, '16:00', '18:30', null, true),
    (owner, 'Quiz night: business and pop culture', 'Quiz Club', 'MDC', t + 5, '20:00', '21:30', 'Teams of three. Register at the venue.', true),
    (owner, 'Marketing Club guest talk', 'Marketing Club', 'PGP Auditorium', t + 7, '17:30', '18:45', null, true),
    (owner, 'Movie night', 'Cultural Committee', 'Amphitheatre', t + 9, '21:00', '23:00', 'Bring a mat. Snacks on sale.', true);

  insert into public.polls (title, details, secret, closes_at, created_by, sample)
  values ('Which day suits you for the next town hall?', 'Sample poll. The council books the auditorium for the most popular slot.', false, now() + interval '5 days', owner, true)
  returning id into pid;
  insert into public.poll_options (poll_id, label, sort) values (pid, 'Friday 6 pm', 1), (pid, 'Saturday 11 am', 2), (pid, 'Sunday 5 pm', 3);

  insert into public.polls (title, details, secret, closes_at, created_by, sample)
  values ('Should the library stay open till 2 am during exams?', 'Sample poll.', false, now() + interval '7 days', owner, true)
  returning id into pid;
  insert into public.poll_options (poll_id, label, sort) values (pid, 'Yes, every night', 1), (pid, 'Only in exam week', 2), (pid, 'No need', 3);

  insert into public.polls (title, details, secret, closes_at, created_by, sample)
  values ('Sample election: Sports secretary', 'Sample election to try the secret ballot. Results show after it closes.', true, now() + interval '3 days', owner, true)
  returning id into pid;
  insert into public.poll_options (poll_id, label, sort) values (pid, 'Candidate A', 1), (pid, 'Candidate B', 2), (pid, 'NOTA', 3);

  insert into public.settings (key, value) values ('samples_loaded', t::text);
end $$;
