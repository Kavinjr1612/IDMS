"use client";

import React, { useEffect, useMemo, useState } from "react";
import { AppLayout } from "@/components/AppLayout";
import { createClient } from "@/lib/supabase/client";
import type { Beat, Profile } from "@/types/database";

interface BeatWithSalesman extends Beat {
  salesman?: { full_name: string } | null;
}

export default function BeatsPage() {
  const supabase = useMemo(() => createClient(), []);
  const [beats, setBeats] = useState<BeatWithSalesman[]>([]);
  const [staff, setStaff] = useState<Profile[]>([]);
  const [loading, setLoading] = useState(true);

  const [name, setName] = useState("");
  const [code, setCode] = useState("");
  const [dayOfWeek, setDayOfWeek] = useState("Monday");
  const [salesmanId, setSalesmanId] = useState("");
  const [saving, setSaving] = useState(false);

  async function loadAll() {
    setLoading(true);
    const [bRes, sRes] = await Promise.all([
      supabase
        .from("beats")
        .select("*, salesman:profiles(full_name)")
        .eq("is_active", true)
        .order("name"),
      supabase
        .from("profiles")
        .select("*")
        .eq("is_active", true)
        .order("role")
        .order("full_name"),
    ]);
    setBeats((bRes.data as unknown as BeatWithSalesman[] | null) ?? []);
    setStaff((sRes.data as Profile[] | null) ?? []);
    setLoading(false);
  }

  useEffect(() => {
    loadAll();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function handleCreateBeat(e: React.FormEvent) {
    e.preventDefault();
    if (!name.trim()) return;
    setSaving(true);
    await supabase.from("beats").insert({
      name: name.trim(),
      code: code.trim() || null,
      day_of_week: dayOfWeek,
      salesman_id: salesmanId || null,
    });
    setName("");
    setCode("");
    setSaving(false);
    await loadAll();
  }

  return (
    <AppLayout>
      <main className="flex-1 p-gutter-xl max-w-[1440px] w-full mx-auto flex flex-col gap-gutter-lg">
        <div>
          <h1 className="font-headline text-headline-lg text-on-surface">
            Beats &amp; Salesmen Routes
          </h1>
          <p className="font-body text-body-md text-on-surface-muted">
            Assign daily distribution beats to field salesmen for Morning Pull sync
          </p>
        </div>

        <form
          onSubmit={handleCreateBeat}
          className="bg-surface border border-outline-subtle rounded-md p-gutter-lg shadow-sm grid grid-cols-1 md:grid-cols-5 gap-gutter-md items-end"
        >
          <div className="flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">Beat Name *</label>
            <input
              required
              type="text"
              value={name}
              onChange={(e) => setName(e.target.value)}
              placeholder="e.g. Erode East Beat"
              className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
            />
          </div>
          <div className="flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">Route Code</label>
            <input
              type="text"
              value={code}
              onChange={(e) => setCode(e.target.value)}
              placeholder="ER-04"
              className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
            />
          </div>
          <div className="flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">Day</label>
            <select
              value={dayOfWeek}
              onChange={(e) => setDayOfWeek(e.target.value)}
              className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
            >
              {["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Daily"].map(
                (d) => (
                  <option key={d} value={d}>
                    {d}
                  </option>
                )
              )}
            </select>
          </div>
          <div className="flex flex-col gap-1">
            <label className="font-label text-label-sm text-on-surface-muted">
              Assigned Salesman
            </label>
            <select
              value={salesmanId}
              onChange={(e) => setSalesmanId(e.target.value)}
              className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
            >
              <option value="">-- Unassigned --</option>
              {staff
                .filter((s) => s.role === "salesman")
                .map((s) => (
                  <option key={s.id} value={s.id}>
                    {s.full_name}
                  </option>
                ))}
            </select>
          </div>
          <button
            type="submit"
            disabled={saving}
            className="bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-sm rounded font-label text-label-md"
          >
            {saving ? "Adding..." : "+ Add Beat"}
          </button>
        </form>

        <section className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden">
          <table className="w-full text-left border-collapse">
            <thead className="bg-surface-subtle border-b border-outline-subtle">
              <tr>
                <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                  Beat Name
                </th>
                <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                  Code
                </th>
                <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                  Day
                </th>
                <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                  Assigned Salesman
                </th>
              </tr>
            </thead>
            <tbody className="divide-y divide-outline-subtle">
              {beats.length === 0 ? (
                <tr>
                  <td colSpan={4} className="px-gutter-lg py-gutter-xl text-center text-body-sm">
                    {loading ? "Loading beats..." : "No beats created yet."}
                  </td>
                </tr>
              ) : (
                beats.map((b) => (
                  <tr key={b.id} className="hover:bg-surface-canvas">
                    <td className="px-gutter-lg py-gutter-md font-title text-title-sm text-on-surface">
                      {b.name}
                    </td>
                    <td className="px-gutter-lg py-gutter-md font-mono text-mono-sm">
                      {b.code || "—"}
                    </td>
                    <td className="px-gutter-lg py-gutter-md text-body-sm">
                      {b.day_of_week || "Daily"}
                    </td>
                    <td className="px-gutter-lg py-gutter-md text-body-sm text-on-surface-muted">
                      {b.salesman?.full_name || "Unassigned"}
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </section>

        {/* Registered Users & Field Salesmen */}
        <section className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden">
          <div className="px-gutter-lg py-gutter-md border-b border-outline-subtle flex items-center justify-between">
            <div>
              <h2 className="font-title text-title-md text-on-surface">
                Registered Users &amp; Field Salesmen
              </h2>
              <p className="font-body text-body-sm text-on-surface-subtle">
                Active Owner, Billing Desk, and Salesman accounts in Supabase
              </p>
            </div>
            <span className="font-label text-label-sm text-primary tabular-nums">
              {staff.length} active users
            </span>
          </div>
          <table className="w-full text-left border-collapse">
            <thead className="bg-surface-subtle border-b border-outline-subtle">
              <tr>
                <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                  Full Name
                </th>
                <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                  Role
                </th>
                <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                  Territory
                </th>
                <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                  Phone
                </th>
                <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                  Status
                </th>
              </tr>
            </thead>
            <tbody className="divide-y divide-outline-subtle">
              {staff.length === 0 ? (
                <tr>
                  <td colSpan={5} className="px-gutter-lg py-gutter-xl text-center text-body-sm">
                    {loading ? "Loading users..." : "No active users found."}
                  </td>
                </tr>
              ) : (
                staff.map((u) => (
                  <tr key={u.id} className="hover:bg-surface-canvas">
                    <td className="px-gutter-lg py-gutter-md font-title text-title-sm text-on-surface">
                      {u.full_name}
                    </td>
                    <td className="px-gutter-lg py-gutter-md">
                      <span
                        className={`inline-flex px-gutter-sm py-0.5 rounded-full font-label text-label-sm ${
                          u.role === "owner"
                            ? "bg-primary-container text-on-primary-container"
                            : u.role === "billing_clerk"
                              ? "bg-warning-container text-on-warning-container"
                              : "bg-success-container text-on-success-container"
                        }`}
                      >
                        {u.role}
                      </span>
                    </td>
                    <td className="px-gutter-lg py-gutter-md font-mono text-mono-sm">
                      {u.territory_code || "—"}
                    </td>
                    <td className="px-gutter-lg py-gutter-md text-body-sm tabular-nums">
                      {u.phone || "—"}
                    </td>
                    <td className="px-gutter-lg py-gutter-md">
                      <span className="inline-flex px-gutter-sm py-0.5 rounded-full bg-success-container text-on-success-container font-label text-label-sm">
                        {u.is_active ? "Active" : "Inactive"}
                      </span>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </section>
      </main>
    </AppLayout>
  );
}
