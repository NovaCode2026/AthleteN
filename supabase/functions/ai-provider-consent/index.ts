import { createClient } from 'npm:@supabase/supabase-js@2'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } })

function getServiceKey() {
  const legacy = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (legacy) return legacy
  try {
    const keys = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') || '{}')
    return typeof keys.default === 'string' ? keys.default : null
  } catch {
    return null
  }
}

function getPublishableKey() {
  const legacy = Deno.env.get('SUPABASE_ANON_KEY')
  if (legacy) return legacy
  try {
    const keys = JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS') || '{}')
    return typeof keys.default === 'string' ? keys.default : null
  } catch {
    return null
  }
}

const POLICY_VERSION = '2026-12-20'

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (request.method !== 'POST') return json({ error: 'Method not allowed.' }, 405)

  const authorization = request.headers.get('Authorization') || ''
  const token = authorization.match(/^Bearer\s+(\S+)$/i)?.[1]
  if (!token) return json({ error: 'Please sign in to manage AI data-sharing consent.' }, 401)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const publishableKey = getPublishableKey()
  const serviceKey = getServiceKey()
  if (!supabaseUrl || !publishableKey || !serviceKey) {
    console.error('AI consent server configuration is incomplete.')
    return json({ error: 'AI consent service is temporarily unavailable.' }, 503)
  }

  const authClient = createClient(supabaseUrl, publishableKey, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { autoRefreshToken: false, persistSession: false },
  })
  const { data: authData, error: authError } = await authClient.auth.getUser(token)
  if (authError || !authData.user) return json({ error: 'Your session is invalid or expired. Please sign in again.' }, 401)

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  })

  const body = await request.json().catch(() => ({}))
  const action = typeof body.action === 'string' ? body.action : ''
  if (!['status', 'accept', 'withdraw'].includes(action)) {
    return json({ error: 'Invalid consent action.' }, 400)
  }

  if (action === 'status') {
    const { data, error } = await admin
      .from('ai_provider_consent_events')
      .select('policy_version,action,created_at')
      .eq('user_id', authData.user.id)
      .order('created_at', { ascending: false })
      .order('id', { ascending: false })
      .limit(1)
      .maybeSingle()
    if (error) {
      console.error('AI consent status lookup failed:', error.message)
      return json({ error: 'Unable to verify your AI data-sharing consent.' }, 503)
    }
    return json({
      accepted: data?.action === 'accepted' && data?.policy_version === POLICY_VERSION,
      policyVersion: POLICY_VERSION,
      event: data || null,
    })
  }

  const { error } = await admin.from('ai_provider_consent_events').insert({
    user_id: authData.user.id,
    policy_version: POLICY_VERSION,
    action: action === 'accept' ? 'accepted' : 'withdrawn',
  })
  if (error) {
    console.error('AI provider consent write failed:', error.message)
    return json({ error: 'Your consent choice could not be saved. Please try again.' }, 503)
  }

  return json({ accepted: action === 'accept', policyVersion: POLICY_VERSION })
})
