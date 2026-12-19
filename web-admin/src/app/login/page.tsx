"use client";

import React, { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { friendlyErrorMessage } from "@/lib/errors";

const OWNER_ONLY_MSG =
  "Access restricted to Owners only. Field salesmen must use the IDMS Mobile App.";

export default function LoginPage() {
  const router = useRouter();
  const supabase = useMemo(() => createClient(), []);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [showPassword, setShowPassword] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    if (params.get("error") === "owner_only") {
      setError(OWNER_ONLY_MSG);
    }
  }, []);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setLoading(true);
    setError(null);
    try {
      const { data: authData, error: signInErr } = await supabase.auth.signInWithPassword({
        email: email.trim(),
        password,
      });
      if (signInErr) {
        setError(friendlyErrorMessage(signInErr));
        return;
      }

      if (authData.user) {
        const { data: profile } = await supabase
          .from("profiles")
          .select("role, is_active")
          .eq("id", authData.user.id)
          .maybeSingle();

        if (!profile || profile.role !== "owner" || !profile.is_active) {
          await supabase.auth.signOut();
          setError(OWNER_ONLY_MSG);
          return;
        }
      }

      router.push("/");
      router.refresh();
    } finally {
      setLoading(false);
    }
  }

  return (
    <div className="min-h-screen bg-surface-canvas flex items-center justify-center p-gutter-xl">
      <div className="w-full max-w-md bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col gap-gutter-lg">
        <div className="flex items-center gap-gutter-md">
          <div className="w-10 h-10 rounded bg-primary text-on-primary flex items-center justify-center shrink-0">
            <span className="material-symbols-outlined text-[22px]" aria-hidden="true">
              inventory_2
            </span>
          </div>
          <div>
            <h1 className="font-headline text-headline-md text-on-surface">
              IDMS Office Desk
            </h1>
            <p className="font-body text-body-sm text-on-surface-subtle">
              Sign in with your Owner account
            </p>
          </div>
        </div>

        {error && (
          <div
            role="alert"
            className="px-gutter-md py-gutter-sm rounded bg-danger-container text-on-danger-container font-body text-body-sm"
          >
            {error}
          </div>
        )}

        <form onSubmit={handleSubmit} className="flex flex-col gap-gutter-md">
          <div className="flex flex-col gap-gutter-xs">
            <label htmlFor="email" className="font-label text-label-md text-on-surface-muted">
              Email Address
            </label>
            <input
              id="email"
              type="email"
              required
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              placeholder="owner@distributor.in"
              className="w-full px-gutter-md py-gutter-sm bg-surface-canvas border border-outline-subtle rounded text-body-md text-on-surface focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
            />
          </div>

          <div className="flex flex-col gap-gutter-xs">
            <label htmlFor="password" className="font-label text-label-md text-on-surface-muted">
              Password
            </label>
            <div className="relative flex items-center">
              <input
                id="password"
                type={showPassword ? "text" : "password"}
                required
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                placeholder="••••••••"
                className="w-full pl-gutter-md pr-10 py-gutter-sm bg-surface-canvas border border-outline-subtle rounded text-body-md text-on-surface focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
              />
              <button
                type="button"
                onClick={() => setShowPassword((v) => !v)}
                aria-label={showPassword ? "Hide password" : "Show password"}
                className="absolute right-2.5 text-on-surface-subtle hover:text-on-surface inline-flex items-center justify-center"
              >
                <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                  {showPassword ? "visibility_off" : "visibility"}
                </span>
              </button>
            </div>
          </div>

          <button
            type="submit"
            disabled={loading}
            className="mt-gutter-sm w-full inline-flex items-center justify-center gap-gutter-sm bg-primary hover:bg-primary-hover text-on-primary px-gutter-lg py-gutter-sm rounded font-label text-label-lg transition-colors duration-state-change disabled:opacity-60"
          >
            {loading ? "Signing in..." : "Sign In"}
          </button>
        </form>
      </div>
    </div>
  );
}
