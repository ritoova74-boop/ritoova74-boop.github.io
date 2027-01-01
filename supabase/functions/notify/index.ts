// E-mails automatiques Ritoova : réservation confirmée, chauffeur trouvé, facture PDF, annulation, candidature chauffeur.
// Appelée par la base (supabase/emails.sql). Secrets à définir dans Supabase > Edge Functions > Secrets :
//   RESEND_KEY (clé Resend), MAIL_FROM (« Ritoova <bonjour@ritoova.be> »), MAIL_ADMIN (votre adresse), HOOK_SECRET (même valeur que dans emails.sql), SITE (https://www.ritoova.be), BIZ (JSON : name, trade, bce, vat, addr, mail, vatExempt)
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { invoicePDF } from "./facture.js";
import { buildMail } from "./mails.js";
const E = (k: string) => Deno.env.get(k) ?? "";
Deno.serve(async (req) => {
  const s = req.headers.get("x-hook") ?? "", k = E("HOOK_SECRET");
  if (!k || s.length !== k.length || ![...s].reduce((ok, c, i) => (c === k[i]) && ok, true)) return new Response("non", { status: 401 });
  const { event, id } = await req.json(); const db = createClient(E("SUPABASE_URL"), E("SUPABASE_SERVICE_ROLE_KEY")); const biz = JSON.parse(E("BIZ") || "{}"), site = E("SITE");
  let to = "", data: any = {}, files: any[] = [];
  if (event.startsWith("app_")) { const { data: a } = await db.from("driver_applications").select("*").eq("id", id).single(); if (!a) return new Response("absent"); data = { app: a }; to = event === "app_new" ? E("MAIL_ADMIN") : a.email; }
  else { const { data: r } = await db.from("rides").select("*").eq("id", id).single(); if (!r?.user_id) return new Response("absent"); const { data: p } = await db.from("profiles").select("*").eq("id", r.user_id).single(); if (!p) return new Response("absent");
    const ride = { ...r.data, id: r.id, status: r.status }; data = { ride, client: p }; to = p.email;
    if (event === "done" || (event === "cancelled" && +ride.cancelFee > 0)) { const b = invoicePDF({ biz, ride, lang: "fr", client: { name: `${p.first} ${p.last}`.trim(), company: p.company, vat: p.vat, address: p.address, email: p.email } }); let t = ""; for (const x of b) t += String.fromCharCode(x); files = [{ filename: `Ritoova ${ride.invoice || ride.id}.pdf`, content: btoa(t) }]; } }
  const m = buildMail(event, { ...data, site, biz }); if (!m || !to) return new Response("rien");
  const r = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${E("RESEND_KEY")}`, "Content-Type": "application/json", "Idempotency-Key": `${event}-${id}` }, body: JSON.stringify({ from: E("MAIL_FROM"), to, subject: m.subject, html: m.html, attachments: files }) });
  return new Response(r.ok ? "envoyé" : await r.text(), { status: r.ok ? 200 : 502 });
});
