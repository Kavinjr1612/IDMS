"use client";

import React, { useEffect, useMemo, useState } from "react";
import { AppLayout } from "@/components/AppLayout";
import { PaymentVerifyModal } from "@/components/PaymentVerifyModal";
import { createClient } from "@/lib/supabase/client";
import { fetchRetailersData } from "@/services/idms";
import { formatDateIN, formatINRWhole } from "@/lib/format";
import type { Beat, PaymentHistoryRow, RetailerBalanceView } from "@/types/database";

export default function RetailersPage() {
  const supabase = useMemo(() => createClient(), []);
  const [loading, setLoading] = useState(true);
  const [retailers, setRetailers] = useState<RetailerBalanceView[]>([]);
  const [beats, setBeats] = useState<Beat[]>([]);
  const [collectedToday, setCollectedToday] = useState(0);
  const [upiToday, setUpiToday] = useState(0);
  const [cashToday, setCashToday] = useState(0);
  const [recentPayments, setRecentPayments] = useState<PaymentHistoryRow[]>([]);
  const [collectionFilter, setCollectionFilter] = useState<"all" | "pending" | "field" | "office">(
    "all"
  );
  const [verifyPayment, setVerifyPayment] = useState<PaymentHistoryRow | null>(null);

  const [globalSearch, setGlobalSearch] = useState("");
  const [shopSearch, setShopSearch] = useState("");
  const [beatFilter, setBeatFilter] = useState("all");
  const [statusFilter, setStatusFilter] = useState<"all" | "overdue">("all");

  // Modals & Ledger
  const [showAddShop, setShowAddShop] = useState(false);
  const [editingRetailerId, setEditingRetailerId] = useState<string | null>(null);
  const [payRetailer, setPayRetailer] = useState<RetailerBalanceView | null>(null);
  const [ledgerRetailer, setLedgerRetailer] = useState<RetailerBalanceView | null>(null);
  const [ledgerInvoices, setLedgerInvoices] = useState<
    Array<{ id: string; invoice_no: string; invoice_date: string; grand_total: number; paid_amount: number }>
  >([]);
  const [ledgerPayments, setLedgerPayments] = useState<PaymentHistoryRow[]>([]);
  const [submitting, setSubmitting] = useState(false);
  const [formMsg, setFormMsg] = useState<string | null>(null);

  // Add Shop Form
  const [sName, setSName] = useState("");
  const [sOwner, setSOwner] = useState("");
  const [sPhone, setSPhone] = useState("");
  const [sAddress, setSAddress] = useState("");
  const [sGstin, setSGstin] = useState("");
  const [sBeatId, setSBeatId] = useState("");
  const [sCreditLimit, setSCreditLimit] = useState(25000);
  const [sCreditDays, setSCreditDays] = useState(14);

  // Record Payment Form
  const [pAmount, setPAmount] = useState(0);
  const [pMode, setPMode] = useState<"Cash" | "UPI" | "Cheque" | "Bank Transfer">("UPI");
  const [pRef, setPRef] = useState("");

  async function loadAll() {
    setLoading(true);
    const data = await fetchRetailersData();
    setRetailers(data.retailers);
    setBeats(data.beats);
    setCollectedToday(data.collectedToday);
    setUpiToday(data.upiToday);
    setCashToday(data.cashToday);
    setRecentPayments(data.recentPayments);
    if (data.beats.length > 0 && !sBeatId) setSBeatId(data.beats[0].id);
    setLoading(false);
  }

  useEffect(() => {
    loadAll();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  function openCreateShopModal() {
    setFormMsg(null);
    setEditingRetailerId(null);
    setSName("");
    setSOwner("");
    setSPhone("");
    setSAddress("");
    setSGstin("");
    setSCreditLimit(25000);
    setSCreditDays(14);
    if (beats.length > 0 && !sBeatId) setSBeatId(beats[0].id);
    setShowAddShop(true);
  }

  function openEditShopModal(r: RetailerBalanceView) {
    setFormMsg(null);
    setEditingRetailerId(r.id);
    setSBeatId(r.beat_id);
    setSName(r.shop_name);
    setSOwner(r.owner_name || "");
    setSPhone(r.phone || "");
    setSAddress(r.address || "");
    setSGstin(r.gstin || "");
    setSCreditLimit(Number(r.credit_limit || 0));
    setSCreditDays(Number(r.credit_days || 14));
    setShowAddShop(true);
  }

  async function handleAddShop(e: React.FormEvent) {
    e.preventDefault();
    setSubmitting(true);
    setFormMsg(null);
    try {
      if (!sBeatId) throw new Error("Create or select a Beat first under Beats & Salesmen.");
      const payload = {
        beat_id: sBeatId,
        shop_name: sName.trim(),
        owner_name: sOwner.trim(),
        phone: sPhone.trim(),
        address: sAddress.trim(),
        gstin: sGstin.trim().toUpperCase(),
        credit_limit: sCreditLimit,
        credit_days: sCreditDays,
      };
      if (editingRetailerId) {
        const { error } = await supabase
          .from("retailers")
          .update({ ...payload, updated_at: new Date().toISOString() })
          .eq("id", editingRetailerId);
        if (error) throw error;
      } else {
        const { error } = await supabase.from("retailers").insert(payload);
        if (error) throw error;
      }
      setShowAddShop(false);
      setEditingRetailerId(null);
      setSName("");
      setSOwner("");
      setSPhone("");
      setSAddress("");
      setSGstin("");
      await loadAll();
    } catch (err) {
      setFormMsg(err instanceof Error ? err.message : "Failed to save shop");
    } finally {
      setSubmitting(false);
    }
  }

  async function handleRecordPayment(e: React.FormEvent) {
    e.preventDefault();
    if (!payRetailer) return;
    const maxDue = Number(payRetailer.current_balance || 0);
    if (!Number.isFinite(pAmount) || pAmount <= 0) {
      setFormMsg("Payment amount must be greater than ₹0.");
      return;
    }
    if (maxDue <= 0) {
      setFormMsg("This shop has no pending due balance.");
      return;
    }
    if (pAmount > maxDue) {
      setFormMsg(`Amount cannot exceed pending shop due of ${formatINRWhole(maxDue)}.`);
      return;
    }
    setSubmitting(true);
    setFormMsg(null);
    try {
      const { error } = await supabase.rpc("record_payment_with_allocations", {
        p_retailer_id: payRetailer.id,
        p_payment_mode: pMode,
        p_amount: pAmount,
        p_reference_no: pRef.trim(),
      });
      if (error) throw error;
      setPayRetailer(null);
      setPRef("");
      await loadAll();
    } catch (err) {
      setFormMsg(err instanceof Error ? err.message : "Payment failed");
    } finally {
      setSubmitting(false);
    }
  }

  async function openShopLedger(r: RetailerBalanceView) {
    setLedgerRetailer(r);
    const [invRes, payRes] = await Promise.all([
      supabase
        .from("invoices")
        .select("id, invoice_no, invoice_date, grand_total, paid_amount")
        .eq("retailer_id", r.id)
        .eq("status", "FINAL")
        .order("invoice_date", { ascending: false })
        .limit(25),
      supabase
        .from("payments")
        .select(
          `
          id, receipt_no, client_tx_id, retailer_id, collected_by, payment_date,
          payment_mode, amount, reference_no, notes, status, created_at,
          collector:profiles(full_name, role)
        `
        )
        .eq("retailer_id", r.id)
        .order("payment_date", { ascending: false })
        .order("created_at", { ascending: false })
        .limit(25),
    ]);
    setLedgerInvoices(
      (invRes.data as Array<{
        id: string;
        invoice_no: string;
        invoice_date: string;
        grand_total: number;
        paid_amount: number;
      }> | null) ?? []
    );
    setLedgerPayments((payRes.data as unknown as PaymentHistoryRow[] | null) ?? []);
  }

  const totalOutstanding = useMemo(
    () => retailers.reduce((s, r) => s + Number(r.current_balance || 0), 0),
    [retailers]
  );

  const overdueShops = useMemo(() => retailers.filter((r) => r.is_overdue), [retailers]);
  const overdueAmount = useMemo(
    () => overdueShops.reduce((s, r) => s + Number(r.current_balance || 0), 0),
    [overdueShops]
  );

  const filteredRetailers = useMemo(() => {
    const q = (shopSearch || globalSearch).trim().toLowerCase();
    return retailers.filter((r) => {
      if (beatFilter !== "all" && r.beat_name !== beatFilter) return false;
      if (statusFilter === "overdue" && !r.is_overdue) return false;
      if (
        q &&
        !r.shop_name.toLowerCase().includes(q) &&
        !r.owner_name.toLowerCase().includes(q) &&
        !r.gstin.toLowerCase().includes(q)
      ) {
        return false;
      }
      return true;
    });
  }, [retailers, beatFilter, statusFilter, shopSearch, globalSearch]);

  return (
    <AppLayout
      searchQuery={globalSearch}
      onSearchChange={setGlobalSearch}
      searchPlaceholder="Search Shop, GSTIN, or Owner..."
    >
      <main className="flex-1 p-gutter-xl max-w-[1440px] w-full mx-auto flex flex-col gap-gutter-lg">
        {/* Page Title */}
        <div>
          <h1 className="font-headline text-headline-lg text-on-surface">
            Retailers &amp; Credit Management
          </h1>
          <p className="font-body text-body-md text-on-surface-muted">
            Track market receivables, enforce beat-wise credit limits, and log daily collections
          </p>
        </div>

        {/* 1. Top Summary Strip: 3 KPI Cards */}
        <section
          aria-label="Credit summary metrics"
          className="grid grid-cols-1 md:grid-cols-3 gap-gutter-lg items-stretch"
        >
          <article className="h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-md">
            <header className="flex items-start justify-between gap-gutter-sm">
              <div>
                <h2 className="font-label text-label-md text-on-surface-muted">
                  Total Outstanding Market Credit
                </h2>
                <p className="font-headline text-headline-lg text-on-surface tabular-nums mt-gutter-xs">
                  {loading ? "—" : formatINRWhole(totalOutstanding)}
                </p>
              </div>
              <div className="w-10 h-10 rounded bg-primary-container text-on-primary-container flex items-center justify-center shrink-0">
                <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                  storefront
                </span>
              </div>
            </header>
            <span className="font-body text-body-sm text-on-surface-subtle">
              Across {retailers.length} active credit retailers
            </span>
          </article>

          <article className="h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-md">
            <header className="flex items-start justify-between gap-gutter-sm">
              <div>
                <h2 className="font-label text-label-md text-on-surface-muted">
                  Overdue Past Credit Days
                </h2>
                <p className="font-headline text-headline-lg text-danger tabular-nums mt-gutter-xs">
                  {loading ? "—" : formatINRWhole(overdueAmount)}
                </p>
              </div>
              <div className="w-10 h-10 rounded bg-danger-container text-on-danger-container flex items-center justify-center shrink-0">
                <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                  schedule
                </span>
              </div>
            </header>
            <div className="flex items-center gap-gutter-sm">
              <span className="inline-flex items-center px-gutter-sm py-0.5 rounded-full bg-danger-container text-on-danger-container">
                <span className="font-label text-label-sm">Action Needed</span>
              </span>
              <span className="font-body text-body-sm text-on-surface-subtle">
                {overdueShops.length} outlets past due
              </span>
            </div>
          </article>

          <article className="h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-md">
            <header className="flex items-start justify-between gap-gutter-sm">
              <div>
                <h2 className="font-label text-label-md text-on-surface-muted">
                  Collected Today
                </h2>
                <p className="font-headline text-headline-lg text-on-surface tabular-nums mt-gutter-xs">
                  {loading ? "—" : formatINRWhole(collectedToday)}
                </p>
              </div>
              <div className="w-10 h-10 rounded bg-success-container text-on-success-container flex items-center justify-center shrink-0">
                <span className="material-symbols-outlined text-[20px]" aria-hidden="true">
                  payments
                </span>
              </div>
            </header>
            <div className="flex items-center gap-gutter-sm">
              <span className="inline-flex items-center px-gutter-sm py-0.5 rounded-full bg-success-container text-on-success-container">
                <span className="font-label text-label-sm">Settled</span>
              </span>
              <span className="font-body text-body-sm text-on-surface-subtle tabular-nums">
                {formatINRWhole(upiToday)} UPI · {formatINRWhole(cashToday)} Cash
              </span>
            </div>
          </article>
        </section>

        {/* 2. Filter Bar */}
        <section
          aria-label="Retailer filters"
          className="bg-surface border border-outline-subtle rounded-md p-gutter-md shadow-sm flex flex-wrap items-center justify-between gap-gutter-md"
        >
          <div className="flex flex-wrap items-center gap-gutter-md flex-1 min-w-0">
            <div className="relative flex items-center w-full sm:w-64">
              <span
                className="material-symbols-outlined text-[18px] text-on-surface-subtle absolute left-3 pointer-events-none"
                aria-hidden="true"
              >
                search
              </span>
              <input
                type="search"
                value={shopSearch}
                onChange={(e) => setShopSearch(e.target.value)}
                aria-label="Search shop name"
                placeholder="Search shop name..."
                className="w-full pl-9 pr-gutter-md py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm font-body text-on-surface placeholder:text-on-surface-subtle focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
              />
            </div>

            <select
              aria-label="Filter by Beat or Route"
              value={beatFilter}
              onChange={(e) => setBeatFilter(e.target.value)}
              className="px-gutter-md py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm font-body text-on-surface focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
            >
              <option value="all">All Beats / Routes</option>
              {beats.map((b) => (
                <option key={b.id} value={b.name}>
                  {b.name}
                </option>
              ))}
            </select>

            <div
              role="group"
              aria-label="Overdue status filter"
              className="inline-flex items-center bg-surface-subtle p-gutter-xs rounded border border-outline-subtle"
            >
              {[
                { key: "all", label: "All" },
                { key: "overdue", label: "Overdue Only" },
              ].map((opt) => {
                const active = statusFilter === opt.key;
                return (
                  <button
                    key={opt.key}
                    type="button"
                    aria-pressed={active}
                    onClick={() => setStatusFilter(opt.key as "all" | "overdue")}
                    className={`px-gutter-md py-gutter-xs rounded-sm transition-colors duration-state-change ${
                      active
                        ? "bg-primary text-on-primary"
                        : "text-on-surface-muted hover:text-on-surface"
                    }`}
                  >
                    <span className="font-label text-label-sm">{opt.label}</span>
                  </button>
                );
              })}
            </div>
          </div>

          <button
            type="button"
            disabled={loading && beats.length === 0}
            onClick={openCreateShopModal}
            className="inline-flex items-center justify-center gap-gutter-xs bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-sm rounded transition-colors duration-state-change ease-state-change focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary shrink-0 disabled:opacity-60"
          >
            <span className="font-label text-label-md">+ Add Shop</span>
          </button>
        </section>

        {/* 3. Retailers & Credit Table */}
        <section
          aria-label="Retailer credit ledger"
          className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden"
        >
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th scope="col" className="px-gutter-md py-gutter-sm">
                    <span className="font-label text-label-sm text-on-surface-muted">
                      Shop Name &amp; Owner
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm">
                    <span className="font-label text-label-sm text-on-surface-muted">
                      Beat / Route
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm">
                    <span className="font-label text-label-sm text-on-surface-muted">Phone</span>
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm">
                    <span className="font-label text-label-sm text-on-surface-muted">GSTIN</span>
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm text-right">
                    <span className="font-label text-label-sm text-on-surface-muted">
                      Credit Limit
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm text-right">
                    <span className="font-label text-label-sm text-on-surface-muted">
                      Current Balance
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm">
                    <span className="font-label text-label-sm text-on-surface-muted">
                      Overdue Days
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-md py-gutter-sm text-right">
                    <span className="font-label text-label-sm text-on-surface-muted">Actions</span>
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {filteredRetailers.length === 0 ? (
                  <tr>
                    <td
                      colSpan={8}
                      className="px-gutter-md py-gutter-xl text-center font-body text-body-md text-on-surface-subtle"
                    >
                      {loading ? "Loading retailers..." : "No matching retailers found."}
                    </td>
                  </tr>
                ) : (
                  filteredRetailers.map((r) => {
                    const badgeClass = r.is_overdue
                      ? "bg-danger-container text-on-danger-container"
                      : r.overdue_days > 7
                        ? "bg-warning-container text-on-warning-container"
                        : "bg-success-container text-on-success-container";

                    return (
                      <tr
                        key={r.id}
                        className="hover:bg-surface-canvas transition-colors duration-state-change"
                      >
                        <td className="px-gutter-md py-gutter-md">
                          <div className="flex flex-col">
                            <span className="font-title text-title-sm text-on-surface">
                              {r.shop_name}
                            </span>
                            <span className="font-body text-body-sm text-on-surface-subtle">
                              {r.owner_name || "—"}
                            </span>
                          </div>
                        </td>
                        <td className="px-gutter-sm py-gutter-md">
                          <span className="font-body text-body-sm text-on-surface-muted">
                            {r.beat_name}
                          </span>
                        </td>
                        <td className="px-gutter-sm py-gutter-md">
                          <span className="font-body text-body-sm text-on-surface-muted tabular-nums">
                            {r.phone || "—"}
                          </span>
                        </td>
                        <td className="px-gutter-sm py-gutter-md">
                          <span className="font-mono text-mono-sm text-on-surface">
                            {r.gstin || "B2C"}
                          </span>
                        </td>
                        <td className="px-gutter-sm py-gutter-md text-right">
                          <span className="font-body text-body-sm text-on-surface-muted tabular-nums">
                            {formatINRWhole(r.credit_limit)}
                          </span>
                        </td>
                        <td className="px-gutter-sm py-gutter-md text-right">
                          <span
                            className={`font-title text-title-sm tabular-nums ${
                              r.is_over_limit ? "text-danger" : "text-on-surface"
                            }`}
                          >
                            {formatINRWhole(r.current_balance)}
                          </span>
                        </td>
                        <td className="px-gutter-sm py-gutter-md">
                          <span
                            className={`inline-flex items-center px-gutter-sm py-0.5 rounded-full tabular-nums ${badgeClass}`}
                          >
                            <span className="font-label text-label-sm">
                              {r.current_balance > 0 ? `${r.overdue_days} days` : "Clear"}
                            </span>
                          </span>
                        </td>
                        <td className="px-gutter-md py-gutter-md text-right">
                          <div className="inline-flex items-center gap-gutter-sm">
                            <button
                              type="button"
                              onClick={() => {
                                setFormMsg(null);
                                setPayRetailer(r);
                                setPAmount(Number(r.current_balance || 0));
                              }}
                              className="inline-flex items-center px-gutter-sm py-gutter-xs rounded bg-success text-on-primary hover:bg-success-container hover:text-on-success-container transition-colors duration-state-change"
                            >
                              <span className="font-label text-label-sm">Record Payment</span>
                            </button>
                            <button
                              type="button"
                              onClick={() => openEditShopModal(r)}
                              className="inline-flex items-center px-gutter-sm py-gutter-xs rounded border border-outline-subtle text-on-surface hover:bg-surface-subtle transition-colors duration-state-change"
                            >
                              <span className="font-label text-label-sm">Edit</span>
                            </button>
                            <button
                              type="button"
                              onClick={() => openShopLedger(r)}
                              className="inline-flex items-center px-gutter-sm py-gutter-xs rounded border border-outline-subtle text-on-surface hover:bg-surface-subtle transition-colors duration-state-change"
                            >
                              <span className="font-label text-label-sm">View Ledger</span>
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

        {/* 4. Field & Office Collections History */}
        <section
          aria-label="Collections History"
          className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden"
        >
          <div className="px-gutter-lg py-gutter-md border-b border-outline-subtle flex flex-wrap items-center justify-between gap-gutter-md">
            <div>
              <h2 className="font-title text-title-md text-on-surface">
                Collections &amp; Payment Receipts
              </h2>
              <p className="font-body text-body-sm text-on-surface-subtle">
                Every payment collected by field salesmen on Android or logged at the office desk
              </p>
            </div>
            <div className="inline-flex items-center bg-surface-subtle p-gutter-xs rounded border border-outline-subtle">
              {[
                { key: "all", label: "All Receipts" },
                {
                  key: "pending",
                  label: `Pending Verify (${recentPayments.filter((p) => p.status === "RECORDED").length})`,
                },
                { key: "field", label: "Field App Sync" },
                { key: "office", label: "Office Desk" },
              ].map((opt) => {
                const active = collectionFilter === opt.key;
                return (
                  <button
                    key={opt.key}
                    type="button"
                    onClick={() =>
                      setCollectionFilter(opt.key as "all" | "pending" | "field" | "office")
                    }
                    className={`px-gutter-md py-gutter-xs rounded-sm font-label text-label-sm transition-colors ${
                      active
                        ? "bg-primary text-on-primary"
                        : "text-on-surface-muted hover:text-on-surface"
                    }`}
                  >
                    {opt.label}
                  </button>
                );
              })}
            </div>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th scope="col" className="px-gutter-md py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Receipt #
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Date
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Shop &amp; Beat
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Collected By
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Mode &amp; Ref
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Verification
                  </th>
                  <th scope="col" className="px-gutter-sm py-gutter-sm text-right font-label text-label-sm text-on-surface-muted">
                    Amount (₹)
                  </th>
                  <th scope="col" className="px-gutter-md py-gutter-sm text-right font-label text-label-sm text-on-surface-muted">
                    Action
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {recentPayments
                  .filter((p) => {
                    if (collectionFilter === "pending" && p.status !== "RECORDED") return false;
                    if (collectionFilter === "field" && !p.client_tx_id) return false;
                    if (collectionFilter === "office" && p.client_tx_id) return false;
                    const q = (shopSearch || globalSearch).trim().toLowerCase();
                    if (!q) return true;
                    return (
                      p.receipt_no.toLowerCase().includes(q) ||
                      (p.retailer?.shop_name ?? "").toLowerCase().includes(q) ||
                      (p.collector?.full_name ?? "").toLowerCase().includes(q) ||
                      (p.reference_no ?? "").toLowerCase().includes(q)
                    );
                  })
                  .map((p) => {
                    const isField = Boolean(p.client_tx_id);
                    const statusBadge =
                      p.status === "VERIFIED"
                        ? "bg-success-container text-on-success-container"
                        : p.status === "BOUNCED"
                          ? "bg-danger-container text-on-danger-container"
                          : "bg-warning-container text-on-warning-container";
                    const statusText =
                      p.status === "VERIFIED"
                        ? "Verified"
                        : p.status === "BOUNCED"
                          ? "Rejected"
                          : "Pending Verify";
                    return (
                      <tr key={p.id} className="hover:bg-surface-canvas">
                        <td className="px-gutter-md py-gutter-md font-mono text-mono-sm text-primary">
                          {p.receipt_no}
                        </td>
                        <td className="px-gutter-sm py-gutter-md text-body-sm text-on-surface-muted whitespace-nowrap">
                          {formatDateIN(p.payment_date)}
                        </td>
                        <td className="px-gutter-sm py-gutter-md">
                          <div className="flex flex-col">
                            <span className="font-title text-title-sm text-on-surface">
                              {p.retailer?.shop_name || "Retailer"}
                            </span>
                            <span className="text-body-sm text-on-surface-subtle">
                              {p.retailer?.beat?.name || "—"}
                            </span>
                          </div>
                        </td>
                        <td className="px-gutter-sm py-gutter-md text-body-sm text-on-surface">
                          <div>{p.collector?.full_name || "Staff"}</div>
                          <span className="text-body-sm text-on-surface-subtle">
                            {isField ? "Field App" : "Office Desk"}
                          </span>
                        </td>
                        <td className="px-gutter-sm py-gutter-md text-body-sm text-on-surface-muted">
                          <span className="font-label text-label-sm text-on-surface">
                            {p.payment_mode}
                          </span>
                          {p.reference_no ? (
                            <span className="block font-mono text-mono-sm text-on-surface-subtle">
                              {p.reference_no}
                            </span>
                          ) : null}
                        </td>
                        <td className="px-gutter-sm py-gutter-md">
                          <span
                            className={`inline-flex px-gutter-sm py-0.5 rounded-full font-label text-label-sm ${statusBadge}`}
                          >
                            {statusText}
                          </span>
                        </td>
                        <td className="px-gutter-sm py-gutter-md text-right font-title text-title-sm text-success tabular-nums">
                          +{formatINRWhole(p.amount)}
                        </td>
                        <td className="px-gutter-md py-gutter-md text-right">
                          {p.status === "RECORDED" ? (
                            <button
                              type="button"
                              onClick={() => setVerifyPayment(p)}
                              className="px-gutter-sm py-gutter-xs rounded bg-success text-on-primary font-label text-label-sm"
                            >
                              Verify / Review
                            </button>
                          ) : (
                            <span className="text-body-sm text-on-surface-subtle">—</span>
                          )}
                        </td>
                      </tr>
                    );
                  })}
                {recentPayments.length === 0 && (
                  <tr>
                    <td
                      colSpan={8}
                      className="px-gutter-md py-gutter-xl text-center text-body-sm text-on-surface-subtle"
                    >
                      {loading ? "Loading collections..." : "No payment receipts recorded yet."}
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </section>
      </main>

      {/* Modal: Add Shop */}
      {showAddShop && (
        <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
          <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-md p-gutter-xl flex flex-col gap-gutter-md">
            <div className="flex items-center justify-between">
              <h2 className="font-headline text-headline-md text-on-surface">
                {editingRetailerId ? "Edit Retailer Shop" : "Add Retailer Shop"}
              </h2>
              <button
                type="button"
                onClick={() => setShowAddShop(false)}
                className="text-on-surface-subtle hover:text-on-surface"
              >
                <span className="material-symbols-outlined">close</span>
              </button>
            </div>
            {formMsg && (
              <div className="bg-danger-container text-on-danger-container px-gutter-md py-gutter-sm rounded text-body-sm">
                {formMsg}
              </div>
            )}
            <form onSubmit={handleAddShop} className="flex flex-col gap-gutter-md">
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">Beat / Route *</label>
                <select
                  required
                  value={sBeatId}
                  onChange={(e) => setSBeatId(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                >
                  <option value="">-- Select Beat --</option>
                  {beats.map((b) => (
                    <option key={b.id} value={b.id}>
                      {b.name}
                    </option>
                  ))}
                </select>
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">Shop Name *</label>
                <input
                  required
                  type="text"
                  value={sName}
                  onChange={(e) => setSName(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="grid grid-cols-2 gap-gutter-md">
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">Owner Name</label>
                  <input
                    type="text"
                    value={sOwner}
                    onChange={(e) => setSOwner(e.target.value)}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                </div>
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">Phone</label>
                  <input
                    type="text"
                    value={sPhone}
                    onChange={(e) => setSPhone(e.target.value)}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                </div>
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  GSTIN (Optional — leave blank for B2C)
                </label>
                <input
                  type="text"
                  maxLength={15}
                  value={sGstin}
                  onChange={(e) => setSGstin(e.target.value.toUpperCase())}
                  placeholder="27AABCS1429B1Z5"
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-mono-sm font-mono"
                />
              </div>
              <div className="grid grid-cols-2 gap-gutter-md">
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">
                    Credit Limit (₹)
                  </label>
                  <input
                    type="number"
                    min={0}
                    value={sCreditLimit}
                    onChange={(e) => setSCreditLimit(Number(e.target.value))}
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
                    value={sCreditDays}
                    onChange={(e) => setSCreditDays(Number(e.target.value))}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                </div>
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">Address</label>
                <input
                  type="text"
                  value={sAddress}
                  onChange={(e) => setSAddress(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex justify-end gap-gutter-sm pt-gutter-sm">
                <button
                  type="button"
                  onClick={() => setShowAddShop(false)}
                  className="px-gutter-md py-gutter-sm rounded border border-outline-subtle text-body-sm"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submitting}
                  className="px-gutter-lg py-gutter-sm rounded bg-primary text-on-primary font-label text-label-md"
                >
                  {submitting ? "Saving..." : "Save Shop"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal: Record Payment */}
      {payRetailer && (
        <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
          <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-md p-gutter-xl flex flex-col gap-gutter-md">
            <div className="flex items-center justify-between">
              <div>
                <h2 className="font-headline text-headline-md text-on-surface">Record Payment</h2>
                <p className="font-body text-body-sm text-on-surface-subtle">
                  {payRetailer.shop_name} · Due {formatINRWhole(payRetailer.current_balance)}
                </p>
              </div>
              <button
                type="button"
                onClick={() => setPayRetailer(null)}
                className="text-on-surface-subtle hover:text-on-surface"
              >
                <span className="material-symbols-outlined">close</span>
              </button>
            </div>
            {formMsg && (
              <div className="bg-danger-container text-on-danger-container px-gutter-md py-gutter-sm rounded text-body-sm">
                {formMsg}
              </div>
            )}
            <form onSubmit={handleRecordPayment} className="flex flex-col gap-gutter-md">
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Amount Received (₹) *
                </label>
                <input
                  required
                  min={1}
                  max={payRetailer.current_balance > 0 ? payRetailer.current_balance : undefined}
                  step="0.01"
                  type="number"
                  value={pAmount}
                  onChange={(e) => setPAmount(Number(e.target.value))}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-md font-mono"
                />
                {pAmount > Number(payRetailer.current_balance || 0) && (
                  <span className="text-body-sm text-danger">
                    Exceeds pending due of {formatINRWhole(payRetailer.current_balance)}.
                  </span>
                )}
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">Mode</label>
                <select
                  value={pMode}
                  onChange={(e) =>
                    setPMode(e.target.value as "Cash" | "UPI" | "Cheque" | "Bank Transfer")
                  }
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                >
                  <option value="UPI">UPI</option>
                  <option value="Cash">Cash</option>
                  <option value="Cheque">Cheque</option>
                  <option value="Bank Transfer">Bank Transfer</option>
                </select>
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Reference / UTR / Cheque No
                </label>
                <input
                  type="text"
                  value={pRef}
                  onChange={(e) => setPRef(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex justify-end gap-gutter-sm pt-gutter-sm">
                <button
                  type="button"
                  onClick={() => setPayRetailer(null)}
                  className="px-gutter-md py-gutter-sm rounded border border-outline-subtle text-body-sm"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={
                    submitting ||
                    !Number.isFinite(pAmount) ||
                    pAmount <= 0 ||
                    payRetailer.current_balance <= 0 ||
                    pAmount > Number(payRetailer.current_balance || 0)
                  }
                  className="px-gutter-lg py-gutter-sm rounded bg-success text-on-primary font-label text-label-md disabled:opacity-60"
                >
                  {submitting ? "Allocating..." : "Save & Auto-Allocate Bills"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal: Shop Unpaid Bills & Collections Ledger */}
      {ledgerRetailer && (
        <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
          <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-2xl p-gutter-xl flex flex-col gap-gutter-md">
            <div className="flex items-center justify-between">
              <div>
                <h2 className="font-headline text-headline-md text-on-surface">
                  {ledgerRetailer.shop_name} — Account Ledger
                </h2>
                <p className="font-body text-body-sm text-on-surface-subtle">
                  Outstanding: {formatINRWhole(ledgerRetailer.current_balance)}
                </p>
              </div>
              <button
                type="button"
                onClick={() => setLedgerRetailer(null)}
                className="text-on-surface-subtle hover:text-on-surface"
              >
                <span className="material-symbols-outlined">close</span>
              </button>
            </div>
            <div className="max-h-96 overflow-y-auto flex flex-col gap-gutter-md">
              <div>
                <h3 className="font-label text-label-sm text-on-surface-muted mb-1">
                  Invoices ({ledgerInvoices.length})
                </h3>
                <div className="border border-outline-subtle rounded">
                  <table className="w-full text-left border-collapse">
                    <thead className="bg-surface-subtle border-b border-outline-subtle">
                      <tr>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm">Invoice #</th>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm">Date</th>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                          Total
                        </th>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                          Balance
                        </th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-outline-subtle">
                      {ledgerInvoices.length === 0 ? (
                        <tr>
                          <td colSpan={4} className="px-gutter-md py-gutter-md text-center text-body-sm">
                            No finalized invoices yet.
                          </td>
                        </tr>
                      ) : (
                        ledgerInvoices.map((inv) => (
                          <tr key={inv.id}>
                            <td className="px-gutter-md py-gutter-sm font-mono text-mono-sm">
                              {inv.invoice_no}
                            </td>
                            <td className="px-gutter-md py-gutter-sm text-body-sm">
                              {formatDateIN(inv.invoice_date)}
                            </td>
                            <td className="px-gutter-md py-gutter-sm text-right text-body-sm tabular-nums">
                              {formatINRWhole(inv.grand_total)}
                            </td>
                            <td className="px-gutter-md py-gutter-sm text-right font-label text-label-sm tabular-nums">
                              {formatINRWhole(Math.max(0, inv.grand_total - inv.paid_amount))}
                            </td>
                          </tr>
                        ))
                      )}
                    </tbody>
                  </table>
                </div>
              </div>

              <div>
                <h3 className="font-label text-label-sm text-on-surface-muted mb-1">
                  Payment Receipts ({ledgerPayments.length})
                </h3>
                <div className="border border-outline-subtle rounded">
                  <table className="w-full text-left border-collapse">
                    <thead className="bg-surface-subtle border-b border-outline-subtle">
                      <tr>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm">Receipt #</th>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm">Date</th>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm">Collected By</th>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm">Mode / Ref</th>
                        <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                          Paid
                        </th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-outline-subtle">
                      {ledgerPayments.length === 0 ? (
                        <tr>
                          <td colSpan={5} className="px-gutter-md py-gutter-md text-center text-body-sm">
                            No payments collected yet.
                          </td>
                        </tr>
                      ) : (
                        ledgerPayments.map((pay) => (
                          <tr key={pay.id}>
                            <td className="px-gutter-md py-gutter-sm font-mono text-mono-sm text-primary">
                              {pay.receipt_no}
                            </td>
                            <td className="px-gutter-md py-gutter-sm text-body-sm">
                              {formatDateIN(pay.payment_date)}
                            </td>
                            <td className="px-gutter-md py-gutter-sm text-body-sm">
                              {pay.collector?.full_name || "Staff"}
                              {pay.client_tx_id ? " (App)" : ""}
                            </td>
                            <td className="px-gutter-md py-gutter-sm text-body-sm">
                              {pay.payment_mode}
                              {pay.reference_no ? ` · ${pay.reference_no}` : ""}
                            </td>
                            <td className="px-gutter-md py-gutter-sm text-right font-label text-label-sm text-success tabular-nums">
                              +{formatINRWhole(pay.amount)}
                            </td>
                          </tr>
                        ))
                      )}
                    </tbody>
                  </table>
                </div>
              </div>
            </div>
          </div>
        </div>
      )}
      <PaymentVerifyModal
        payment={verifyPayment}
        shopCurrentDue={
          verifyPayment
            ? Number(
                retailers.find((r) => r.id === verifyPayment.retailer_id)?.current_balance ?? 0
              )
            : 0
        }
        onClose={() => setVerifyPayment(null)}
        onCompleted={loadAll}
      />
    </AppLayout>
  );
}
