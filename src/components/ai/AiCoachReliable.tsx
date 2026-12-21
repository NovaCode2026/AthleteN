import { useEffect, useState } from "react";
import { Sparkles } from "lucide-react";

type Toast = { type: "success" | "error" | "warning"; message: string } | null;

type Props = { accessToken?: string; setToast: (toast: Toast) => void };

async function parseApiResponse(response: Response) {
  const raw = await response.text();
  if (!raw.trim()) return { error: `AI service returned an empty response (HTTP ${response.status}).` };
  try {
    return JSON.parse(raw) as { answer?: string; error?: string };
  } catch {
    const preview = raw.replace(/\s+/g, " ").trim().slice(0, 180);
    return { error: preview ? `AI service returned an invalid response: ${preview}` : "AI service returned an invalid response." };
  }
}

export default function AiCoachReliable({ accessToken, setToast }: Props) {
  const [topic, setTopic] = useState("Training Coach");
  const [prompt, setPrompt] = useState("");
  const [answer, setAnswer] = useState("");
  const [loading, setLoading] = useState(false);
  const [providerConsent, setProviderConsent] = useState(false);
  useEffect(() => {
    let active = true;
    if (!accessToken) { setProviderConsent(false); return; }
    void fetch("/.netlify/functions/ai-consent", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${accessToken}` },
      body: JSON.stringify({ action: "status" })
    }).then(async response => ({ response, payload: await response.json().catch(() => ({})) }))
      .then(({ response, payload }) => { if (active) setProviderConsent(response.ok && payload.accepted === true); })
      .catch(() => { if (active) setProviderConsent(false); });
    return () => { active = false; };
  }, [accessToken]);

  async function updateProviderConsent(accepted: boolean) {
    if (!accessToken) { setToast({ type: "error", message: "Please sign in before managing AI data-sharing consent." }); return; }
    try {
      const response = await fetch("/.netlify/functions/ai-consent", {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${accessToken}` },
        body: JSON.stringify({ action: accepted ? "accept" : "withdraw" })
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok || payload.accepted !== accepted) throw new Error(payload.error || "Consent could not be saved.");
      setProviderConsent(accepted);
      setToast({ type: "success", message: accepted ? "AI data-sharing consent saved." : "AI data-sharing consent withdrawn." });
    } catch (error) {
      setToast({ type: "error", message: error instanceof Error ? error.message : "Consent could not be saved." });
    }
  }

  async function ask() {
    if (!prompt.trim()) { setToast({ type: "warning", message: "Enter a training question before asking AI Coach." }); return; }
    if (!accessToken) { setToast({ type: "error", message: "Please sign in again before using AI Coach." }); return; }
    if (!providerConsent) { setToast({ type: "warning", message: "Review and accept how AI Coach uses your records before sending a question." }); return; }
    setLoading(true); setAnswer("");
    try {
      const response = await fetch("/.netlify/functions/ai-coach", { method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${accessToken}` }, body: JSON.stringify({ topic, prompt: prompt.trim(), providerConsent: true }) });
      const payload = await parseApiResponse(response);
      if (!response.ok) throw new Error(payload.error || `AI request failed (HTTP ${response.status}).`);
      if (!payload.answer?.trim()) throw new Error("AI Coach returned no answer. Please try again.");
      setAnswer(payload.answer.trim());
    } catch (error) {
      setToast({ type: "error", message: error instanceof Error ? error.message : "AI request failed." });
    } finally { setLoading(false); }
  }

  return <FeaturePage title="Secure AI Coach"><section className="card panel ai-panel"><p className="notice" role="status">AI Coach is included during the free-launch phase. Availability is subject to Groq service limits.</p><div className="inline-actions"><Sparkles size={18}/><strong>Athlete performance assistant</strong></div><select value={topic} onChange={(e) => setTopic(e.target.value)} aria-label="AI coaching topic">{["Training Coach","Tournament Preparation","Match Analysis","Nutrition Advice","Recovery Advice","Goal Suggestions","Performance Reports","Motivational Feedback"].map((item) => <option key={item}>{item}</option>)}</select><textarea value={prompt} onChange={(e) => setPrompt(e.target.value)} placeholder="Describe your training, tournament situation, recovery question, or performance goal." /><label className="ai-provider-consent"><input type="checkbox" checked={providerConsent} onChange={event => void updateProviderConsent(event.target.checked)} /><span>I understand that my question and permitted training, competition, match, goal and medal records are sent to Groq, an external AI provider. Weight and dedicated injury logs are excluded; free-text notes may contain personal details, so do not include anything you do not want sent to Groq.</span></label><button className="btn primary" onClick={() => void ask()} disabled={loading}>{loading ? "Thinking…" : "Ask AI Coach"}</button>{answer && <div className="answer" role="status">{answer}</div>}</section></FeaturePage>;
}

function FeaturePage({ title, children }: { title: string; children: React.ReactNode }) { return <><div className="page-head"><div><p className="eyebrow">AthleteN V2</p><h2>{title}</h2></div></div>{children}</>; }
