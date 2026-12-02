import { useState } from 'react'
import { useMe } from '../lib/auth'
import { useRef_ } from '../lib/ref'
import { explain } from '../lib/supabase'
import { useToast } from '../lib/toast'
import { yearLabel } from '../lib/audience'
import { askChange, cancelChange, groupText, useMyChange } from '../lib/profileChange'
import { sectionLabel } from '../lib/util'

/** Profile: batch, section and hostel as they are, and asking the council to change them. */
export function GroupChange() {
  const { uid, profile } = useMe()
  const { ref } = useRef_()
  const toast = useToast()
  const { latest, reload } = useMyChange(uid)
  const [open, setOpen] = useState(false)
  const [year, setYear] = useState<string>(profile.year)
  const [section, setSection] = useState(profile.section)
  const [hostel, setHostel] = useState(profile.hostel || '')
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const pending = latest?.status === 'pending' ? latest : null
  const declined = latest?.status === 'declined' && latest.decided_at && Date.now() - new Date(latest.decided_at).getTime() < 14 * 864e5 ? latest : null
  const same = year === profile.year && section === profile.section && (hostel || null) === profile.hostel

  const start = () => { setYear(profile.year); setSection(profile.section); setHostel(profile.hostel || ''); setNote(''); setOpen(true) }
  const run = async (q: PromiseLike<{ error: { message: string } | null }>, ok: string) => {
    setBusy(true)
    const { error } = await q
    setBusy(false)
    if (error) return toast(explain(error.message))
    setOpen(false)
    toast(ok)
    reload()
  }

  return (
    <div className="notif">
      <span className="lab">Batch, section and hostel</span>
      <p style={{ margin: 0 }}><b>{yearLabel(profile.year)} · {sectionLabel(profile.section)}{profile.hostel ? ` · Hostel ${profile.hostel}` : ''}</b></p>
      <p className="note">These decide your timetable, chats, notices and votes, so the council approves changes.</p>
      {pending && <div className="status show" style={{ margin: '10px 0 0' }}>
        Waiting for the council: <b>{groupText(pending)}</b>. <button className="linkbtn" type="button" disabled={busy} onClick={() => run(cancelChange(), 'Request cancelled.')}>Cancel request</button>
      </div>}
      {declined && !open && <p className="note err">Your request for {groupText(declined)} was declined. Ask a council member if that’s wrong.</p>}
      {!open && !pending && <button className="btn inline" type="button" onClick={start}>Ask to change</button>}
      {open && !pending && <>
        <label htmlFor="gc-year">Batch</label>
        <select id="gc-year" value={year} onChange={e => setYear(e.target.value)}>{['1', '2'].map(y => <option key={y} value={y}>{yearLabel(y)}</option>)}</select>
        <label htmlFor="gc-sec">Section</label>
        <select id="gc-sec" value={section} onChange={e => setSection(e.target.value)}>{ref.sections.map(s => <option key={s.code} value={s.code}>{s.label}</option>)}</select>
        <label htmlFor="gc-hostel">Hostel</label>
        <select id="gc-hostel" value={hostel} onChange={e => setHostel(e.target.value)}>
          <option value="">No hostel</option>
          {ref.hostels.map(h => <option key={h.code} value={h.code}>Hostel {h.code}</option>)}
        </select>
        <label htmlFor="gc-note">Why (optional)</label>
        <input id="gc-note" maxLength={200} value={note} onChange={e => setNote(e.target.value)} onKeyDown={e => { if (e.key === 'Enter') e.preventDefault() }} placeholder="Picked the wrong section / moved hostels" />
        <div className="acts">
          <button className="btn" type="button" disabled={busy || same} onClick={() => run(askChange({ year, section, hostel: hostel || null }, note), 'Sent. You’ll be told when the council decides.')}>Send request</button>
          <button className="btn" type="button" onClick={() => setOpen(false)}>Cancel</button>
        </div>
        <p className="note">After a move you see the new chats from that point on, not older messages.</p>
      </>}
    </div>
  )
}
