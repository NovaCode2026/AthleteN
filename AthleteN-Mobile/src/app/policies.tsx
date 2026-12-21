import { Modal, ScrollView, StyleSheet, Text, View, Pressable } from 'react-native';
import { useEffect, useState } from 'react';
import { Alert } from 'react-native';
import { useAuth } from '@/context/AuthContext';
import { useLocalSearchParams, useRouter } from 'expo-router';
import { SafeAreaView } from 'react-native-safe-area-context';
import { Colors } from '@/constants/theme';

const c = Colors.dark;
const POLICY_VERSION = '2026-12-20';

const privacySections = [
  ['What we collect', 'Depending on the features you use, AthleteN may collect account information, athlete profile information, training and performance information, messages and reports, connected-service information, transaction status, and technical/security information.'],
  ['How we use information', 'We use information to operate accounts and features, provide athlete/coach/academy functionality, authenticate users, process subscriptions, provide requested integrations, support users, prevent abuse, and improve reliability and performance.'],
  ['Sharing', 'AthleteN does not sell personal information as a standalone data product. Information may be processed by service providers that operate hosting, authentication, databases, payments, email, AI, analytics/diagnostics, and other infrastructure, or shared when you request a connected integration or when legally required.'],
  ['Shared information', 'Information can be visible to other authorized users when you use profile, messaging, coach, academy, team, or other sharing features. Do not submit information you do not want an authorized recipient to see.'],
  ['Children and teens', 'AthleteN includes age-safety controls for younger users. Where required, age verification and parent/guardian approval workflows may apply. We aim to collect only information reasonably necessary for the service.'],
  ['Security', 'We use reasonable technical and organizational safeguards, including authenticated access and access controls. No online service can guarantee absolute security.'],
  ['Retention', 'Information is retained as reasonably necessary for the service, security, account and transaction records, dispute handling, and legal obligations. Retention periods can differ by data type.'],
  ['Your choices', 'Depending on applicable law, users may have rights to access, correct, export, restrict, or delete certain information and to withdraw consent where processing is based on consent. Privacy requests can be sent to novacode.create@gmail.com.'],
  ['Changes', 'The Privacy Policy may change when services, practices, or legal requirements change. Material changes will be communicated where appropriate and where law requires notice or consent.'],
];

const termSections = [
  ["Agreement and scope", "These Terms cover AthleteN website, mobile apps, APIs, athlete tools, coach/academy workspaces, scanner, messaging, subscriptions and related services. Acceptance must be affirmative where law requires it. Mandatory Indian law prevails. See the full website Terms of Service."],
  ["Eligibility and minors", "Contractual capacity is governed by applicable law, including section 11 of the Indian Contract Act, 1872. Users under 18 must not be treated as independently entering binding commercial contracts merely by tapping Accept. Parent/guardian authorisation and separate legally required personal-data consent must be obtained. Applicable child safeguards must be implemented before relevant processing."],
  ["Accounts and roles", "Provide accurate details and protect credentials. Athlete, coach, academy, admin and super-admin permissions are limited to backend-authorised capabilities. Do not share privileged accounts or access another person’s records without authority."],
  ["Features and availability", "Depending on plan and availability, AthleteN may provide profiles, training, attendance, competitions, medals, documents, weight/performance records, messaging, analytics, coach/academy workspaces, AI tools, scanner and subscriptions. Features may change subject to applicable law and purchase terms."],
  ["Sports, health and AI safety", "AthleteN is not a medical device or substitute for a qualified coach, doctor, physiotherapist, dietitian or emergency service. AI/scanner outputs may be wrong and do not guarantee performance, selection, medals, eligibility or injury prevention. Do not rely on AthleteN alone for safety-critical training, injury, medication or food decisions."],
  ["User content and permissions", "You retain rights you lawfully own and must have permission to submit images, documents and other people’s data. AthleteN receives only the limited permissions needed to operate the requested feature, subject to its Privacy Policy and law."],
  ["Acceptable use and reports", "No unlawful use, harassment, impersonation, fraudulent verification, malware, unauthorised access, scraping personal/protected data, or harm to children/users. Report abuse, privacy or security concerns through available controls or novacode.create@gmail.com."],
  ["Intellectual property", "AthleteN’s operator-owned software, branding and content remain protected. Use is limited to the intended service; third-party components follow their own licences."],
  ["Subscriptions, billing and refunds", "Before purchase, checkout must disclose price/currency, billing period, features/limits, taxes/fees, renewal, cancellation and refund terms. Recurring payments require affirmative consent and applicable payment-rule compliance. Consumer rights and mandatory refunds cannot be waived by a blanket no-refund term."],
  ["Third parties and data", "AthleteN may rely on hosting, authentication, storage, AI, payment and other providers. Personal data is handled under the Privacy Policy and applicable Indian law, including relevant IT Act 2000 and DPDP Act 2023/Rules 2025 provisions as they commence and apply."],
  ["Grievances and intermediary rules", "Where applicable, AthleteN will follow duties under the IT Act 2000 and IT (Intermediary Guidelines and Digital Media Ethics Code) Rules 2021 as amended. Required grievance officer details must be real and published before launch. Current contact: novacode.create@gmail.com."],
  ["Suspension, deletion and liability", "Access may be restricted for security, abuse, fraud, unlawful use or legal compliance, subject to required process. Account deletion may be requested using available controls or by email; lawful records may be retained. Nothing excludes non-waivable consumer or statutory rights."],
  ["Law and operator details", "Indian law applies subject to mandatory law and lawful jurisdiction. Operator currently identified as Nova Code; contracting legal identity, valid business address, support process and any required grievance officer details must be completed before public/commercial launch. Contact: novacode.create@gmail.com."],
];

export default function PoliciesScreen() {
  const { session } = useAuth();
  const [aiConsentAccepted, setAiConsentAccepted] = useState(false);
  const [consentBusy, setConsentBusy] = useState(false);
  const [showConsentConfirm, setShowConsentConfirm] = useState(false);
  const router = useRouter();
  const params = useLocalSearchParams<{ tab?: string }>();
  const [tab, setTab] = useState<'privacy' | 'terms'>(params.tab === 'terms' ? 'terms' : 'privacy');
  const sections = tab === 'privacy' ? privacySections : termSections;

  useEffect(() => {
    let active = true;
    void (async () => {
      if (!session?.access_token) { setAiConsentAccepted(false); return; }
      try {
        const baseUrl = (process.env.EXPO_PUBLIC_ATHLETEN_API_URL || 'https://athleten.netlify.app').replace(/\/$/, '');
        const response = await fetch(baseUrl + '/.netlify/functions/ai-consent', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + session.access_token },
          body: JSON.stringify({ action: 'status' })
        });
        const payload = await response.json().catch(() => ({}));
        if (active) setAiConsentAccepted(response.ok && payload.accepted === true);
      } catch {
        if (active) setAiConsentAccepted(false);
      }
    })();
    return () => { active = false; };
  }, [session?.access_token]);

  return (
    <SafeAreaView style={styles.screen}>
      <View style={styles.header}>
        <Pressable onPress={() => router.back()}><Text style={styles.back}>‹ BACK</Text></Pressable>
        <View>
          <Text style={styles.kicker}>ATHLETEN POLICIES</Text>
          <Text style={styles.title}>Policies &amp; rules</Text>
        </View>
        <Text style={styles.version}>v{POLICY_VERSION}</Text>
      </View>

      <View style={styles.tabs}>
        <Pressable onPress={() => setTab('privacy')} style={[styles.tab, tab === 'privacy' && styles.activeTab]}>
          <Text style={[styles.tabText, tab === 'privacy' && styles.activeTabText]}>PRIVACY</Text>
        </Pressable>
        <Pressable onPress={() => setTab('terms')} style={[styles.tab, tab === 'terms' && styles.activeTab]}>
          <Text style={[styles.tabText, tab === 'terms' && styles.activeTabText]}>TERMS</Text>
        </Pressable>
      </View>

      <ScrollView contentContainerStyle={styles.content}>
        <View style={styles.notice}>
          <Text style={styles.noticeTitle}>{tab === 'privacy' ? 'Privacy Policy' : 'Terms of Service'}</Text>
          <Text style={styles.noticeText}>
            {tab === 'privacy'
              ? 'How AthleteN handles information, security, sharing, retention and user choices.'
              : 'The rules for using AthleteN, including accounts, AI, safety, subscriptions and acceptable use.'}
          </Text>
        </View>

        {sections.map(([heading, body]) => (
          <View key={heading} style={styles.section}>
            <Text style={styles.heading}>{heading}</Text>
            <Text style={styles.body}>{body}</Text>
          </View>
        ))}

        {tab === 'terms' ? (
          <View style={styles.aiConsent}>
            <Text style={styles.heading}>AI Coach — third-party data processing consent</Text>
            <Text style={styles.body}>When you use AI Coach, your chat messages and selected AthleteN training, competition, match, goal and medal records are sent to Groq, an external AI provider, to generate replies. Weight records and dedicated injury logs are excluded. Free-text notes may contain personal information. Groq processes the submitted information under its own service terms and privacy practices. AI Coach will not send a request until you explicitly accept this separate consent. You can withdraw consent at any time using the control below; AI Coach will then stop sending data until you accept again. You can also contact novacode.create@gmail.com. This consent is separate from general acceptance of the Terms.</Text>
            <Text style={styles.consentStatus}>{aiConsentAccepted ? 'AI data-sharing consent accepted for this policy version.' : 'AI data-sharing consent has not been accepted.'}</Text>
            <Pressable style={[styles.consentButton, consentBusy && { opacity: 0.6 }]} disabled={consentBusy} onPress={() => {
              if (!session?.access_token) { Alert.alert('Sign in required', 'Sign in to save your AI Coach consent.'); return; }
              setShowConsentConfirm(true);
            }}><Text style={styles.consentButtonText}>{consentBusy ? 'SAVING…' : aiConsentAccepted ? 'RECONFIRM AI CONSENT' : 'AGREE TO AI DATA PROCESSING'}</Text></Pressable>
            {aiConsentAccepted ? <Pressable disabled={consentBusy} onPress={() => { void (async () => {
              if (!session?.access_token) return;
              setConsentBusy(true);
              try {
                const baseUrl = (process.env.EXPO_PUBLIC_ATHLETEN_API_URL || 'https://athleten.netlify.app').replace(/\/$/, '');
                const response = await fetch(baseUrl + '/.netlify/functions/ai-consent', { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + session.access_token }, body: JSON.stringify({ action: 'withdraw' }) });
                const payload = await response.json().catch(() => ({}));
                if (!response.ok || payload.accepted !== false) throw new Error(payload.error || 'Withdrawal could not be saved.');
                setAiConsentAccepted(false);
              } catch (error) { Alert.alert('Withdrawal not saved', error instanceof Error ? error.message : 'Please try again.'); }
              finally { setConsentBusy(false); }
            })(); }}><Text style={styles.body}>Withdraw AI data-sharing consent</Text></Pressable> : null}
          </View>
        ) : null}

        <Modal visible={showConsentConfirm} transparent animationType="fade" onRequestClose={() => setShowConsentConfirm(false)}>
          <View style={styles.modalBackdrop}>
            <View style={styles.confirmCard}>
              <Text style={styles.confirmTitle}>Confirm AI data sharing</Text>
              <Text style={styles.confirmText}>I understand that my messages and the listed AthleteN records will be sent to Groq to generate AI Coach replies.</Text>
              <View style={styles.confirmActions}>
                <Pressable style={styles.confirmCancel} disabled={consentBusy} onPress={() => setShowConsentConfirm(false)}>
                  <Text style={styles.confirmActionText}>CANCEL</Text>
                </Pressable>
                <Pressable style={[styles.confirmAgree, consentBusy && { opacity: 0.6 }]} disabled={consentBusy} onPress={() => {
                  void (async () => {
                    if (!session?.access_token) { setShowConsentConfirm(false); Alert.alert('Sign in required', 'Sign in to save your AI Coach consent.'); return; }
                    setConsentBusy(true);
                    try {
                      const baseUrl = (process.env.EXPO_PUBLIC_ATHLETEN_API_URL || 'https://athleten.netlify.app').replace(/\/$/, '');
                      const response = await fetch(baseUrl + '/.netlify/functions/ai-consent', {
                        method: 'POST',
                        headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + session.access_token },
                        body: JSON.stringify({ action: 'accept' })
                      });
                      const payload = await response.json().catch(() => ({}));
                      if (!response.ok || payload.accepted !== true) throw new Error(payload.error || 'Consent could not be saved.');
                      setAiConsentAccepted(true);
                      setShowConsentConfirm(false);
                      Alert.alert('Consent saved', 'Your AI data-sharing consent has been saved.');
                    } catch (error) {
                      Alert.alert('Consent not saved', error instanceof Error ? error.message : 'Please try again.');
                    } finally { setConsentBusy(false); }
                  })();
                }}>
                  <Text style={styles.confirmActionText}>{consentBusy ? 'SAVING…' : 'I AGREE'}</Text>
                </Pressable>
              </View>
            </View>
          </View>
        </Modal>
        <View style={styles.contact}>
          <Text style={styles.contactTitle}>Questions or privacy requests?</Text>
          <Text style={styles.body}>Email novacode.create@gmail.com</Text>
        </View>

        <Text style={styles.footer}>
          Current production policy documents should be reviewed and finalized with appropriate legal advice before commercial launch, especially for minors, payments, consumer rights and the provider’s exact legal identity.
        </Text>
      </ScrollView>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  screen:{flex:1,backgroundColor:c.background},
  header:{paddingHorizontal:20,paddingTop:10,paddingBottom:14,flexDirection:'row',alignItems:'center',gap:14},
  back:{color:c.accentBright,fontSize:10,fontWeight:'900',letterSpacing:1},
  kicker:{color:c.accentBright,fontSize:8,fontWeight:'900',letterSpacing:1.5},
  title:{color:c.text,fontSize:24,fontWeight:'900',marginTop:3},
  version:{marginLeft:'auto',color:c.muted,fontSize:9,fontWeight:'800'},
  tabs:{flexDirection:'row',marginHorizontal:20,backgroundColor:c.surface,borderRadius:14,borderWidth:1,borderColor:c.border,padding:4},
  tab:{flex:1,paddingVertical:12,alignItems:'center',borderRadius:10},
  activeTab:{backgroundColor:c.accent},
  tabText:{color:c.muted,fontSize:10,fontWeight:'900',letterSpacing:1},
  activeTabText:{color:'#fff'},
  content:{padding:20,paddingBottom:48},
  notice:{backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong,borderRadius:18,padding:17,marginBottom:8},
  noticeTitle:{color:c.text,fontSize:18,fontWeight:'900'},
  noticeText:{color:c.muted,fontSize:12,lineHeight:19,marginTop:6},
  section:{paddingVertical:14,borderBottomWidth:1,borderBottomColor:c.border},
  heading:{color:c.text,fontSize:14,fontWeight:'900',marginBottom:6},
  body:{color:c.muted,fontSize:12,lineHeight:19},
  aiConsent:{marginTop:18,padding:17,borderRadius:16,backgroundColor:c.surface,borderWidth:1,borderColor:c.accentDeep,gap:10},consentStatus:{color:c.accentBright,fontSize:11,fontWeight:'800'},consentButton:{backgroundColor:c.accent,paddingVertical:13,paddingHorizontal:14,borderRadius:12,alignItems:'center'},consentButtonText:{color:'#fff',fontSize:10,fontWeight:'900',letterSpacing:.7},
  modalBackdrop:{flex:1,backgroundColor:'rgba(0,0,0,0.68)',justifyContent:'center',padding:24},confirmCard:{backgroundColor:'#242424',borderRadius:16,padding:22,gap:16},confirmTitle:{color:'#fff',fontSize:20,fontWeight:'800'},confirmText:{color:'#fff',fontSize:16,lineHeight:23},confirmActions:{flexDirection:'row',justifyContent:'flex-end',alignItems:'center',gap:22,marginTop:8},confirmCancel:{paddingVertical:10,paddingHorizontal:8},confirmAgree:{paddingVertical:10,paddingHorizontal:8},confirmActionText:{color:'#80cbc4',fontSize:14,fontWeight:'700'},
  contact:{marginTop:20,padding:17,borderRadius:16,backgroundColor:c.surface,borderWidth:1,borderColor:c.borderStrong},
  contactTitle:{color:c.text,fontSize:13,fontWeight:'900',marginBottom:5},
  footer:{color:c.muted,fontSize:10,lineHeight:16,marginTop:20},
});
