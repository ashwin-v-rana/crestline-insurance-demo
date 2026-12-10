// Verifies the public (anon) key can't read any demo table.
//   npm run check:public-access
// Needs SUPABASE_URL and SUPABASE_ANON_KEY in .env (the anon key is the
// "anon public" key in Dashboard → Project Settings → API). Exits 1 if any
// table returns rows.
import 'dotenv/config'

const TABLES = [
  'agents', 'customers', 'policies', 'vehicles', 'drivers', 'claims',
  'billing_accounts', 'payment_methods', 'payments', 'quotes', 'auth_events',
]

const url = process.env.SUPABASE_URL
const anon = process.env.SUPABASE_ANON_KEY
if (!url || !anon) {
  console.error('Set SUPABASE_URL and SUPABASE_ANON_KEY in database/.env')
  process.exit(2)
}

let exposed = 0
for (const t of TABLES) {
  const res = await fetch(`${url}/rest/v1/${t}?select=*&limit=1`, {
    headers: { apikey: anon, Authorization: `Bearer ${anon}` },
  })
  const body = await res.json().catch(() => null)
  const leaked = res.ok && Array.isArray(body) && body.length > 0
  if (leaked) exposed++
  console.log(`${leaked ? '✗ READABLE' : '✓ blocked '}  ${t.padEnd(18)} HTTP ${res.status}`)
}
console.log(exposed ? `\n${exposed} table(s) readable with the public key.` : '\nNo table is readable with the public key.')
process.exit(exposed ? 1 : 0)
