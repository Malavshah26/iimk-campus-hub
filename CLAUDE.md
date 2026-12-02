# Context for Claude Code

This repo is **IIMK Campus Hub**, a student utility web app for IIM Kozhikode, built for the
Junior Students' Council (owner: Malav Shah, GitHub Malavshah26). It started as a single-page
prototype in a claude.ai chat and was rebuilt here as a real app.

## Stack
- React 19 + TypeScript + Vite, static site (deploy on Vercel). Hash routing (`#classes`, `#rides`, ...). Navigation =
  `GROUPS` in `App.tsx`: six main headers (Classes, Updates, Mess & laundry, Transport, Market, Campus), each with
  sub-tabs that keep their own `#route`; a header opens its last-used tab (`hub.lastTab`). Group badges sum the tabs'.
- Supabase: Postgres + row-level security, email OTP sign-in, private `photos` storage bucket, Realtime.
- No custom server. All access control lives in `supabase/migrations/` (0001 base, 0002 campus life, 0003 shuttle,
  0004 section sessions, 0005 contact emails, 0006 polls + birthdays, 0007 lost & found, 0008 admin overview, 0009 audiences/chat/medical/airport/samples,
  0010 medical numbers, 0011 vote totals + section lock). 0002, 0006 and 0009 refuse to re-run once later updates are in
  (they would undo them); `supabase/seed_samples.sql` loads the sample posts on a new setup. New
  schema changes go in a new numbered file that is safe to re-run (`if not exists`, `drop policy if exists`).
- Server code (Vercel functions): `api/keepalive.js`, a daily cron calling `rpc/ping` so the free project doesn't
  pause; `api/ics.js`, which fetches a student's calendar .ics (campus JWT required, Google/Outlook hosts only).

## Key decisions (keep unless the user changes them)
- Only emails at `iimk.ac.in` (or a subdomain) can use the app. Enforced by `public.is_campus_user()`
  reading `public.settings.allowed_email_domain`, and mirrored client-side by `isAllowedEmail()`.
- Admins are rows in `public.admins`. The first one is added via SQL; after that admins add/remove others in
  Admin → Admins (`admin_add` / `admin_remove` RPCs, can't remove the last admin). Admins edit reference data
  on `#admin`, post notices, set complaint status/replies and can delete any post.
- Reference data (sections, hostels, class_slots, timetable, bus_times, meal_times, mess_menu, contacts)
  is loaded by `RefProvider` (`src/lib/ref.tsx`), cached in localStorage (`hub.ref`) so the app opens offline,
  and refreshed on focus after 10 min. Student posts use `useLive` (`src/lib/useLive.ts`), which refetches on
  Realtime changes. Pages are lazy-loaded in `App.tsx`; keep shared helpers in `src/lib` or `src/components`
  (not in page files) so they don't pull pages into the startup bundle.
- Complaints: students can only open and close their own; status/response changes are admin-only (trigger
  `complaints_guard`). Bookings: overlap, hours, max length, 14-day window and 4-upcoming limit enforced by
  trigger `bookings_check`. Meal ratings: individual votes private; totals via `meal_summary()` (comments
  only returned to admins).
- Campus shuttle: `shuttle_trips` (0003) = one row per trip: `depart`, ordered `stops[]`, optional `at[]` times
  per stop ('' = not given; the app estimates 5 min per hop, `src/lib/shuttle.ts`). '24:00' = the midnight trip.
  Loaded with reference data but optional (a missing table must not break `RefProvider`). Admin → Bus pastes
  the official sheet (Time, From, To, To, Extended) via `parseShuttle()`. Stops seen: PGP Auditorium, Phase V
  Campus, C&D Housing, Maingate. Real timetable w.e.f. 2026-06-09; sample city buses were removed.
- Google Calendar sync (Classes tab): a student pastes their calendar's secret iCal link; it's kept only in
  localStorage (`hub.cal`, `src/lib/gcal.ts`), fetched via `api/ics.js`, parsed by `src/lib/ical.ts` (weekly/daily
  RRULE, EXDATE, RECURRENCE-ID, cancellations; times read as IST). `myClasses()` then drives Classes, the "Next
  class" tile and Events clash checks; sessions map to class periods so attendance keys stay `year+section|date|slot`
  (`|t<HH:MM>` for sessions outside periods). IIMK invites are titled "Session No: 15 - EE(C)-LME-(CR B1)"
  = session 15, course EE, Section C, faculty initials LME, classroom B1 ("CR" = classroom; rooms A1–A4, B1–B4,
  C1–C4, C6, MDC, ...). `src/lib/sessionTitle.ts` parses them so attendance groups by course code (EE, CMA, OS,
  CF, LEPM) and rooms show as "Room B1"; full course names come from the timetable table if an admin has entered
  matching codes. First connect auto-filters to "Session No" when the calendar has other events; Classes offers
  to ask the council for the calendar's section if the profile's differs. The owner is in Section C. The owner's classes live in their
  @iimk.ac.in Google account, not the personal Gmail connected to Claude.
- Duplicate classes: real IIMK calendars contain the same invite twice (two UIDs, same title/time) and several sessions of
  one course stacked in one slot ("RIL(LSM)" sessions 18-24 all Tue 14:40). `mergeEvents()` (`src/lib/calMerge.ts`) makes
  one class per course+section+start time; different courses at the same time stay separate. One slot = one class = one
  attendance mark (owner's rule). `numberSessions()` then numbers each course's classes in time order from its first
  class (that class's own number, +1 per later class), so a stacked slot shows "Session 18 (listed as 18–24)" and the
  next class "Session 19"; the section share stores these counted numbers. `myClasses()` merges and numbers the whole
  calendar once per sync (`mergedCalendar()` cache) and `shareFromCalendar()` does the same. Classes show the room as a
  badge; the Next class tile shows "Course · Room". Important: `sync_section_sessions()` fails the WHOLE sync ("ON CONFLICT
  DO UPDATE command cannot affect row a second time") if two rows share (day, starts, code), so never send unmerged rows.
- Section timetables (0004 `section_sessions`): after a calendar sync, `useShareSessions` sends the student's
  own-section "Session No" sessions (today-7..+60 days) to `sync_section_sessions()`, which takes year/section from
  the caller's profile, replaces that window, ignores syncs with <3 sessions. `sectionClasses()` (src/lib/sections.ts)
  prefers these over the weekly `timetable` grid for Classes' section view, Compare people, the next-class tile and
  event clashes. Students can turn sharing off in calendar settings (`hub.shareSessions`).
- Mess menu: real November 2026 menu in `supabase/menus/2026-11_mess_menu.sql`. IIMK has no snacks meal (removed from
  seed; admins can remove meals in Admin). Monthly updates: Admin → Mess menu → upload .xlsx / paste, parsed by
  `src/lib/menuImport.ts` (fflate unzip + regex XML; finds the day-name row, Breakfast/Lunch/Dinner blocks by label,
  letters spelt down the side, or block order; skips category labels and the Note row). Top-bar dish = `mainDish()`
  (first non-staple item). Meal timings are still the seed's guesses.
- Attendance: Classes has "Attended all / Missed all" for a day's unmarked classes; after the last class a banner
  (`AttendanceNudge`) offers one-tap marking; `Notifier` sends an evening reminder at the time set in Profile
  (`hub.attRemind`, default 21:00) if anything is unmarked. Helpers in `src/lib/attendance.ts`.
- Polls (0006, `src/pages/Polls.tsx`, `src/lib/polls.ts`): created only via `poll_create()` (admins), voted only via
  `poll_vote()`; audience = everyone / a year / a year+section (`poll_for_me()` in RLS). Quick polls: `poll_votes` row with
  option_id, changeable, results after voting (admins always). Elections (`secret`): `poll_votes` row with option_id NULL
  records *that* you voted; the choice only adds 1 to a counter in `poll_totals` (0011; one per option, no policies, every
  counter of the poll rewritten on each vote so row stamps give nothing away). Final; counts from `poll_tally()` only after
  `closes_at`. (Before 0011 each choice was a row in `poll_ballots`, which Postgres `xmin` linked to the voter.) Never claim
  "nobody can ever see": someone with SQL access watching the totals live, or a tiny electorate, can give votes away. `polls_guard` trigger: only `closes_at` may change, never after it passed.
  `poll_voters()` gives admins names (not choices). The app remembers "you voted for X" only in `hub.ballots`. Tab badge =
  open polls you can vote in and haven't (`useUnvotedPolls`, refreshed by the `hub:polls` window event).
- Birthdays (0006 `birthdays`, `src/components/Birthday.tsx`): opt-in, month+day only, a row exists only if the student
  added one; RLS lets only the same year+section read it (`same_section()`). Card under the Now tiles; field in Profile
  and in the intro.
- First-run intro (`src/components/Tour.tsx`, lazy): welcome → profile check + birthday → calendar sync → notifications.
  Shown once per user (`hub.tour.<uid>`); Profile → "Show the intro again" dispatches `hub:tour`.
- Transport header: `#bus` (Shuttle, plus city buses below it if any), `#autos` (Autos & taxis), `#rides` (Carpool). Auto/taxi drivers are
  `contacts` rows in group `AUTO_GROUP` ('Autos & taxis', `src/lib/autos.ts`), pasted in Admin → Transport
  (`parseAutos()`); Contacts hides that group unless searching. The repo is public, so drivers' numbers are entered in
  the app, never committed (no real names/numbers in code, tests or comments).
- Lost & found (0007, `src/pages/LostFound.tsx`, `src/lib/lostfound.ts`; ideas from the owner's separate "IIMK Lost & Found"
  Claude artifact): `lost_items` gained category, area (campus place code), time_of_day, held_at (finder/security/admin, found
  only), contact, ref (LF-YYMM-XXXX, set by trigger), status open|done(reunited)|closed(unclaimed), resolved_at, hidden.
  `lost_items_guard` trigger: new posts always open/visible with a fresh ref; only admins hide; ref/poster never change; no
  future dates. Hidden posts are readable only by poster + admins. `lost_replies` (claim/found/seen/note, `item_owner` filled
  by trigger for notifications) and `lost_flags` (reports; only reporter + admins read) cascade with the post. Matching is
  client-side `matchScore()`: same category +3, same area +1, shared words up to +4, found-before-lost-2-days = 0, show at
  >= 5. Notifier alerts on replies to my posts and on new posts matching my open ones. Views: Board / My posts / Desk (admins).
- Deep links: `#tab/<id>` (e.g. `#lost/<uuid>`, `#events/<uuid>`, `#mess/Wed`); `useRoute` uses the part before `/`.
  `useFocusItem()` (`src/lib/focus.ts`) scrolls to and flashes the element `id="it-<id>"` (Notices, Polls, Events, Market,
  Contacts, Autos); Lost & found opens the post; Mess opens that day. Search (`src/components/Search.tsx`, lazy; header
  button, `/`, Ctrl+K) loads notices, events (last 60 days on), lost & found, listings and polls once when opened and
  filters in the browser, plus pages, contacts and the menu from reference data.
- Theme: `hub.theme` = auto|light|dark (`src/lib/theme.ts`), applied before paint by an inline script in index.html and
  by `applyTheme()`; the stylesheet's light-dark() colours follow `data-theme`. Install: `src/lib/install.ts` keeps
  `beforeinstallprompt` (imported in main.tsx); `InstallButton` (Profile, intro) and `InstallBanner` (Classes, dismiss
  for 30 days); iPhone gets Share -> Add to Home Screen steps. PNG icons in public/ are drawn from icon.svg's shapes.
  `Modal` (`src/components/Modal.tsx`) renders into <body> via a portal. Don't reuse the class names `top` or `big`
  for new things: `.top p` (header) and `.big` already have meanings in styles.css.
- Admin -> Overview (0008, `src/pages/AdminOverview.tsx`, default admin tab): launch checklist computed from reference data
  (sample meal times / washer counts / facilities / menu from seed.sql, missing contact types, autos, shuttle, admins >= 2,
  pinned notice, sections with shared timetables) plus `admin_checks` rows for items ticked by hand (SMTP etc.).
  `admin_overview()` returns totals only (students, new this week, active today/7/30 days, per-section counts, open items).
  `last_seen` = one row per student (date only, set to today by trigger), written once a day by the app; students read
  only their own row and admins never read it directly.
- 0009 audiences: notices, events and polls have year/section/hostel (all null = everyone); `in_audience()` drives RLS
  (and therefore realtime). Students may aim events only at groups they're in; admins at any. `AudiencePicker` +
  `src/lib/audience.ts`. `poll_create` gained `p_hostel` (old 7-arg version dropped). Admins pick in steps (Everyone /
  A batch / A section / A hostel, then the batch, batch+section or hostel). Batches show as PGP numbers: `batchName()`
  assumes the batch that joined in June 2026 is PGP30 (= Year 1 in 2026-27) and rolls over each June; change `FIRST`
  in audience.ts if that's off.
- Batch, section and hostel (0011) are set once at sign-up; `profiles_group_guard` blocks later changes (a blank hostel can be
  filled once; SQL editor exempt). Students ask via `profile_change_request()` (Profile -> Ask to change, or Classes when the
  calendar's section differs); admins decide in Admin -> Overview (`profile_change_list/decide`, count on the Admin button; not
  their own unless sole admin). `group_membership` keeps since when a student is in their section/hostel; `chat_since(room)`
  in the chat read policy shows members only messages from then on. Helpers `src/lib/profileChange.ts`.
- Chat (`src/pages/Chat.tsx`, `src/lib/chat.ts`): rooms `sec:<year>:<section>` and `hostel:<code>`; `chat_room_ok()` = member.
  Admins never read rooms; `chat_reported()` / `chat_moderate()` show and remove reported messages. Unread badge from
  `hub.chatSeen`. No chat notifications on purpose (noise). Don't reuse class `who` (the intro uses it): chat uses `msgwho`.
- Medical (`src/pages/Medical.tsx`): call buttons come from contacts group `Medical` (names with Ambulance / Dispensary;
  0010 adds IIMK Ambulance 0495 280 9166 and IIMK Dispensary +91 81298 51566, given by the owner). `medicine_requests` are private to the student and `medical_desk` members (set by
  admins via `medical_desk_set`), not all admins; guard trigger: students may only cancel, the desk only sets status/reply.
- Carpool: `rides.seats` = everyone in the cab (UI asks "seats free for others" 1–6 and stores +1). Airport cabs:
  `trip` to_airport/from_airport, `flight`, `flight_time`; matched by direction and time. Shuttle tab: From/To selects
  (Anywhere allowed), next-shuttle card, direction tables built from the line (`lineOf`, `directions` in Info.tsx).
- Sample posts (0009): `sample` flag on listings/events/polls, loaded once (settings `samples_loaded`) as the first admin;
  `admin_remove_samples()` from Admin -> Overview.
- Notifications (`src/lib/notify.ts`, `src/components/Notifier.tsx`) are local: they fire while the app is
  open. There is no push server. `public/sw.js` is network-first for pages, cache-first for `/assets/`.
- PostgREST embeds use explicit FK hints (e.g. `profiles!rides_user_id_fkey`) because junction tables
  make relationships ambiguous. Keep the hints when adding queries.
- Attendance is private per user (`attendance` table, key = `year+section|YYYY-MM-DD|slot`).
- Photos are compressed client-side to JPEG and stored at `photos/<user_id>/<uuid>.jpg`; shown via signed URLs.
- Visual style: white + council blue (#1f4583 / #2457a6), calm muted states, Sora + Inter. The user
  explicitly asked for "white and blue, less bright sparky colours".

## Campus facts given by the user
- Sections: A–H, LSM, FIN; Year 1 and Year 2.
- Classes are 75 min, start 09:15, 20-min breaks, lunch 13:40–14:40 (6 periods; see `supabase/seed.sql`).
- Hostels: A B C D E F G H J K1 K2 L1 L2 P Q M N (machine counts unknown; placeholder 3 each).

## Sample / placeholder data (must be replaced before launch)
- Timetable: the made-up demo rows from `supabase/seed_timetable.sql` were removed from the live project at the
  owner's request (2026-11-26); students use Google Calendar sync instead. Don't re-seed it.
- Contacts: national helplines and the IIMK offices (Programmes, Admissions, Student Affairs & Hostel; given by the
  owner, added by migration 0005 with emails) are real. The fake `90000 ...` placeholders were removed. Security,
  medical centre, mess office, computer centre, library numbers are still missing. The owner has the list of 11 auto/taxi
  drivers; it goes in via Admin → Transport (not in the repo).
- Meal timings (seed guesses) and washing machines per hostel
- Facilities for booking (6 sample rooms/courts added by 0002)

## Status
- Live: GitHub `Malavshah26/iimk-campus-hub` → Vercel, Supabase project in Mumbai (set up 2026-11-26).
- Builds cleanly (`npm run build`). SQL (0001 + 0002, incl. RLS and triggers) tested against PGlite with
  stubbed auth/storage (52 checks). UI clicked through against a mock REST backend, not a live project.
- Sign-in emails use Supabase's default sender: no custom SMTP yet, so templates can't be edited (no code in
  the email) and sending is rate-limited. Needs SMTP before launch (docs/SETUP.md step 4).
- Deployment steps: `docs/SETUP.md`.

## Ideas not built yet
- Real push notifications (needs a server, e.g. Supabase Edge Function + Web Push keys)
- Anonymous complaints (needs a view or RPC that hides user_id; RLS alone can't hide a column)

## Conventions
- Keep components small and in `src/pages/<Tab>.tsx`; shared bits in `src/components/`.
- Run `npm run typecheck` before committing.
- Never commit `.env*` files or the Supabase service_role key.
