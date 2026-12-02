import { useState } from 'react'
import { explain, supabase } from '../lib/supabase'
import { useToast } from '../lib/toast'
import { useLive } from '../lib/useLive'
import { groupText, type ChangeRow } from '../lib/profileChange'
import { dayLabel, dstr } from '../lib/util'

/** Admin -> Overview: students asking to change batch, section or hostel. Hidden when there are none. */
export function ChangeRequests() {
  const toast = useToast()
  const { data, reload } = useLive<ChangeRow>('change-requests', () => supabase.rpc('profile_change_list') as never, ['profile_requests'])
  const [busy, setBusy] = useState(false)
  if (!data.length) return null

  const decide = async (rows: ChangeRow[], approve: boolean) => {
    if (rows.length > 1 && !confirm(`Approve all ${rows.length} changes? Check the names first.`)) return
    setBusy(true)
    const { data: res, error } = await supabase.rpc('profile_change_decide', { p_ids: rows.map(r => r.id), p_approve: approve })
    setBusy(false)
    if (error) return toast(explain(error.message))
    const { done, own } = res as { done: number; own: number }
    toast([done ? `${done} ${approve ? 'approved' : 'declined'}.` : own ? '' : 'Already decided.', own ? 'Another admin has to decide your own request.' : ''].filter(Boolean).join(' '))
    reload()
  }

  return (
    <div className="panel" style={{ marginBottom: 16 }}>
      <div className="hd wrap"><div><h3>Section and hostel changes ({data.length})</h3>
        <p className="sub" style={{ marginBottom: 0 }}>Approving moves the student to the new chats (messages from then on), notices and polls. Avoid approving while an election they could vote in is open.</p></div>
        {data.length > 1 && <button className="btn" type="button" disabled={busy} onClick={() => decide(data, true)}>Approve all</button>}</div>
      <div className="list" style={{ gap: 8, marginTop: 10 }}>{data.map(r => <div key={r.id} className="chk req">
        <div style={{ minWidth: 0 }}>
          <b>{r.name}</b> <span className="meta">· {r.email} · {dayLabel(dstr(new Date(r.created_at)))}</span>
          <p className="note" style={{ margin: '2px 0 0' }}>{groupText({ year: r.from_year, section: r.from_section, hostel: r.from_hostel })} → <b>{groupText(r)}</b></p>
          {r.note && <p className="note" style={{ margin: '2px 0 0' }}>“{r.note}”</p>}
        </div>
        <div className="chkacts">
          <button className="btn" type="button" disabled={busy} onClick={() => decide([r], true)}>Approve</button>
          <button className="btn" type="button" disabled={busy} onClick={() => decide([r], false)}>Decline</button>
        </div>
      </div>)}</div>
    </div>
  )
}
