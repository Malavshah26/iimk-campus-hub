import { supabase } from './supabase'
import { useLive } from './useLive'
import type { Year } from './types'
import { batchName } from './audience'
import { sectionLabel } from './util'

/**
 * Batch, section and hostel are set once at sign-up (0011). After that a student asks for a change
 * and a council admin approves or declines it.
 */
export interface Group { year: string; section: string; hostel: string | null }
export interface ChangeRequest extends Group { id: number; note: string | null; status: 'pending' | 'approved' | 'declined'; created_at: string; decided_at: string | null }
/** A pending request as admins see it. */
export interface ChangeRow extends Group {
  id: number; name: string; email: string; from_year: Year; from_section: string; from_hostel: string | null
  note: string | null; created_at: string; own: boolean
}

/** "PGP30 · Section C · Hostel K1" */
export const groupText = (g: Group) => [batchName(g.year), sectionLabel(g.section), g.hostel ? 'Hostel ' + g.hostel : 'no hostel'].join(' · ')

/** The student's latest request, if any. */
export function useMyChange(uid: string) {
  const { data, reload } = useLive<ChangeRequest>('my-change', () => supabase.from('profile_requests')
    .select('id,year,section,hostel,note,status,created_at,decided_at').eq('user_id', uid).order('id', { ascending: false }).limit(1) as never, ['profile_requests'])
  return { latest: data[0] as ChangeRequest | undefined, reload }
}

export const askChange = (g: Group, note = '') =>
  supabase.rpc('profile_change_request', { p_year: g.year, p_section: g.section, p_hostel: g.hostel, p_note: note.trim() || null })
export const cancelChange = () => supabase.rpc('profile_change_cancel')
