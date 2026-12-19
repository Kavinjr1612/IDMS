"use client";

import React, { useEffect, useMemo, useState } from "react";
import { AppLayout } from "@/components/AppLayout";
import { createClient } from "@/lib/supabase/client";
import type { Beat, Profile, UserRole } from "@/types/database";

interface BeatWithSalesman extends Beat {
  salesman?: { full_name: string } | null;
}

interface ManagedUser extends Profile {
  email: string;
  last_sign_in_at?: string | null;
}

interface RetailerLite {
  id: string;
  beat_id: string;
  shop_name: string;
  owner_name: string;
  phone: string;
  address: string;
  gstin: string;
  credit_limit: number;
  credit_days: number;
}

const BEAT_DAYS = [
  "Monday",
  "Tuesday",
  "Wednesday",
  "Thursday",
  "Friday",
  "Saturday",
  "Daily",
];

export default function BeatsPage() {
  const supabase = useMemo(() => createClient(), []);
  const [beats, setBeats] = useState<BeatWithSalesman[]>([]);
  const [staff, setStaff] = useState<ManagedUser[]>([]);
  const [retailers, setRetailers] = useState<RetailerLite[]>([]);
  const [extraLinks, setExtraLinks] = useState<Array<{ beat_id: string; retailer_id: string }>>([]);
  const [missingLinkTable, setMissingLinkTable] = useState(false);
  const [callerId, setCallerId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [bannerMsg, setBannerMsg] = useState<{ type: "ok" | "err"; text: string } | null>(null);

  // Create Beat form
  const [name, setName] = useState("");
  const [code, setCode] = useState("");
  const [dayOfWeek, setDayOfWeek] = useState("Monday");
  const [salesmanId, setSalesmanId] = useState("");
  const [savingBeat, setSavingBeat] = useState(false);

  // Edit Beat modal
  const [editBeat, setEditBeat] = useState<BeatWithSalesman | null>(null);
  const [eBeatName, setEBeatName] = useState("");
  const [eBeatCode, setEBeatCode] = useState("");
  const [eBeatDay, setEBeatDay] = useState("Monday");
  const [eBeatSalesman, setEBeatSalesman] = useState("");
  const [submittingModal, setSubmittingModal] = useState(false);
  const [modalError, setModalError] = useState<string | null>(null);

  // Delete Beat modal
  const [deleteBeat, setDeleteBeat] = useState<BeatWithSalesman | null>(null);
  const [reassignBeatId, setReassignBeatId] = useState("");

  // Manage Shops & Locations in Beat modal
  const [shopsBeat, setShopsBeat] = useState<BeatWithSalesman | null>(null);
  const [shopModalTab, setShopModalTab] = useState<"assigned" | "existing" | "new">("assigned");
  const [otherShopSearch, setOtherShopSearch] = useState("");
  const [nShopName, setNShopName] = useState("");
  const [nLocation, setNLocation] = useState("");
  const [nOwner, setNOwner] = useState("");
  const [nPhone, setNPhone] = useState("");
  const [nGstin, setNGstin] = useState("");
  const [nCreditLimit, setNCreditLimit] = useState(25000);
  const [nCreditDays, setNCreditDays] = useState(14);

  // User Create / Edit modal
  const [userModalMode, setUserModalMode] = useState<"create" | "edit" | null>(null);
  const [uId, setUId] = useState("");
  const [uFullName, setUFullName] = useState("");
  const [uEmail, setUEmail] = useState("");
  const [uPassword, setUPassword] = useState("");
  const [showUPassword, setShowUPassword] = useState(false);
  const [uRole, setURole] = useState<UserRole>("salesman");
  const [uTerritory, setUTerritory] = useState("FIELD");
  const [uPhone, setUPhone] = useState("");
  const [uActive, setUActive] = useState(true);

  async function loadAll() {
    setLoading(true);
    const [bRes, rRes, linkRes, usersRes] = await Promise.all([
      supabase
        .from("beats")
        .select("*, salesman:profiles(full_name)")
        .eq("is_active", true)
        .order("name"),
      supabase
        .from("retailers")
        .select("id, beat_id, shop_name, owner_name, phone, address, gstin, credit_limit, credit_days")
        .eq("is_active", true)
        .order("shop_name"),
      supabase.from("beat_retailers").select("beat_id, retailer_id"),
      fetch("/api/admin/users").then(async (res) => {
        const json = await res.json().catch(() => ({}));
        return { ok: res.ok, json };
      }),
    ]);

    setBeats((bRes.data as unknown as BeatWithSalesman[] | null) ?? []);
    setRetailers((rRes.data as RetailerLite[] | null) ?? []);
    if (linkRes.error) {
      setExtraLinks([]);
      setMissingLinkTable(true);
    } else {
      setExtraLinks((linkRes.data as Array<{ beat_id: string; retailer_id: string }> | null) ?? []);
      setMissingLinkTable(false);
    }

    if (usersRes.ok && Array.isArray(usersRes.json?.users)) {
      setStaff(usersRes.json.users as ManagedUser[]);
      setCallerId(usersRes.json.callerId ?? null);
    } else {
      const { data: profData } = await supabase
        .from("profiles")
        .select("*")
        .order("role")
        .order("full_name");
      setStaff(
        ((profData as Profile[] | null) ?? []).map((p) => ({
          ...p,
          email: "",
        }))
      );
    }
    setLoading(false);
  }

  useEffect(() => {
    loadAll();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const shopsByBeat = useMemo(() => {
    const map = new Map<string, RetailerLite[]>();
    for (const r of retailers) {
      const list = map.get(r.beat_id) ?? [];
      list.push(r);
      map.set(r.beat_id, list);
    }
    return map;
  }, [retailers]);

  const extraShopsByBeat = useMemo(() => {
    const rById = new Map(retailers.map((r) => [r.id, r]));
    const map = new Map<string, RetailerLite[]>();
    for (const link of extraLinks) {
      const shop = rById.get(link.retailer_id);
      if (!shop || shop.beat_id === link.beat_id) continue;
      const list = map.get(link.beat_id) ?? [];
      list.push(shop);
      map.set(link.beat_id, list);
    }
    return map;
  }, [retailers, extraLinks]);

  const beatNameById = useMemo(() => {
    const map = new Map<string, string>();
    for (const b of beats) map.set(b.id, b.name);
    return map;
  }, [beats]);

  async function handleCreateBeat(e: React.FormEvent) {
    e.preventDefault();
    if (!name.trim()) return;
    setSavingBeat(true);
    setBannerMsg(null);
    const { error } = await supabase.from("beats").insert({
      name: name.trim(),
      code: code.trim() || null,
      day_of_week: dayOfWeek,
      salesman_id: salesmanId || null,
    });
    setSavingBeat(false);
    if (error) {
      setBannerMsg({ type: "err", text: error.message });
      return;
    }
    setName("");
    setCode("");
    setBannerMsg({ type: "ok", text: "New beat added." });
    await loadAll();
  }

  function openEditBeatModal(b: BeatWithSalesman) {
    setModalError(null);
    setEditBeat(b);
    setEBeatName(b.name);
    setEBeatCode(b.code ?? "");
    setEBeatDay(b.day_of_week ?? "Monday");
    setEBeatSalesman(b.salesman_id ?? "");
  }

  async function handleSaveBeatEdit(e: React.FormEvent) {
    e.preventDefault();
    if (!editBeat || !eBeatName.trim()) return;
    setSubmittingModal(true);
    setModalError(null);
    const { error } = await supabase
      .from("beats")
      .update({
        name: eBeatName.trim(),
        code: eBeatCode.trim() || null,
        day_of_week: eBeatDay,
        salesman_id: eBeatSalesman || null,
        updated_at: new Date().toISOString(),
      })
      .eq("id", editBeat.id);
    setSubmittingModal(false);
    if (error) {
      setModalError(error.message);
      return;
    }
    setEditBeat(null);
    setBannerMsg({ type: "ok", text: `Updated beat "${eBeatName.trim()}".` });
    await loadAll();
  }

  function openDeleteBeatModal(b: BeatWithSalesman) {
    setModalError(null);
    setDeleteBeat(b);
    const otherBeat = beats.find((x) => x.id !== b.id);
    setReassignBeatId(otherBeat?.id ?? "");
  }

  async function handleConfirmDeleteBeat() {
    if (!deleteBeat) return;
    setSubmittingModal(true);
    setModalError(null);
    try {
      const attachedShops = shopsByBeat.get(deleteBeat.id) ?? [];
      if (attachedShops.length > 0) {
        if (!reassignBeatId) {
          throw new Error("Please select another Beat to move this beat's shops into first.");
        }
        const { error: moveErr } = await supabase
          .from("retailers")
          .update({ beat_id: reassignBeatId, updated_at: new Date().toISOString() })
          .eq("beat_id", deleteBeat.id);
        if (moveErr) throw moveErr;
      }

      const { error: delErr } = await supabase.from("beats").delete().eq("id", deleteBeat.id);
      if (delErr) {
        // If inactive/archived shops or historical FK prevents hard delete, archive the beat
        await supabase.from("beat_retailers").delete().eq("beat_id", deleteBeat.id);
        const { error: archErr } = await supabase
          .from("beats")
          .update({
            is_active: false,
            salesman_id: null,
            updated_at: new Date().toISOString(),
          })
          .eq("id", deleteBeat.id);
        if (archErr) throw archErr;
      }

      const deletedName = deleteBeat.name;
      setDeleteBeat(null);
      setBannerMsg({ type: "ok", text: `Removed beat "${deletedName}".` });
      await loadAll();
    } catch (err) {
      setModalError(err instanceof Error ? err.message : "Failed to delete beat.");
    } finally {
      setSubmittingModal(false);
    }
  }

  function openManageShopsModal(b: BeatWithSalesman) {
    setModalError(null);
    setShopsBeat(b);
    setShopModalTab("assigned");
    setOtherShopSearch("");
    setNShopName("");
    setNLocation("");
    setNOwner("");
    setNPhone("");
    setNGstin("");
    setNCreditLimit(25000);
    setNCreditDays(14);
  }

  async function handleMoveShopToBeat(retailerId: string, targetBeatId: string, shopName: string) {
    if (!targetBeatId) return;
    setSubmittingModal(true);
    setModalError(null);
    const { error } = await supabase
      .from("retailers")
      .update({ beat_id: targetBeatId, updated_at: new Date().toISOString() })
      .eq("id", retailerId);
    setSubmittingModal(false);
    if (error) {
      setModalError(error.message);
      return;
    }
    const targetName = beatNameById.get(targetBeatId) ?? "selected beat";
    setBannerMsg({ type: "ok", text: `Changed home beat of "${shopName}" to ${targetName}.` });
    await loadAll();
  }

  async function handleIncludeShopInBeat(beatId: string, retailerId: string, shopName: string) {
    setSubmittingModal(true);
    setModalError(null);
    const { error } = await supabase
      .from("beat_retailers")
      .upsert({ beat_id: beatId, retailer_id: retailerId }, { onConflict: "beat_id,retailer_id" });
    setSubmittingModal(false);
    if (error) {
      setModalError(
        missingLinkTable
          ? "Please run supabase/migrations/0004_beat_extra_shops.sql in Supabase SQL Editor first."
          : error.message
      );
      return;
    }
    const beatName = beatNameById.get(beatId) ?? "this beat";
    setBannerMsg({
      type: "ok",
      text: `Included "${shopName}" in ${beatName} without removing it from its original Beat.`,
    });
    await loadAll();
  }

  async function handleUnlinkShopFromBeat(beatId: string, retailerId: string, shopName: string) {
    setSubmittingModal(true);
    setModalError(null);
    const { error } = await supabase
      .from("beat_retailers")
      .delete()
      .eq("beat_id", beatId)
      .eq("retailer_id", retailerId);
    setSubmittingModal(false);
    if (error) {
      setModalError(error.message);
      return;
    }
    const beatName = beatNameById.get(beatId) ?? "this beat";
    setBannerMsg({
      type: "ok",
      text: `Removed extra route stop "${shopName}" from ${beatName} (kept in its home beat).`,
    });
    await loadAll();
  }

  async function handleCreateShopInBeat(e: React.FormEvent) {
    e.preventDefault();
    if (!shopsBeat || !nShopName.trim()) return;
    setSubmittingModal(true);
    setModalError(null);
    const { error } = await supabase.from("retailers").insert({
      beat_id: shopsBeat.id,
      shop_name: nShopName.trim(),
      address: nLocation.trim(),
      owner_name: nOwner.trim(),
      phone: nPhone.trim(),
      gstin: nGstin.trim().toUpperCase(),
      credit_limit: nCreditLimit,
      credit_days: nCreditDays,
    });
    setSubmittingModal(false);
    if (error) {
      setModalError(error.message);
      return;
    }
    setNShopName("");
    setNLocation("");
    setNOwner("");
    setNPhone("");
    setNGstin("");
    setShopModalTab("assigned");
    setBannerMsg({
      type: "ok",
      text: `Added shop to "${shopsBeat.name}". Field salesmen synced to this beat can now see it.`,
    });
    await loadAll();
  }

  function openCreateUserModal() {
    setModalError(null);
    setUserModalMode("create");
    setUId("");
    setUFullName("");
    setUEmail("");
    setUPassword("");
    setShowUPassword(false);
    setURole("salesman");
    setUTerritory("FIELD");
    setUPhone("");
    setUActive(true);
  }

  function openEditUserModal(u: ManagedUser) {
    setModalError(null);
    setUserModalMode("edit");
    setUId(u.id);
    setUFullName(u.full_name);
    setUEmail(u.email || "");
    setUPassword("");
    setShowUPassword(false);
    setURole(u.role);
    setUTerritory(u.territory_code ?? (u.role === "owner" ? "HQ" : "FIELD"));
    setUPhone(u.phone ?? "");
    setUActive(u.is_active);
  }

  async function handleSaveUser(e: React.FormEvent) {
    e.preventDefault();
    if (!userModalMode) return;
    setSubmittingModal(true);
    setModalError(null);
    try {
      const res = await fetch("/api/admin/users", {
        method: userModalMode === "create" ? "POST" : "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          id: uId || undefined,
          full_name: uFullName.trim(),
          email: uEmail.trim(),
          password: uPassword,
          role: uRole,
          territory_code: uTerritory.trim().toUpperCase(),
          phone: uPhone.trim(),
          is_active: uActive,
        }),
      });
      const data = (await res.json().catch(() => ({}))) as { error?: string };
      if (!res.ok) {
        throw new Error(data.error || "Failed to save user.");
      }
      setUserModalMode(null);
      setBannerMsg({
        type: "ok",
        text:
          userModalMode === "create"
            ? `Created account for ${uFullName.trim()}.`
            : `Updated user "${uFullName.trim()}".`,
      });
      await loadAll();
    } catch (err) {
      setModalError(err instanceof Error ? err.message : "Failed to save user.");
    } finally {
      setSubmittingModal(false);
    }
  }

  async function handleDeleteUser(u: ManagedUser) {
    if (
      !window.confirm(
        `Delete user "${u.full_name}" (${u.email || u.role})? If they already have orders or payments, use Edit -> Inactive instead.`
      )
    ) {
      return;
    }
    setBannerMsg(null);
    const res = await fetch("/api/admin/users", {
      method: "DELETE",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ id: u.id }),
    });
    const data = (await res.json().catch(() => ({}))) as { error?: string };
    if (!res.ok) {
      setBannerMsg({ type: "err", text: data.error || "Could not delete user." });
      return;
    }
    setBannerMsg({ type: "ok", text: `Deleted user "${u.full_name}".` });
    await loadAll();
  }

  const assignedShopsForModal = useMemo(() => {
    if (!shopsBeat) return [];
    const home = (shopsByBeat.get(shopsBeat.id) ?? []).map((shop) => ({ shop, isExtra: false }));
    const extra = (extraShopsByBeat.get(shopsBeat.id) ?? []).map((shop) => ({
      shop,
      isExtra: true,
    }));
    return [...home, ...extra];
  }, [shopsBeat, shopsByBeat, extraShopsByBeat]);

  const otherLocationShopsForModal = useMemo(() => {
    if (!shopsBeat) return [];
    const alreadyInBeat = new Set(assignedShopsForModal.map((entry) => entry.shop.id));
    const q = otherShopSearch.trim().toLowerCase();
    return retailers.filter((r) => {
      if (alreadyInBeat.has(r.id)) return false;
      if (!q) return true;
      const bName = (beatNameById.get(r.beat_id) ?? "").toLowerCase();
      return (
        r.shop_name.toLowerCase().includes(q) ||
        r.address.toLowerCase().includes(q) ||
        r.owner_name.toLowerCase().includes(q) ||
        bName.includes(q)
      );
    });
  }, [shopsBeat, assignedShopsForModal, retailers, otherShopSearch, beatNameById]);

  return (
    <AppLayout>
      <main className="flex-1 p-gutter-xl max-w-[1440px] w-full mx-auto flex flex-col gap-gutter-lg">
        <div>
          <h1 className="font-headline text-headline-lg text-on-surface">
            Beats, Shops &amp; User Accounts
          </h1>
          <p className="font-body text-body-md text-on-surface-muted">
            Manage daily routes, assign shops across locations, and edit Owner or Field Salesman logins
          </p>
        </div>

        {bannerMsg && (
          <div
            className={`px-gutter-lg py-gutter-sm rounded border text-body-sm flex items-center justify-between ${
              bannerMsg.type === "ok"
                ? "bg-success-container text-on-success-container border-success/30"
                : "bg-danger-container text-on-danger-container border-danger/30"
            }`}
          >
            <span>{bannerMsg.text}</span>
            <button
              type="button"
              onClick={() => setBannerMsg(null)}
              className="text-current opacity-80 hover:opacity-100"
            >
              <span className="material-symbols-outlined text-[18px]">close</span>
            </button>
          </div>
        )}

        {/* Create Beat Form */}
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
              {BEAT_DAYS.map((d) => (
                <option key={d} value={d}>
                  {d}
                </option>
              ))}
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
                .filter((s) => s.role === "salesman" && s.is_active)
                .map((s) => (
                  <option key={s.id} value={s.id}>
                    {s.full_name}
                  </option>
                ))}
            </select>
          </div>
          <button
            type="submit"
            disabled={savingBeat}
            className="bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-sm rounded font-label text-label-md"
          >
            {savingBeat ? "Adding..." : "+ Add Beat"}
          </button>
        </form>

        {/* Beats Table */}
        <section className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden">
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Beat Name
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Code
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Day
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Assigned Salesman
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Shops
                  </th>
                  <th className="px-gutter-lg py-gutter-md text-right font-label text-label-sm text-on-surface-muted">
                    Actions
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {beats.length === 0 ? (
                  <tr>
                    <td colSpan={6} className="px-gutter-lg py-gutter-xl text-center text-body-sm">
                      {loading ? "Loading beats..." : "No beats created yet."}
                    </td>
                  </tr>
                ) : (
                  beats.map((b) => {
                    const homeCount = (shopsByBeat.get(b.id) ?? []).length;
                    const extraCount = (extraShopsByBeat.get(b.id) ?? []).length;
                    return (
                      <tr key={b.id} className="hover:bg-surface-canvas">
                        <td className="px-gutter-lg py-gutter-md font-title text-title-sm text-on-surface">
                          {b.name}
                        </td>
                        <td className="px-gutter-md py-gutter-md font-mono text-mono-sm">
                          {b.code || "—"}
                        </td>
                        <td className="px-gutter-md py-gutter-md text-body-sm">
                          {b.day_of_week || "Daily"}
                        </td>
                        <td className="px-gutter-md py-gutter-md text-body-sm text-on-surface-muted">
                          {b.salesman?.full_name || "Unassigned"}
                        </td>
                        <td className="px-gutter-md py-gutter-md">
                          <span className="inline-flex px-gutter-sm py-0.5 rounded-full bg-surface-subtle text-on-surface font-label text-label-sm tabular-nums">
                            {homeCount} {homeCount === 1 ? "shop" : "shops"}
                            {extraCount > 0 ? ` + ${extraCount} extra` : ""}
                          </span>
                        </td>
                        <td className="px-gutter-lg py-gutter-md text-right">
                          <div className="inline-flex items-center gap-gutter-sm">
                            <button
                              type="button"
                              onClick={() => openManageShopsModal(b)}
                              className="px-gutter-sm py-gutter-xs rounded bg-primary-container text-on-primary-container hover:bg-primary hover:text-on-primary font-label text-label-sm transition-colors"
                            >
                              Shops / Locations
                            </button>
                            <button
                              type="button"
                              onClick={() => openEditBeatModal(b)}
                              className="px-gutter-sm py-gutter-xs rounded border border-outline-subtle text-on-surface hover:bg-surface-subtle font-label text-label-sm transition-colors"
                            >
                              Edit
                            </button>
                            <button
                              type="button"
                              onClick={() => openDeleteBeatModal(b)}
                              className="px-gutter-sm py-gutter-xs rounded border border-danger/30 text-danger hover:bg-danger-container font-label text-label-sm transition-colors"
                            >
                              Delete
                            </button>
                          </div>
                        </td>
                      </tr>
                    );
                  })
                )}
              </tbody>
            </table>
          </div>
        </section>

        {/* Registered Users & Field Salesmen */}
        <section className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden">
          <div className="px-gutter-lg py-gutter-md border-b border-outline-subtle flex flex-wrap items-center justify-between gap-gutter-md">
            <div>
              <h2 className="font-title text-title-md text-on-surface">
                Registered Users &amp; Field Salesmen
              </h2>
              <p className="font-body text-body-sm text-on-surface-subtle">
                Create or update Owner and Field Salesman accounts (name, email, password, territory, status)
              </p>
            </div>
            <div className="flex items-center gap-gutter-md">
              <span className="font-label text-label-sm text-primary tabular-nums">
                {staff.length} accounts
              </span>
              <button
                type="button"
                onClick={openCreateUserModal}
                className="bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-xs rounded font-label text-label-sm"
              >
                + Add User
              </button>
            </div>
          </div>
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Full Name
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Email ID
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Role
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Territory
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Phone
                  </th>
                  <th className="px-gutter-md py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Status
                  </th>
                  <th className="px-gutter-lg py-gutter-md text-right font-label text-label-sm text-on-surface-muted">
                    Actions
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {staff.length === 0 ? (
                  <tr>
                    <td colSpan={7} className="px-gutter-lg py-gutter-xl text-center text-body-sm">
                      {loading ? "Loading users..." : "No users found."}
                    </td>
                  </tr>
                ) : (
                  staff.map((u) => {
                    const isSelf = callerId === u.id;
                    return (
                      <tr key={u.id} className="hover:bg-surface-canvas">
                        <td className="px-gutter-lg py-gutter-md font-title text-title-sm text-on-surface">
                          {u.full_name}
                          {isSelf ? (
                            <span className="ml-2 text-body-sm text-primary font-normal">(You)</span>
                          ) : null}
                        </td>
                        <td className="px-gutter-md py-gutter-md font-mono text-mono-sm text-on-surface-muted">
                          {u.email || "—"}
                        </td>
                        <td className="px-gutter-md py-gutter-md">
                          <span
                            className={`inline-flex px-gutter-sm py-0.5 rounded-full font-label text-label-sm ${
                              u.role === "owner"
                                ? "bg-primary-container text-on-primary-container"
                                : "bg-success-container text-on-success-container"
                            }`}
                          >
                            {u.role}
                          </span>
                        </td>
                        <td className="px-gutter-md py-gutter-md font-mono text-mono-sm">
                          {u.territory_code || "—"}
                        </td>
                        <td className="px-gutter-md py-gutter-md text-body-sm tabular-nums">
                          {u.phone || "—"}
                        </td>
                        <td className="px-gutter-md py-gutter-md">
                          <span
                            className={`inline-flex px-gutter-sm py-0.5 rounded-full font-label text-label-sm ${
                              u.is_active
                                ? "bg-success-container text-on-success-container"
                                : "bg-danger-container text-on-danger-container"
                            }`}
                          >
                            {u.is_active ? "Active" : "Inactive"}
                          </span>
                        </td>
                        <td className="px-gutter-lg py-gutter-md text-right">
                          <div className="inline-flex items-center gap-gutter-sm">
                            <button
                              type="button"
                              onClick={() => openEditUserModal(u)}
                              className="px-gutter-sm py-gutter-xs rounded border border-outline-subtle text-on-surface hover:bg-surface-subtle font-label text-label-sm transition-colors"
                            >
                              Edit
                            </button>
                            {!isSelf && (
                              <button
                                type="button"
                                onClick={() => handleDeleteUser(u)}
                                className="px-gutter-sm py-gutter-xs rounded border border-danger/30 text-danger hover:bg-danger-container font-label text-label-sm transition-colors"
                              >
                                Delete
                              </button>
                            )}
                          </div>
                        </td>
                      </tr>
                    );
                  })
                )}
              </tbody>
            </table>
          </div>
        </section>
      </main>

      {/* Modal: Edit Beat */}
      {editBeat && (
        <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
          <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-md p-gutter-xl flex flex-col gap-gutter-md">
            <div className="flex items-center justify-between">
              <h2 className="font-headline text-headline-md text-on-surface">Edit Beat</h2>
              <button
                type="button"
                onClick={() => setEditBeat(null)}
                className="text-on-surface-subtle hover:text-on-surface"
              >
                <span className="material-symbols-outlined">close</span>
              </button>
            </div>
            {modalError && (
              <div className="bg-danger-container text-on-danger-container px-gutter-md py-gutter-sm rounded text-body-sm">
                {modalError}
              </div>
            )}
            <form onSubmit={handleSaveBeatEdit} className="flex flex-col gap-gutter-md">
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">Beat Name *</label>
                <input
                  required
                  type="text"
                  value={eBeatName}
                  onChange={(e) => setEBeatName(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="grid grid-cols-2 gap-gutter-md">
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">Route Code</label>
                  <input
                    type="text"
                    value={eBeatCode}
                    onChange={(e) => setEBeatCode(e.target.value)}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                </div>
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">Day</label>
                  <select
                    value={eBeatDay}
                    onChange={(e) => setEBeatDay(e.target.value)}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  >
                    {BEAT_DAYS.map((d) => (
                      <option key={d} value={d}>
                        {d}
                      </option>
                    ))}
                  </select>
                </div>
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Assigned Salesman
                </label>
                <select
                  value={eBeatSalesman}
                  onChange={(e) => setEBeatSalesman(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                >
                  <option value="">-- Unassigned --</option>
                  {staff
                    .filter((s) => s.role === "salesman" && s.is_active)
                    .map((s) => (
                      <option key={s.id} value={s.id}>
                        {s.full_name}
                      </option>
                    ))}
                </select>
              </div>
              <div className="flex justify-end gap-gutter-sm pt-gutter-sm">
                <button
                  type="button"
                  onClick={() => setEditBeat(null)}
                  className="px-gutter-md py-gutter-sm rounded border border-outline-subtle text-body-sm"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingModal}
                  className="px-gutter-lg py-gutter-sm rounded bg-primary text-on-primary font-label text-label-md"
                >
                  {submittingModal ? "Saving..." : "Save Changes"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal: Delete Beat */}
      {deleteBeat && (
        <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
          <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-md p-gutter-xl flex flex-col gap-gutter-md">
            <div className="flex items-center justify-between">
              <h2 className="font-headline text-headline-md text-on-surface">
                Delete Beat — {deleteBeat.name}
              </h2>
              <button
                type="button"
                onClick={() => setDeleteBeat(null)}
                className="text-on-surface-subtle hover:text-on-surface"
              >
                <span className="material-symbols-outlined">close</span>
              </button>
            </div>
            {modalError && (
              <div className="bg-danger-container text-on-danger-container px-gutter-md py-gutter-sm rounded text-body-sm">
                {modalError}
              </div>
            )}
            {(shopsByBeat.get(deleteBeat.id) ?? []).length > 0 ? (
              <div className="flex flex-col gap-gutter-sm">
                <p className="text-body-sm text-on-surface">
                  This beat currently has{" "}
                  <strong>{(shopsByBeat.get(deleteBeat.id) ?? []).length} shops</strong> assigned.
                  Choose another beat to move those shops into before removing{" "}
                  <strong>{deleteBeat.name}</strong>:
                </p>
                <select
                  value={reassignBeatId}
                  onChange={(e) => setReassignBeatId(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                >
                  <option value="">-- Select target beat --</option>
                  {beats
                    .filter((b) => b.id !== deleteBeat.id)
                    .map((b) => (
                      <option key={b.id} value={b.id}>
                        {b.name}
                      </option>
                    ))}
                </select>
              </div>
            ) : (
              <p className="text-body-sm text-on-surface-muted">
                Are you sure you want to remove <strong>{deleteBeat.name}</strong>? No active shops
                are currently assigned to this beat.
              </p>
            )}
            <div className="flex justify-end gap-gutter-sm pt-gutter-sm">
              <button
                type="button"
                onClick={() => setDeleteBeat(null)}
                className="px-gutter-md py-gutter-sm rounded border border-outline-subtle text-body-sm"
              >
                Cancel
              </button>
              <button
                type="button"
                disabled={submittingModal}
                onClick={handleConfirmDeleteBeat}
                className="px-gutter-lg py-gutter-sm rounded bg-danger text-on-primary font-label text-label-md"
              >
                {submittingModal ? "Removing..." : "Confirm Delete"}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Modal: Manage Shops & Different Locations in Beat */}
      {shopsBeat && (
        <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
          <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-3xl p-gutter-xl flex flex-col gap-gutter-md max-h-[90vh]">
            <div className="flex items-center justify-between">
              <div>
                <h2 className="font-headline text-headline-md text-on-surface">
                  Shops &amp; Locations — {shopsBeat.name}
                </h2>
                <p className="font-body text-body-sm text-on-surface-subtle">
                  Assign shops from other locations or add new shops directly into this beat
                </p>
              </div>
              <button
                type="button"
                onClick={() => setShopsBeat(null)}
                className="text-on-surface-subtle hover:text-on-surface"
              >
                <span className="material-symbols-outlined">close</span>
              </button>
            </div>

            <div className="inline-flex items-center bg-surface-subtle p-gutter-xs rounded border border-outline-subtle self-start">
              {[
                {
                  key: "assigned",
                  label: `Shops on This Route (${assignedShopsForModal.length})`,
                },
                {
                  key: "existing",
                  label: `Include from Other Locations (${otherLocationShopsForModal.length})`,
                },
                { key: "new", label: "+ New Shop (Any Location)" },
              ].map((t) => (
                <button
                  key={t.key}
                  type="button"
                  onClick={() => {
                    setModalError(null);
                    setShopModalTab(t.key as "assigned" | "existing" | "new");
                  }}
                  className={`px-gutter-md py-gutter-xs rounded-sm font-label text-label-sm transition-colors ${
                    shopModalTab === t.key
                      ? "bg-primary text-on-primary"
                      : "text-on-surface-muted hover:text-on-surface"
                  }`}
                >
                  {t.label}
                </button>
              ))}
            </div>

            {missingLinkTable && (
              <div className="bg-warning-container text-on-warning-container px-gutter-md py-gutter-sm rounded text-body-sm">
                Cross-beat route linking requires running{" "}
                <code className="font-mono">supabase/migrations/0004_beat_extra_shops.sql</code>{" "}
                once in the Supabase SQL Editor.
              </div>
            )}

            {modalError && (
              <div className="bg-danger-container text-on-danger-container px-gutter-md py-gutter-sm rounded text-body-sm">
                {modalError}
              </div>
            )}

            <div className="overflow-y-auto flex-1 pr-1">
              {shopModalTab === "assigned" && (
                <table className="w-full text-left border-collapse border border-outline-subtle rounded">
                  <thead className="bg-surface-subtle border-b border-outline-subtle">
                    <tr>
                      <th className="px-gutter-md py-gutter-sm font-label text-label-sm">Shop</th>
                      <th className="px-gutter-md py-gutter-sm font-label text-label-sm">
                        Location &amp; Beat Type
                      </th>
                      <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                        Action
                      </th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-outline-subtle">
                    {assignedShopsForModal.length === 0 ? (
                      <tr>
                        <td colSpan={3} className="px-gutter-md py-gutter-lg text-center text-body-sm">
                          No shops on {shopsBeat.name} yet. Include shops from other locations or
                          create a new shop.
                        </td>
                      </tr>
                    ) : (
                      assignedShopsForModal.map(({ shop: r, isExtra }) => (
                        <tr key={r.id}>
                          <td className="px-gutter-md py-gutter-sm">
                            <div className="font-title text-title-sm text-on-surface">
                              {r.shop_name}
                            </div>
                            <div className="text-body-sm text-on-surface-subtle">
                              {r.owner_name || "—"} {r.phone ? `· ${r.phone}` : ""}
                            </div>
                          </td>
                          <td className="px-gutter-md py-gutter-sm text-body-sm">
                            <div className="text-on-surface">{r.address || "No address"}</div>
                            <div className="mt-1">
                              {isExtra ? (
                                <span className="inline-flex px-2 py-0.5 rounded-full bg-primary-container text-on-primary-container font-label text-label-sm">
                                  Extra Stop · Home: {beatNameById.get(r.beat_id) || "Other Beat"}
                                </span>
                              ) : (
                                <span className="inline-flex px-2 py-0.5 rounded-full bg-success-container text-on-success-container font-label text-label-sm">
                                  Home Beat
                                </span>
                              )}
                            </div>
                          </td>
                          <td className="px-gutter-md py-gutter-sm text-right">
                            {isExtra ? (
                              <button
                                type="button"
                                disabled={submittingModal}
                                onClick={() =>
                                  handleUnlinkShopFromBeat(shopsBeat.id, r.id, r.shop_name)
                                }
                                className="px-gutter-sm py-gutter-xs rounded border border-danger/30 text-danger hover:bg-danger-container font-label text-label-sm"
                              >
                                Remove Extra Stop
                              </button>
                            ) : (
                              <select
                                aria-label="Change home beat"
                                disabled={submittingModal}
                                value={r.beat_id}
                                onChange={(e) =>
                                  handleMoveShopToBeat(r.id, e.target.value, r.shop_name)
                                }
                                className="px-gutter-sm py-1 bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                              >
                                {beats.map((b) => (
                                  <option key={b.id} value={b.id}>
                                    Home: {b.name}
                                  </option>
                                ))}
                              </select>
                            )}
                          </td>
                        </tr>
                      ))
                    )}
                  </tbody>
                </table>
              )}

              {shopModalTab === "existing" && (
                <div className="flex flex-col gap-gutter-sm">
                  <p className="text-body-sm text-on-surface-muted bg-surface-canvas border border-outline-subtle rounded px-gutter-md py-gutter-xs">
                    Including a shop keeps it in its original home Beat and{" "}
                    <strong>also</strong> makes its location visible to salesmen on{" "}
                    <strong>{shopsBeat.name}</strong>.
                  </p>
                  <input
                    type="search"
                    value={otherShopSearch}
                    onChange={(e) => setOtherShopSearch(e.target.value)}
                    placeholder="Search shop name, area, location, or home beat..."
                    className="w-full px-gutter-md py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                  <table className="w-full text-left border-collapse border border-outline-subtle rounded">
                    <thead className="bg-surface-subtle border-b border-outline-subtle">
                      <tr>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm">Shop</th>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm">
                          Location / Home Beat
                        </th>
                        <th className="px-gutter-md py-gutter-sm text-right font-label text-label-sm">
                          Include on Route
                        </th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-outline-subtle">
                      {otherLocationShopsForModal.length === 0 ? (
                        <tr>
                          <td
                            colSpan={3}
                            className="px-gutter-md py-gutter-lg text-center text-body-sm"
                          >
                            All other shops are already included on {shopsBeat.name}, or none match
                            your search.
                          </td>
                        </tr>
                      ) : (
                        otherLocationShopsForModal.map((r) => (
                          <tr key={r.id}>
                            <td className="px-gutter-md py-gutter-sm">
                              <div className="font-title text-title-sm text-on-surface">
                                {r.shop_name}
                              </div>
                              <div className="text-body-sm text-on-surface-subtle">
                                {r.owner_name || "—"}
                              </div>
                            </td>
                            <td className="px-gutter-md py-gutter-sm text-body-sm">
                              <div className="text-on-surface">{r.address || "No address"}</div>
                              <div className="text-on-surface-subtle">
                                Home Beat: {beatNameById.get(r.beat_id) || "Other Beat"}
                              </div>
                            </td>
                            <td className="px-gutter-md py-gutter-sm text-right">
                              <button
                                type="button"
                                disabled={submittingModal || missingLinkTable}
                                onClick={() =>
                                  handleIncludeShopInBeat(shopsBeat.id, r.id, r.shop_name)
                                }
                                className="px-gutter-sm py-gutter-xs rounded bg-primary text-on-primary font-label text-label-sm disabled:opacity-50"
                              >
                                + Include on {shopsBeat.name}
                              </button>
                            </td>
                          </tr>
                        ))
                      )}
                    </tbody>
                  </table>
                </div>
              )}

              {shopModalTab === "new" && (
                <form onSubmit={handleCreateShopInBeat} className="flex flex-col gap-gutter-md">
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-gutter-md">
                    <div className="flex flex-col gap-1">
                      <label className="font-label text-label-sm text-on-surface-muted">
                        Shop Name *
                      </label>
                      <input
                        required
                        type="text"
                        value={nShopName}
                        onChange={(e) => setNShopName(e.target.value)}
                        placeholder="e.g. Sri Murugan Stores"
                        className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                      />
                    </div>
                    <div className="flex flex-col gap-1">
                      <label className="font-label text-label-sm text-on-surface-muted">
                        Location / Area / Address *
                      </label>
                      <input
                        required
                        type="text"
                        value={nLocation}
                        onChange={(e) => setNLocation(e.target.value)}
                        placeholder="e.g. Perundurai Main Road, Sector 2"
                        className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                      />
                    </div>
                  </div>
                  <div className="grid grid-cols-1 sm:grid-cols-3 gap-gutter-md">
                    <div className="flex flex-col gap-1">
                      <label className="font-label text-label-sm text-on-surface-muted">
                        Owner Name
                      </label>
                      <input
                        type="text"
                        value={nOwner}
                        onChange={(e) => setNOwner(e.target.value)}
                        className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                      />
                    </div>
                    <div className="flex flex-col gap-1">
                      <label className="font-label text-label-sm text-on-surface-muted">Phone</label>
                      <input
                        type="text"
                        value={nPhone}
                        onChange={(e) => setNPhone(e.target.value)}
                        className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                      />
                    </div>
                    <div className="flex flex-col gap-1">
                      <label className="font-label text-label-sm text-on-surface-muted">
                        GSTIN (Optional)
                      </label>
                      <input
                        type="text"
                        maxLength={15}
                        value={nGstin}
                        onChange={(e) => setNGstin(e.target.value.toUpperCase())}
                        placeholder="B2C if blank"
                        className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded font-mono text-mono-sm"
                      />
                    </div>
                  </div>
                  <div className="grid grid-cols-2 gap-gutter-md">
                    <div className="flex flex-col gap-1">
                      <label className="font-label text-label-sm text-on-surface-muted">
                        Credit Limit (₹)
                      </label>
                      <input
                        type="number"
                        min={0}
                        value={nCreditLimit}
                        onChange={(e) => setNCreditLimit(Number(e.target.value))}
                        className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                      />
                    </div>
                    <div className="flex flex-col gap-1">
                      <label className="font-label text-label-sm text-on-surface-muted">
                        Credit Days
                      </label>
                      <input
                        type="number"
                        min={0}
                        value={nCreditDays}
                        onChange={(e) => setNCreditDays(Number(e.target.value))}
                        className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                      />
                    </div>
                  </div>
                  <div className="flex justify-end gap-gutter-sm pt-gutter-sm">
                    <button
                      type="submit"
                      disabled={submittingModal}
                      className="px-gutter-lg py-gutter-sm rounded bg-primary text-on-primary font-label text-label-md"
                    >
                      {submittingModal ? "Saving..." : `Add Shop to ${shopsBeat.name}`}
                    </button>
                  </div>
                </form>
              )}
            </div>
          </div>
        </div>
      )}

      {/* Modal: Create or Edit User */}
      {userModalMode && (
        <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
          <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-md p-gutter-xl flex flex-col gap-gutter-md">
            <div className="flex items-center justify-between">
              <h2 className="font-headline text-headline-md text-on-surface">
                {userModalMode === "create" ? "Add New User" : "Edit User Account"}
              </h2>
              <button
                type="button"
                onClick={() => setUserModalMode(null)}
                className="text-on-surface-subtle hover:text-on-surface"
              >
                <span className="material-symbols-outlined">close</span>
              </button>
            </div>
            {modalError && (
              <div className="bg-danger-container text-on-danger-container px-gutter-md py-gutter-sm rounded text-body-sm">
                {modalError}
              </div>
            )}
            <form onSubmit={handleSaveUser} className="flex flex-col gap-gutter-md">
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">Full Name *</label>
                <input
                  required
                  type="text"
                  value={uFullName}
                  onChange={(e) => setUFullName(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">Email ID *</label>
                <input
                  required
                  type="email"
                  value={uEmail}
                  onChange={(e) => setUEmail(e.target.value)}
                  placeholder="salesman@company.in"
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  {userModalMode === "create"
                    ? "Password *"
                    : "New Password (leave blank to keep current)"}
                </label>
                <div className="relative flex items-center">
                  <input
                    required={userModalMode === "create"}
                    minLength={6}
                    type={showUPassword ? "text" : "password"}
                    value={uPassword}
                    onChange={(e) => setUPassword(e.target.value)}
                    placeholder={
                      userModalMode === "create" ? "Minimum 6 characters" : "Enter new password..."
                    }
                    className="w-full pr-10 px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                  <button
                    type="button"
                    onClick={() => setShowUPassword((v) => !v)}
                    aria-label={showUPassword ? "Hide password" : "Show password"}
                    className="absolute right-2.5 text-on-surface-subtle hover:text-on-surface"
                  >
                    <span className="material-symbols-outlined text-[18px]">
                      {showUPassword ? "visibility_off" : "visibility"}
                    </span>
                  </button>
                </div>
              </div>
              <div className="grid grid-cols-2 gap-gutter-md">
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">Role</label>
                  <select
                    value={uRole}
                    onChange={(e) => setURole(e.target.value as UserRole)}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  >
                    <option value="salesman">Salesman (Mobile App)</option>
                    <option value="owner">Owner (Full Admin)</option>
                  </select>
                </div>
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">
                    Territory Code
                  </label>
                  <input
                    type="text"
                    value={uTerritory}
                    onChange={(e) => setUTerritory(e.target.value.toUpperCase())}
                    placeholder="FIELD"
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded font-mono text-mono-sm"
                  />
                </div>
              </div>
              <div className="grid grid-cols-2 gap-gutter-md items-end">
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">Phone</label>
                  <input
                    type="text"
                    value={uPhone}
                    onChange={(e) => setUPhone(e.target.value)}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                </div>
                {userModalMode === "edit" && (
                  <label className="inline-flex items-center gap-2 pb-1.5 cursor-pointer">
                    <input
                      type="checkbox"
                      checked={uActive}
                      onChange={(e) => setUActive(e.target.checked)}
                      className="rounded border-outline-subtle"
                    />
                    <span className="font-label text-label-sm text-on-surface">
                      Account Active
                    </span>
                  </label>
                )}
              </div>
              <div className="flex justify-end gap-gutter-sm pt-gutter-sm">
                <button
                  type="button"
                  onClick={() => setUserModalMode(null)}
                  className="px-gutter-md py-gutter-sm rounded border border-outline-subtle text-body-sm"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submittingModal}
                  className="px-gutter-lg py-gutter-sm rounded bg-primary text-on-primary font-label text-label-md"
                >
                  {submittingModal
                    ? "Saving..."
                    : userModalMode === "create"
                      ? "Create User"
                      : "Save User"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </AppLayout>
  );
}
