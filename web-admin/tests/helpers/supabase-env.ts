import fs from "node:fs";
import path from "node:path";
import dotenv from "dotenv";
import { createClient } from "@supabase/supabase-js";

export function loadMonorepoEnv() {
  const webEnv = path.resolve(__dirname, "../../.env.local");
  const supaEnv = path.resolve(__dirname, "../../../supabase/.env");
  if (fs.existsSync(webEnv)) dotenv.config({ path: webEnv });
  if (fs.existsSync(supaEnv)) dotenv.config({ path: supaEnv, override: false });
}

export function getTestSupabaseClients() {
  loadMonorepoEnv();
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL || process.env.SUPABASE_URL;
  const anonKey =
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY || process.env.SUPABASE_PUBLISHABLE_KEY;
  const secretKey =
    process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SUPABASE_SECRET_KEY;

  if (!url || !anonKey || !secretKey) {
    throw new Error("Missing Supabase env vars for integration tests.");
  }

  const admin = createClient(url, secretKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const createAnonClient = () =>
    createClient(url, anonKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

  return { url, anonKey, secretKey, admin, createAnonClient };
}
