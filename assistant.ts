// دالة مُلهِم: إنشاء الحسابات، تغيير كلمة سر معلم، المساعد الذكي، تجهيز التحضير
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (body: unknown) =>
  new Response(JSON.stringify(body), { headers: { ...cors, "Content-Type": "application/json" } });
const url = () => Deno.env.get("SUPABASE_URL")!;
const service = () => createClient(url(), Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

async function gemini(payload: unknown) {
  const res = await fetch("https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent", {
    method: "POST",
    headers: { "x-goog-api-key": Deno.env.get("GEMINI_API_KEY")!, "content-type": "application/json" },
    body: JSON.stringify(payload),
  });
  if (res.status === 429) return { error: "المساعد وصل للحد المجاني حالياً، جرّب لاحقاً." };
  if (!res.ok) return { error: "المساعد غير متاح حالياً" };
  const data = await res.json();
  const text = (data.candidates?.[0]?.content?.parts ?? []).map((p: any) => p.text ?? "").join("");
  return text ? { text } : { error: "ما قدرت أجاوب، جرّب صياغة ثانية." };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const body = await req.json().catch(() => ({}));
  const str = (v: unknown, max: number) => (typeof v === "string" ? v.trim().slice(0, max) : "");

  if (body.action === "signup") {
    const username = str(body.username, 30).toLowerCase();
    if (!/^[a-z0-9_.]{3,30}$/.test(username)) return reply({ error: "اسم المستخدم: 3 أحرف إنجليزية أو أرقام على الأقل" });
    if (typeof body.password !== "string" || body.password.length < 6) return reply({ error: "كلمة السر 6 خانات على الأقل" });
    const profile = {
      username, name: str(body.name, 80), directorate: str(body.directorate, 80),
      school: str(body.school, 120), specialty: str(body.specialty, 40),
    };
    const admin = service();
    const { data, error } = await admin.auth.admin.createUser({ email: `${username}@mulhim.app`, password: body.password, email_confirm: true });
    if (error) return reply({ error: /already|registered|exists/i.test(error.message) ? "اسم المستخدم محجوز، اختر غيره" : "تعذر إنشاء الحساب" });
    const { error: e2 } = await admin.from("profiles").insert({ id: data.user.id, ...profile });
    if (e2) {
      await admin.auth.admin.deleteUser(data.user.id);
      return reply({ error: "تأكد من تعبئة كل الخانات" });
    }
    return reply({ ok: true });
  }

  const db = createClient(url(), req.headers.get("apikey") ?? Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
  });

  if (body.action === "reset") {
    const { data: isAdmin } = await db.rpc("is_admin");
    if (!isAdmin) return reply({ error: "غير مسموح" });
    if (typeof body.password !== "string" || body.password.length < 6) return reply({ error: "كلمة السر 6 خانات على الأقل" });
    const admin = service();
    // لا يغيّر إلا حسابات المعلمين
    const { data: p } = await admin.from("profiles").select("id").eq("id", body.userId).maybeSingle();
    if (!p) return reply({ error: "الحساب غير موجود" });
    const { error } = await admin.auth.admin.updateUserById(p.id, { password: body.password });
    return reply(error ? { error: "تعذر التغيير" } : { ok: true });
  }

  const isPlan = body.action === "plan";
  const prompt = str(body.prompt, 2000);
  if (!isPlan && !prompt) return reply({ error: "سؤال غير صالح" });
  if (isPlan && !str(body.topic, 200)) return reply({ error: "اكتب موضوع الدرس" });
  const { data: allowed } = await db.rpc("use_ai");
  if (!allowed) return reply({ error: "وصلت للحد اليومي للمساعد، جرّب بكرة." });

  if (isPlan) {
    const images = (Array.isArray(body.images) ? body.images : []).slice(0, 4)
      .filter((i: any) => typeof i?.data === "string" && i.data.length < 3_000_000)
      .map((i: any) => ({ inlineData: { mimeType: "image/jpeg", data: i.data } }));
    const ask = `جهّز خطة درس بالعربية الفصحى لمعلم في الأردن.
المبحث: ${str(body.subject, 80)}
الصف: ${str(body.grade, 40)}
عنوان الوحدة: ${str(body.unit, 200)}
موضوع الدرس: ${str(body.topic, 200)}
النتاجات التي كتبها المعلم: ${str(body.outcomes, 3000) || "لا يوجد"}
${images.length ? "الصور المرفقة هي صفحات الدرس، اعتمد على محتواها ونتاجاتها." : ""}
الحصة الواحدة 45 دقيقة. أعد JSON فقط بهذا الشكل:
{"lessons":"عدد الحصص","prior":"التعلم القبلي","outcomes":"النتاجات التعليمية، كل نتاج في سطر","stages":[{"teacher":"دور المعلم","learner":"دور المتعلم","time":"5 دقائق"}]}
المصفوفة stages فيها 4 عناصر بالترتيب: التهيئة والاندماج، الشرح والتفسير، التوسع ودعم التميز، تأكيد التعلم. اجعل كل خانة مختصرة (سطران إلى خمسة أسطر) حتى تتسع الخطة في صفحة واحدة.`;
    const out = await gemini({
      contents: [{ role: "user", parts: [{ text: ask }, ...images] }],
      generationConfig: { responseMimeType: "application/json" },
    });
    if (out.error) return reply(out);
    try {
      return reply({ plan: JSON.parse(out.text!) });
    } catch {
      return reply({ error: "ما طلع التحضير مزبوط، جرّب مرة ثانية." });
    }
  }

  const past = (Array.isArray(body.history) ? body.history : []).slice(-10)
    .filter((m: any) => (m?.role === "user" || m?.role === "model") && typeof m.text === "string" && m.text)
    .map((m: any) => ({ role: m.role, parts: [{ text: m.text.slice(0, 4000) }] }));
  return reply(await gemini({
    systemInstruction: { parts: [{ text: "أنت مساعد لمعلمين في الأردن. ساعدهم في تحضير الدروس والأنشطة والأسئلة. أجب بالعربية بوضوح واختصار وبدون تنسيق Markdown." }] },
    contents: [...past, { role: "user", parts: [{ text: prompt }] }],
  }));
});
