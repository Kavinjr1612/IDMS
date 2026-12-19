import fs from "node:fs";
import path from "node:path";
import { createClient } from "@supabase/supabase-js";

function readFallbackSupabaseEnv(): Record<string, string> {
  const out: Record<string, string> = {};
  const candidates = [
    path.resolve(process.cwd(), ".env.local"),
    path.resolve(process.cwd(), "../supabase/.env"),
  ];
  for (const filePath of candidates) {
    try {
      if (!fs.existsSync(filePath)) continue;
      const raw = fs.readFileSync(filePath, "utf8");
      for (const line of raw.split(/\r?\n/)) {
        const trimmed = line.trim();
        if (!trimmed || trimmed.startsWith("#")) continue;
        const eq = trimmed.indexOf("=");
        if (eq <= 0) continue;
        const k = trimmed.slice(0, eq).trim();
        const v = trimmed.slice(eq + 1).trim();
        if (k && v && !out[k]) out[k] = v;
      }
    } catch {
      // Ignore unreadable env file paths
    }
  }
  return out;
}

/**
 * Server-only Supabase admin client using SUPABASE_SERVICE_ROLE_KEY or SUPABASE_SECRET_KEY.
 * Never import this module into client components.
 */
export function getSupabaseAdmin() {
  const fallback = readFallbackSupabaseEnv();
  const url =
    process.env.NEXT_PUBLIC_SUPABASE_URL ||
    process.env.SUPABASE_URL ||
    fallback.NEXT_PUBLIC_SUPABASE_URL ||
    fallback.SUPABASE_URL;

  const secretKey =
    process.env.SUPABASE_SERVICE_ROLE_KEY ||
    process.env.SUPABASE_SECRET_KEY ||
    fallback.SUPABASE_SERVICE_ROLE_KEY ||
    fallback.SUPABASE_SECRET_KEY;

  if (!url || !secretKey) {
    throw new Error(
      "Missing SUPABASE_SECRET_KEY (or SUPABASE_SERVICE_ROLE_KEY) in server environment."
    );
  }

  return createClient(url, secretKey, {
    auth: {
      autoRefreshToken: false,
      persistSession: false,
    },
  });
}
