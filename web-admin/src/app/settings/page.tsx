"use client";

import React, { useEffect, useMemo, useState } from "react";
import { AppLayout } from "@/components/AppLayout";
import { createClient } from "@/lib/supabase/client";
import type { CompanySettings } from "@/types/database";

export default function SettingsPage() {
  const supabase = useMemo(() => createClient(), []);
  const [settings, setSettings] = useState<CompanySettings>({
    id: 1,
    company_name: "",
    gstin: "",
    state_code: "27",
    address: "",
    phone: "",
    email: "",
    invoice_prefix: "INV",
  });
  const [saving, setSaving] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);

  useEffect(() => {
    supabase
      .from("company_settings")
      .select("*")
      .eq("id", 1)
      .maybeSingle()
      .then(({ data }) => {
        if (data) setSettings(data as CompanySettings);
      });
  }, [supabase]);

  async function handleSave(e: React.FormEvent) {
    e.preventDefault();
    setSaving(true);
    setMsg(null);
    const derivedState =
      settings.gstin.trim().length >= 2
        ? settings.gstin.trim().slice(0, 2)
        : settings.state_code;

    const { error } = await supabase
      .from("company_settings")
      .update({
        company_name: settings.company_name.trim(),
        gstin: settings.gstin.trim().toUpperCase(),
        state_code: derivedState,
        address: settings.address,
        phone: settings.phone,
        email: settings.email,
        invoice_prefix: settings.invoice_prefix.trim().toUpperCase() || "INV",
      })
      .eq("id", 1);

    setSaving(false);
    setMsg(error ? error.message : "Company GSTIN & settings saved.");
  }

  return (
    <AppLayout hideSearch>
      <main className="flex-1 p-gutter-xl max-w-3xl w-full mx-auto flex flex-col gap-gutter-lg">
        <div>
          <h1 className="font-headline text-headline-lg text-on-surface">
            Distributor &amp; GSTIN Settings
          </h1>
          <p className="font-body text-body-md text-on-surface-muted">
            Configure your firm GSTIN and home state code used to split CGST+SGST vs IGST
          </p>
        </div>

        {msg && (
          <div className="px-gutter-md py-gutter-sm rounded bg-primary-container text-on-primary-container font-label text-label-sm">
            {msg}
          </div>
        )}

        <form
          onSubmit={handleSave}
          className="bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm grid grid-cols-1 sm:grid-cols-2 gap-gutter-md"
        >
          <div className="sm:col-span-2 flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">
              Distributor Firm Name
            </label>
            <input
              required
              type="text"
              value={settings.company_name}
              onChange={(e) => setSettings({ ...settings, company_name: e.target.value })}
              className="px-gutter-md py-gutter-sm bg-surface-canvas border border-outline-subtle rounded text-body-md"
            />
          </div>
          <div className="flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">GSTIN</label>
            <input
              type="text"
              maxLength={15}
              value={settings.gstin}
              onChange={(e) => setSettings({ ...settings, gstin: e.target.value.toUpperCase() })}
              className="px-gutter-md py-gutter-sm bg-surface-canvas border border-outline-subtle rounded font-mono text-mono-md"
            />
          </div>
          <div className="flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">
              Invoice Prefix (e.g. INV)
            </label>
            <input
              required
              type="text"
              maxLength={5}
              value={settings.invoice_prefix}
              onChange={(e) =>
                setSettings({ ...settings, invoice_prefix: e.target.value.toUpperCase() })
              }
              className="px-gutter-md py-gutter-sm bg-surface-canvas border border-outline-subtle rounded font-mono text-mono-md"
            />
          </div>
          <div className="flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">Phone</label>
            <input
              type="text"
              value={settings.phone ?? ""}
              onChange={(e) => setSettings({ ...settings, phone: e.target.value })}
              className="px-gutter-md py-gutter-sm bg-surface-canvas border border-outline-subtle rounded text-body-md"
            />
          </div>
          <div className="flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">Email</label>
            <input
              type="email"
              value={settings.email ?? ""}
              onChange={(e) => setSettings({ ...settings, email: e.target.value })}
              className="px-gutter-md py-gutter-sm bg-surface-canvas border border-outline-subtle rounded text-body-md"
            />
          </div>
          <div className="sm:col-span-2 flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">Address</label>
            <textarea
              rows={2}
              value={settings.address ?? ""}
              onChange={(e) => setSettings({ ...settings, address: e.target.value })}
              className="px-gutter-md py-gutter-sm bg-surface-canvas border border-outline-subtle rounded text-body-md"
            />
          </div>
          <div className="sm:col-span-2 flex justify-end pt-gutter-sm">
            <button
              type="submit"
              disabled={saving}
              className="bg-primary hover:bg-primary-hover text-on-primary px-gutter-lg py-gutter-sm rounded font-label text-label-md"
            >
              {saving ? "Saving..." : "Save Settings"}
            </button>
          </div>
        </form>
      </main>
    </AppLayout>
  );
}
