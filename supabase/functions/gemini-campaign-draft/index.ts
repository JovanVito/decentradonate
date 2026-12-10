import { createClient } from "npm:@supabase/supabase-js@2";
import { corsHeaders } from "npm:@supabase/supabase-js@^2/cors";

interface AllocationItem {
  label: string;
  amount: number;
}

interface CampaignDraftPayload {
  title: string;
  description: string;
  target: number;
  allocations: AllocationItem[];
}

const MAX_IDEA_LENGTH = 600;
const MIN_TARGET_RP = 5000;
const MAX_TARGET_RP = 10_000_000_000;

const CAMPAIGN_DRAFT_SCHEMA = {
  type: "object",
  properties: {
    title: {
      type: "string",
      description:
        "Judul kampanye donasi yang jelas, spesifik, dan tepercaya dalam bahasa Indonesia (maksimal 80 karakter).",
    },
    description: {
      type: "string",
      description:
        "Deskripsi kampanye transparan dalam 2-3 kalimat bahasa Indonesia yang menjelaskan penerima manfaat, tujuan, dan rencana penyaluran.",
    },
    target: {
      type: "integer",
      description:
        "Total target dana dalam Rupiah (bilangan bulat positif minimal 5000).",
    },
    allocations: {
      type: "array",
      description:
        "Daftar 2 sampai 6 pos rincian penggunaan dana yang total nominalnya tepat sama dengan target.",
      items: {
        type: "object",
        properties: {
          label: {
            type: "string",
            description: "Nama pos pengeluaran yang konkret dan terukur.",
          },
          amount: {
            type: "integer",
            description: "Nominal pos dalam Rupiah (bilangan bulat positif).",
          },
        },
        required: ["label", "amount"],
        additionalProperties: false,
      },
    },
  },
  required: ["title", "description", "target", "allocations"],
  additionalProperties: false,
} as const;

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function normalizeDraft(
  raw: Record<string, unknown>,
  requestedTarget?: number,
): CampaignDraftPayload {
  const title = typeof raw.title === "string" ? raw.title.trim() : "";
  const description =
    typeof raw.description === "string" ? raw.description.trim() : "";
  const rawTarget =
    typeof raw.target === "number" && Number.isFinite(raw.target)
      ? Math.round(raw.target)
      : 0;
  const target =
    requestedTarget && requestedTarget >= MIN_TARGET_RP
      ? requestedTarget
      : Math.max(MIN_TARGET_RP, rawTarget);

  if (!title || !description) {
    throw new Error("Respons AI tidak menyertakan judul atau deskripsi.");
  }

  const rawAllocations = Array.isArray(raw.allocations) ? raw.allocations : [];
  const allocations: AllocationItem[] = [];
  for (const item of rawAllocations) {
    if (!item || typeof item !== "object") continue;
    const record = item as Record<string, unknown>;
    const label = typeof record.label === "string" ? record.label.trim() : "";
    const amount =
      typeof record.amount === "number" && Number.isFinite(record.amount)
        ? Math.round(record.amount)
        : 0;
    if (label && amount > 0) {
      allocations.push({ label, amount });
    }
  }

  if (allocations.length === 0) {
    allocations.push({ label: "Penyaluran bantuan utama", amount: target });
  } else {
    // Reconcile allocations so the sum strictly equals target, matching mobile_publish_campaign.
    const currentSum = allocations.reduce((sum, item) => sum + item.amount, 0);
    if (currentSum !== target) {
      const scaled = allocations.map((item) => ({
        label: item.label,
        amount: Math.max(1000, Math.round((item.amount / currentSum) * target)),
      }));
      const scaledSum = scaled.reduce((sum, item) => sum + item.amount, 0);
      const diff = target - scaledSum;
      const last = scaled[scaled.length - 1];
      if (last.amount + diff > 0) {
        last.amount += diff;
      } else {
        scaled.length = 0;
        scaled.push({ label: allocations[0].label, amount: target });
      }
      allocations.splice(0, allocations.length, ...scaled);
    }
  }

  return { title, description, target, allocations };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Metode tidak didukung." }, 405);
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return jsonResponse({ error: "Sesi login diperlukan." }, 401);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseKey =
      Deno.env.get("SUPABASE_ANON_KEY") ??
      Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ??
      "";
    const supabaseClient = createClient(supabaseUrl, supabaseKey, {
      global: { headers: { Authorization: authHeader } },
    });

    const token = authHeader.replace(/^Bearer\s+/i, "").trim();
    const {
      data: { user },
      error: userError,
    } = await supabaseClient.auth.getUser(token);
    if (userError || !user) {
      return jsonResponse({ error: "Sesi tidak valid atau kedaluwarsa." }, 401);
    }

    const { data: settings, error: modeError } = await supabaseClient
      .from("mobile_profile_settings")
      .select("mode")
      .eq("user_id", user.id)
      .maybeSingle();
    if (modeError) return jsonResponse({ error: "Mode akun gagal diperiksa." }, 500);
    if (settings?.mode !== "fundraiser") {
      return jsonResponse({ error: "Aktifkan mode Penggalang Dana untuk membuat draf." }, 403);
    }

    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return jsonResponse({ error: "Format permintaan tidak valid." }, 400);
    }
    const idea = typeof body.idea === "string" ? body.idea.trim() : "";
    if (!idea) {
      return jsonResponse(
        { error: "Tuliskan ide atau tujuan kampanye terlebih dahulu." },
        400,
      );
    }
    if (idea.length > MAX_IDEA_LENGTH) {
      return jsonResponse(
        {
          error: `Ide kampanye maksimal ${MAX_IDEA_LENGTH} karakter.`,
        },
        400,
      );
    }

    let requestedTarget: number | undefined;
    if (body.target_rp !== undefined && body.target_rp !== null) {
      const parsedTarget =
        typeof body.target_rp === "number"
          ? Math.round(body.target_rp)
          : Number.NaN;
      if (
        !Number.isFinite(parsedTarget) ||
        parsedTarget < MIN_TARGET_RP ||
        parsedTarget > MAX_TARGET_RP
      ) {
        return jsonResponse(
          { error: "Target dana tidak valid (minimal Rp 5.000)." },
          400,
        );
      }
      requestedTarget = parsedTarget;
    }

    const apiKey = Deno.env.get("GEMINI_API_KEY");
    if (!apiKey) {
      return jsonResponse(
        {
          error:
            "GEMINI_API_KEY belum diatur pada Secrets Edge Function Supabase.",
        },
        503,
      );
    }

    const targetInstruction = requestedTarget
      ? `Target dana wajib tepat Rp ${requestedTarget}.`
      : "Tentukan target dana realistis dalam Rupiah (kelipatan Rp 50.000 atau Rp 100.000, minimal Rp 500.000 bila memungkinkan).";

    const response = await fetch(
      "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent",
      {
        method: "POST",
        headers: { "Content-Type": "application/json", "x-goog-api-key": apiKey },
        signal: AbortSignal.timeout(45000),
        body: JSON.stringify({
          systemInstruction: { parts: [{ text:
            "Buat draf kampanye donasi dalam bahasa Indonesia. Gunakan fakta dari ide pengguna dan tandai rencana sebagai usulan."
          }] },
          contents: [{ role: "user", parts: [{ text:
            `Ide kampanye: ${idea}\n${targetInstruction}\nSusun 3 sampai 5 pos alokasi dana yang jumlahnya tepat sama dengan target.`
          }] }],
          generationConfig: {
            responseMimeType: "application/json",
            responseJsonSchema: CAMPAIGN_DRAFT_SCHEMA,
            maxOutputTokens: 4096,
          },
        }),
      },
    );
    if (!response.ok) {
      console.error("gemini generateContent HTTP", response.status);
      return jsonResponse({ error: response.status === 429
        ? "Kuota Gemini sedang terbatas. Coba lagi nanti."
        : "Layanan Gemini gagal memproses draf. Coba lagi nanti."
      }, response.status === 429 ? 429 : 502);
    }

    const output = await response.json();
    const parts = output.candidates?.[0]?.content?.parts ?? [];
    const outputText = parts
      .filter((part: { thought?: boolean }) => !part.thought)
      .map((part: { text?: string }) => part.text ?? "")
      .join("");
    if (!outputText) {
      return jsonResponse(
        { error: "Gemini tidak mengembalikan draf kampanye." },
        502,
      );
    }

    const parsed = JSON.parse(outputText) as Record<string, unknown>;
    const draft = normalizeDraft(parsed, requestedTarget);
    return jsonResponse(draft, 200);
  } catch (error) {
    console.error("gemini-campaign-draft failed", error instanceof Error ? error.name : "UnknownError");
    return jsonResponse({ error: "Gagal membuat draf kampanye dengan AI." }, 502);
  }
});
