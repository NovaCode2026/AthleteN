import { withSupabase } from 'npm:@supabase/server@^1'
import { createClient } from 'npm:@supabase/supabase-js@2'

const corsHeaders = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type' }
const json = (data: unknown, status = 200) => new Response(JSON.stringify(data), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } })
function randomToken() { const bytes = new Uint8Array(32); crypto.getRandomValues(bytes); return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('') }
async function sha256(value: string) { const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value)); return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('') }

function escapeHtml(value: string) {
  return value.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;')
}

function parentApprovalEmail(athleteName: string, approvalUrl: string) {
  const safeName = escapeHtml(athleteName)
  const safeUrl = escapeHtml(approvalUrl)
  const subject = 'Action required: review AthleteN parent approval and rewarded-ad choice'
  const html = `<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:0;background:#f3f6fb;font-family:Arial,Helvetica,sans-serif;color:#17243b">
  <div style="display:none;max-height:0;overflow:hidden;opacity:0">Review the AthleteN account request and make a separate choice about optional rewarded ads.</div>
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background:#f3f6fb;padding:28px 12px"><tr><td align="center">
    <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;background:#ffffff;border:1px solid #e0e7f0;border-radius:18px;overflow:hidden">
      <tr><td style="background:#071a33;padding:24px 30px"><p style="margin:0;color:#65e6c2;font-size:12px;font-weight:700;letter-spacing:2px">ATHLETEN</p><h1 style="margin:8px 0 0;color:#ffffff;font-size:24px;line-height:1.25">Parent / guardian approval</h1><p style="margin:8px 0 0;color:#c8d6e8;font-size:13px">Train Smarter. Compete Stronger.</p></td></tr>
      <tr><td style="padding:30px">
        <p style="margin:0 0 16px;font-size:16px;line-height:1.6">Hello,</p>
        <p style="margin:0 0 16px;font-size:15px;line-height:1.7"><strong>${safeName}</strong> has requested to create or activate an AthleteN account and has indicated that they are under 18.</p>
        <p style="margin:0 0 16px;font-size:15px;line-height:1.7">Please review the account request. The approval page also asks you to make a separate choice about whether this teen may use AthleteN rewarded ads.</p>
        <div style="padding:14px 16px;margin:0 0 22px;background:#f3f6fb;border-radius:10px"><p style="margin:0 0 8px;font-size:14px;line-height:1.7"><strong>About rewarded ads</strong></p><p style="margin:0;font-size:13px;line-height:1.7;color:#526176">If you approve, the teen may choose to watch a rewarded ad in the Rewards Centre to earn two bonus AI Coach messages after the ad is verified. Ads are optional for the athlete and are not required to use AthleteN. Teen ad requests are configured for non-personalised, age-appropriate advertising. AthleteN does not send athlete health, injury, weight, school, or training records to the ad provider.</p></div>
        <table role="presentation" cellspacing="0" cellpadding="0" style="margin:0 0 22px"><tr><td bgcolor="#087f8c" style="border-radius:10px"><a href="${safeUrl}" style="display:inline-block;padding:14px 20px;color:#ffffff;text-decoration:none;font-size:14px;font-weight:700;border-radius:10px">Review approval request</a></td></tr></table>
        <p style="margin:0 0 12px;font-size:13px;line-height:1.7;color:#526176">For your security, this one-time link expires in 72 hours. If the button does not work, copy this address into your browser:</p>
        <p style="margin:0 0 22px;word-break:break-all;font-size:12px;line-height:1.6"><a href="${safeUrl}" style="color:#087f8c">${safeUrl}</a></p>
        <div style="padding:14px 16px;background:#f3f6fb;border-radius:10px"><p style="margin:0;font-size:13px;line-height:1.7;color:#526176"><strong>Didn't expect this?</strong> If you are not this athlete's parent or lawful guardian, or you did not expect this request, do not approve it. You can safely ignore this email.</p></div>
        <p style="margin:24px 0 0;font-size:13px;line-height:1.7;color:#526176">This email is an account-safety request from AthleteN. The approval page requires you to approve or decline rewarded-ad participation separately from account approval. Declining ads does not prevent the athlete account from being approved.</p>
      </td></tr>
      <tr><td style="padding:18px 30px;background:#f8fafc;border-top:1px solid #e0e7f0"><p style="margin:0;font-size:11px;line-height:1.6;color:#718096">AthleteN · The Athlete Operating System</p><p style="margin:5px 0 0;font-size:11px;line-height:1.6;color:#718096">If you did not request this, no action is needed.</p></td></tr>
    </table>
  </td></tr></table>
</body></html>`
  const text = `ATHLETEN — Parent / guardian approval

Hello,

${athleteName} has requested to create or activate an AthleteN account and has indicated that they are under 18.

Please review the account request and make a separate decision about rewarded ads. If approved, the teen may voluntarily watch a rewarded ad in the Rewards Centre to earn two bonus AI Coach messages after the ad is verified. Ads are optional for the athlete and are not required to use AthleteN. Teen ad requests are configured for non-personalised, age-appropriate advertising. AthleteN does not send athlete health, injury, weight, school, or training records to the ad provider. Declining rewarded ads does not prevent account approval.

Review approval request: ${approvalUrl}

This one-time link expires in 72 hours.

If you are not this athlete's parent or lawful guardian, or you did not expect this request, do not approve it. You can safely ignore this email.

AthleteN — The Athlete Operating System`
  return { subject, html, text }
}

function getApprovalSiteUrl(req: Request) {
  const origin = req.headers.get('origin')?.trim().replace(/\/$/, '') || ''
  try {
    const url = new URL(origin)
    if (url.protocol === 'http:' && (url.hostname === 'localhost' || url.hostname === '127.0.0.1')) return origin
  } catch {
    // Fall back to the configured production URL.
  }
  return (Deno.env.get('ATHLETEN_PUBLIC_URL') || Deno.env.get('SITE_URL') || 'https://athleten.netlify.app').replace(/\/$/, '')
}

export default {
  fetch: withSupabase({ auth: 'user' }, async (req, ctx) => {
    if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
    if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)
    try {
      const body = await req.json() as { date_of_birth?: string; parent_email?: string; full_name?: string }
      const dateOfBirth = body.date_of_birth?.trim()
      const parentEmail = body.parent_email?.trim().toLowerCase()
      const userId = ctx.userClaims?.sub
      if (!userId) return json({ error: 'Authentication required.' }, 401)
      if (!dateOfBirth || !/^\d{4}-\d{2}-\d{2}$/.test(dateOfBirth)) {
        return json({ error: 'Enter a valid date of birth in YYYY-MM-DD format.' }, 400)
      }
      const parsedDob = new Date(`${dateOfBirth}T00:00:00.000Z`)
      if (Number.isNaN(parsedDob.getTime()) || parsedDob.toISOString().slice(0, 10) !== dateOfBirth) {
        return json({ error: 'Enter a valid date of birth.' }, 400)
      }

      // Validate the DOB saved on the profile as well as the verification row.
      // The database trigger/function are the authoritative immutability controls.
      const { data: profileRow, error: profileReadError } = await ctx.supabase
        .from('profiles')
        .select('date_of_birth,full_name')
        .eq('user_id', userId)
        .maybeSingle()
      if (profileReadError) return json({ error: 'Current profile could not be checked. Please retry.' }, 503)
      if (!profileRow) return json({ error: 'Your profile could not be found. Complete profile setup and retry.' }, 409)
      if (profileRow.date_of_birth && profileRow.date_of_birth !== dateOfBirth) {
        return json({ error: 'Date of birth is locked after first submission. Contact support to request a correction.' }, 409)
      }
      // Read the existing server-owned verification state before invoking the
      // legacy profile RPC. This prevents the request endpoint from resetting a
      // recorded DOB or an already-completed approval while the DB migration is
      // being rolled out. The database migration remains the authoritative guard.
      const { data: currentAgeRows, error: currentAgeError } = await ctx.supabase.rpc('get_age_verification_status')
      if (currentAgeError) return json({ error: 'Current age-verification status could not be checked. Please retry.' }, 503)
      const currentAge = currentAgeRows?.[0]
      if (currentAge?.date_of_birth && currentAge.date_of_birth !== dateOfBirth) {
        return json({ error: 'Date of birth is locked after first submission. Contact support to request a correction.' }, 409)
      }
      if (!profileRow.date_of_birth) {
        // Existing accounts may predate DOB being required at onboarding. Save
        // the first submission once, with a NULL compare-and-set so a concurrent
        // or later profile update cannot silently replace it.
        const { data: savedProfile, error: saveProfileError } = await ctx.supabase
          .from('profiles')
          .update({ date_of_birth: dateOfBirth })
          .eq('user_id', userId)
          .is('date_of_birth', null)
          .select('date_of_birth')
          .maybeSingle()
        if (saveProfileError) return json({ error: 'Date of birth could not be saved. Please retry or contact support.' }, 409)
        if (!savedProfile) {
          const { data: latestProfile, error: latestProfileError } = await ctx.supabase
            .from('profiles')
            .select('date_of_birth')
            .eq('user_id', userId)
            .maybeSingle()
          if (latestProfileError) return json({ error: 'Current profile could not be checked. Please retry.' }, 503)
          if (latestProfile?.date_of_birth !== dateOfBirth) {
            return json({ error: 'Date of birth changed while it was being saved. Reload the page and retry.' }, 409)
          }
        }
      }

      // An approved guardian decision is final for the recorded DOB.
      // The first profile DOB is saved above only after checking that it matches
      // the existing age-verification row.
      if (currentAge?.status === 'approved' && ['approved', 'declined'].includes(currentAge?.rewarded_ads_consent_status || '')) {
        return json({ status: 'approved', rewarded_ads_consent_status: currentAge.rewarded_ads_consent_status, already_complete: true })
      }

      const { data: recorded, error: recordError } = await ctx.supabase.rpc('record_age_profile', { p_date_of_birth: dateOfBirth, p_parent_email: parentEmail || null })
      if (recordError) {
        const statusCode = /date of birth is locked/i.test(recordError.message || '') ? 409 : 400
        return json({ error: recordError.message }, statusCode)
      }
      const status = recorded?.[0]?.status as string | undefined
      const ageYears = Number(recorded?.[0]?.age_years ?? -1)
      if (!Number.isInteger(ageYears) || ageYears < 0) return json({ error: 'Age verification could not be completed.' }, 400)
      if (ageYears >= 18) return json({ status: 'not_required', age_years: ageYears })
      if (status !== 'pending' && status !== 'rejected') {
        return json({ error: 'The age-verification record needs support review before it can be changed.' }, 409)
      }
      if (!parentEmail || parentEmail.length > 254 || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(parentEmail)) {
        return json({ error: 'A valid parent or guardian email is required for users under 18.' }, 400)
      }
      if (parentEmail === (ctx.userClaims?.email || '').toLowerCase()) {
        return json({ error: 'Parent or guardian email must be different from the account email.' }, 400)
      }

      const resendKey = Deno.env.get('RESEND_API_KEY')
      const from = Deno.env.get('PARENT_APPROVAL_FROM')
      const gmailScriptUrl = Deno.env.get('ATHLETEN_GMAIL_SCRIPT_URL')
      const mailerSecret = Deno.env.get('ATHLETEN_MAILER_SECRET')
      const useGmailMailer = Boolean(gmailScriptUrl && mailerSecret)
      const siteUrl = getApprovalSiteUrl(req)
      if (!siteUrl || (!useGmailMailer && (!resendKey || !from))) {
        return json({ error: 'Parent approval email is not configured. Configure ATHLETEN_GMAIL_SCRIPT_URL and ATHLETEN_MAILER_SECRET for the Gmail mailer, or RESEND_API_KEY and PARENT_APPROVAL_FROM for Resend, plus ATHLETEN_PUBLIC_URL.' }, 503)
      }
      if (gmailScriptUrl && !mailerSecret) {
        return json({ error: 'The Gmail mailer secret is missing from server configuration.' }, 503)
      }
      if (useGmailMailer) {
        try {
          const mailerUrl = new URL(gmailScriptUrl!)
          if (mailerUrl.protocol !== 'https:' || mailerUrl.hostname !== 'script.google.com' || !mailerUrl.pathname.includes('/macros/s/') || !mailerUrl.pathname.endsWith('/exec')) {
            return json({ error: 'The Gmail mailer URL is invalid.' }, 503)
          }
        } catch {
          return json({ error: 'The Gmail mailer URL is invalid.' }, 503)
        }
      }

      const secretKey = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') || '{}')['default']
      if (!secretKey) return json({ error: 'Server security configuration is incomplete.' }, 500)
      const admin = createClient(Deno.env.get('SUPABASE_URL')!, secretKey, { auth: { autoRefreshToken: false, persistSession: false } })
      const { data: sendClaim, error: sendClaimError } = await admin.rpc(
        'claim_parent_approval_email_send',
        { p_user_id: userId },
      )
      if (sendClaimError) {
        console.error('Parent approval email rate-limit claim failed', sendClaimError)
        return json({ error: 'Parent approval email service is temporarily unavailable. Please retry later.' }, 503)
      }
      if (!sendClaim) {
        return json({ error: 'A parent/guardian approval email was sent recently. Wait five minutes before requesting another.' }, 429)
      }

      const token = randomToken()
      const tokenHash = await sha256(token)
      const expiresAt = new Date(Date.now() + 72 * 60 * 60 * 1000).toISOString()
      const { data: updatedAgeRecord, error: updateError } = await admin.from('age_verifications')
        .update({
          parent_email: parentEmail,
          token_hash: tokenHash,
          token_expires_at: expiresAt,
          status: currentAge?.status === 'approved' ? 'approved' : 'pending',
          approved_at: currentAge?.status === 'approved' ? currentAge.approved_at : null,
          rewarded_ads_consent_status: 'pending',
          rewarded_ads_consent_at: null,
          rewarded_ads_consent_version: '2026-12-19',
          rejected_at: null,
          updated_at: new Date().toISOString(),
        })
        .eq('user_id', userId)
        .in('status', ['pending', 'rejected', 'approved'])
        .select('id')
        .maybeSingle()
      if (updateError) return json({ error: 'Parent approval request could not be created.' }, 500)
      if (!updatedAgeRecord) return json({ error: 'This approval request changed while it was being processed. Refresh the page and try again.' }, 409)

      const clearUnsentToken = async () => {
        const { error } = await admin.from('age_verifications').update({ token_hash: null, token_expires_at: null, updated_at: new Date().toISOString() }).eq('user_id', userId).eq('token_hash', tokenHash)
        if (error) console.error('Failed to clear unsent parent approval token', error)
      }

      const approvalUrl = `${siteUrl}/parent-approval?token=${encodeURIComponent(token)}`
      const athleteName = String(profileRow.full_name || 'your athlete').replace(/[<>]/g, '')
      const email = parentApprovalEmail(athleteName, approvalUrl)
      try {
        if (useGmailMailer) {
          const mailerResponse = await fetch(gmailScriptUrl!, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ secret: mailerSecret, to: parentEmail, ...email }),
            redirect: 'follow',
            signal: AbortSignal.timeout(15000),
          })
          if (!mailerResponse.ok) {
            await clearUnsentToken()
            return json({ error: 'The Gmail mailer could not send the parent approval email. Please try again.' }, 502)
          }
          let mailerResult: { ok?: boolean; error?: string } | null = null
          try { mailerResult = await mailerResponse.json() } catch { /* A valid JSON confirmation is required. */ }
          if (!mailerResult?.ok) {
            await clearUnsentToken()
            return json({ error: 'The Gmail mailer did not confirm sending the parent approval email. Please try again.' }, 502)
          }
        } else {
          const response = await fetch('https://api.resend.com/emails', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${resendKey}` },
            body: JSON.stringify({ from, to: [parentEmail], ...email }),
            signal: AbortSignal.timeout(15000),
          })
          if (!response.ok) {
            await clearUnsentToken()
            return json({ error: 'The parent approval email could not be sent. Please try again.' }, 502)
          }
        }
      } catch (sendError) {
        await clearUnsentToken()
        console.error('Parent approval email delivery failed', sendError)
        return json({ error: 'The parent approval email could not be sent. Please try again.' }, 502)
      }

      return json({ status: 'pending', age_years: ageYears, expires_at: expiresAt })
    } catch (error) {
      console.error(error)
      return json({ error: error instanceof Error ? error.message : 'Parent approval could not be started.' }, 500)
    }
  }),
}
