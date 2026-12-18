"use client";

import React, { useEffect, useMemo, useState } from "react";
import { AppLayout } from "@/components/AppLayout";
import { createClient } from "@/lib/supabase/client";
import { fetchBatchLedger, fetchInventoryData } from "@/services/idms";
import { formatDateIN, formatINR, formatUomQty } from "@/lib/format";
import type { Brand, InventoryBatchView, Product, StockLedgerEntry } from "@/types/database";

export default function InventoryPage() {
  const supabase = useMemo(() => createClient(), []);
  const [loading, setLoading] = useState(true);
  const [brands, setBrands] = useState<Brand[]>([]);
  const [products, setProducts] = useState<Product[]>([]);
  const [batches, setBatches] = useState<InventoryBatchView[]>([]);
  const [isOwner, setIsOwner] = useState(false);

  const [globalSearch, setGlobalSearch] = useState("");
  const [tableSearch, setTableSearch] = useState("");
  const [brandFilter, setBrandFilter] = useState("all");
  const [statusFilter, setStatusFilter] = useState<"all" | "low" | "expiring">("all");

  // Slide-over Stock Ledger Drawer
  const [selectedBatch, setSelectedBatch] = useState<InventoryBatchView | null>(null);
  const [ledgerEntries, setLedgerEntries] = useState<StockLedgerEntry[]>([]);
  const [ledgerLoading, setLedgerLoading] = useState(false);

  // Modals
  const [showProductModal, setShowProductModal] = useState(false);
  const [showInwardModal, setShowInwardModal] = useState(false);
  const [formMsg, setFormMsg] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

  // Add Product Form State
  const [pBrandName, setPBrandName] = useState("");
  const [pBrandId, setPBrandId] = useState("");
  const [pSkuCode, setPSkuCode] = useState("");
  const [pName, setPName] = useState("");
  const [pHsn, setPHsn] = useState("");
  const [pGst, setPGst] = useState(18);
  const [pMrp, setPMrp] = useState(0);
  const [pSellingRate, setPSellingRate] = useState(0);
  const [pPurchaseRate, setPPurchaseRate] = useState(0);
  const [pPrimaryUom, setPPrimaryUom] = useState("Case");
  const [pSecondaryUom, setPSecondaryUom] = useState("Pouch");
  const [pConvFactor, setPConvFactor] = useState(12);
  const [pTrackExpiry, setPTrackExpiry] = useState(true);

  // Stock Inward Form State
  const [inProductId, setInProductId] = useState("");
  const [inBatchNo, setInBatchNo] = useState("");
  const [inExpiry, setInExpiry] = useState("");
  const [inQty, setInQty] = useState(10);
  const [inUom, setInUom] = useState<"PRIMARY" | "SECONDARY">("PRIMARY");
  const [inRefNo, setInRefNo] = useState("");
  const [inPurchaseRate, setInPurchaseRate] = useState<string>("");

  async function loadAll() {
    setLoading(true);
    const [{ brands: b, products: p, batches: ba }, userRes] = await Promise.all([
      fetchInventoryData(),
      supabase.auth.getUser(),
    ]);
    setBrands(b);
    setProducts(p);
    setBatches(ba);
    if (b.length > 0 && !pBrandId) setPBrandId(b[0].id);
    if (p.length > 0 && !inProductId) setInProductId(p[0].id);

    if (userRes.data.user) {
      const { data: prof } = await supabase
        .from("profiles")
        .select("role")
        .eq("id", userRes.data.user.id)
        .maybeSingle();
      setIsOwner(prof?.role === "owner");
    }
    setLoading(false);
  }

  useEffect(() => {
    loadAll();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function openLedger(batch: InventoryBatchView) {
    setSelectedBatch(batch);
    setLedgerLoading(true);
    const entries = await fetchBatchLedger(batch.batch_id);
    setLedgerEntries(entries);
    setLedgerLoading(false);
  }

  async function handleCreateProduct(e: React.FormEvent) {
    e.preventDefault();
    setSubmitting(true);
    setFormMsg(null);
    try {
      let targetBrandId = pBrandId;
      if (pBrandName.trim()) {
        const { data: newBrand, error: bErr } = await supabase
          .from("brands")
          .upsert({ name: pBrandName.trim() }, { onConflict: "name" })
          .select("id")
          .single();
        if (bErr) throw bErr;
        targetBrandId = newBrand.id;
      }
      if (!targetBrandId) throw new Error("Select or enter a brand name.");

      const { data: createdProd, error: pErr } = await supabase
        .from("products")
        .insert({
          brand_id: targetBrandId,
          sku_code: pSkuCode.trim() || null,
          name: pName.trim(),
          hsn_code: pHsn.trim(),
          gst_percent: pGst,
          mrp: pMrp,
          selling_rate: pSellingRate,
          primary_uom: pPrimaryUom.trim() || "Case",
          secondary_uom: pSecondaryUom.trim() || "Piece",
          conversion_factor: Math.max(1, pConvFactor),
          track_expiry: pTrackExpiry,
        })
        .select("id")
        .single();
      if (pErr) throw pErr;

      if (isOwner && pPurchaseRate > 0) {
        await supabase.from("product_costs").upsert({
          product_id: createdProd.id,
          purchase_rate: pPurchaseRate,
        });
      }

      setShowProductModal(false);
      setPName("");
      setPSkuCode("");
      setPBrandName("");
      await loadAll();
    } catch (err) {
      setFormMsg(err instanceof Error ? err.message : "Failed to add product");
    } finally {
      setSubmitting(false);
    }
  }

  async function handleStockInward(e: React.FormEvent) {
    e.preventDefault();
    setSubmitting(true);
    setFormMsg(null);
    try {
      const selectedProd = products.find((p) => p.id === inProductId);
      if (!selectedProd) throw new Error("Select a product.");
      if (selectedProd.track_expiry && !inExpiry) {
        throw new Error("Expiry date is required for this product.");
      }

      const { error } = await supabase.rpc("record_stock_inward", {
        p_product_id: inProductId,
        p_batch_no: inBatchNo.trim(),
        p_expiry_date: selectedProd.track_expiry ? inExpiry : null,
        p_qty: inQty,
        p_uom_used: inUom,
        p_reference_no: inRefNo.trim() || "PUR-INWARD",
        p_purchase_rate: isOwner && inPurchaseRate ? Number(inPurchaseRate) : null,
      });
      if (error) throw error;

      setShowInwardModal(false);
      setInBatchNo("");
      setInRefNo("");
      setInPurchaseRate("");
      await loadAll();
    } catch (err) {
      setFormMsg(err instanceof Error ? err.message : "Stock inward failed");
    } finally {
      setSubmitting(false);
    }
  }

  const filteredBatches = useMemo(() => {
    const q = (tableSearch || globalSearch).trim().toLowerCase();
    return batches.filter((b) => {
      if (brandFilter !== "all" && b.brand_name !== brandFilter) return false;
      if (statusFilter === "low" && b.stock_status !== "low") return false;
      if (statusFilter === "expiring" && b.stock_status !== "expiring") return false;
      if (
        q &&
        !b.product_name.toLowerCase().includes(q) &&
        !b.batch_no.toLowerCase().includes(q) &&
        !b.brand_name.toLowerCase().includes(q) &&
        !(b.sku_code ?? "").toLowerCase().includes(q)
      ) {
        return false;
      }
      return true;
    });
  }, [batches, brandFilter, statusFilter, tableSearch, globalSearch]);

  const selectedInwardProduct = products.find((p) => p.id === inProductId);

  return (
    <AppLayout
      searchQuery={globalSearch}
      onSearchChange={setGlobalSearch}
      searchPlaceholder="Search SKU, Batch, or Brand..."
    >
      <div className="flex-1 flex min-w-0">
        <main className="flex-1 min-w-0 p-gutter-xl flex flex-col gap-gutter-lg">
          {/* 1. Page Header & Primary Actions */}
          <section
            aria-label="Inventory header and actions"
            className="flex flex-wrap items-center justify-between gap-gutter-md"
          >
            <div>
              <h1 className="font-headline text-headline-lg text-on-surface">
                Inventory &amp; Batches
              </h1>
              <p className="font-body text-body-md text-on-surface-muted">
                Manage SKU conversions, active FEFO batches, and real-time godown stock
              </p>
            </div>

            <div className="flex flex-wrap items-center gap-gutter-sm">
              <button
                type="button"
                onClick={() => {
                  setFormMsg(null);
                  setShowProductModal(true);
                }}
                className="inline-flex items-center justify-center gap-gutter-xs bg-surface hover:bg-surface-subtle text-on-surface border border-outline-subtle px-gutter-md py-gutter-sm rounded transition-colors duration-state-change focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
              >
                <span className="font-label text-label-md">+ Add Product</span>
              </button>

              <button
                type="button"
                onClick={() => {
                  setFormMsg(null);
                  setShowInwardModal(true);
                }}
                className="inline-flex items-center justify-center gap-gutter-xs bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-sm rounded transition-colors duration-state-change ease-state-change focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
              >
                <span className="font-label text-label-md">+ Stock Inward (Purchase)</span>
              </button>
            </div>
          </section>

          {/* 2. Filter Toolbar */}
          <section
            aria-label="Inventory filters"
            className="bg-surface border border-outline-subtle rounded-md p-gutter-md shadow-sm flex flex-wrap items-center justify-between gap-gutter-md"
          >
            <div className="flex flex-wrap items-center gap-gutter-md">
              <select
                aria-label="Filter by brand"
                value={brandFilter}
                onChange={(e) => setBrandFilter(e.target.value)}
                className="px-gutter-md py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm font-body text-on-surface focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
              >
                <option value="all">All Brands</option>
                {brands.map((b) => (
                  <option key={b.id} value={b.name}>
                    {b.name}
                  </option>
                ))}
              </select>

              <div
                role="group"
                aria-label="Stock status filter"
                className="inline-flex items-center bg-surface-subtle p-gutter-xs rounded border border-outline-subtle"
              >
                {[
                  { key: "all", label: "All" },
                  { key: "low", label: "Low Stock" },
                  { key: "expiring", label: "Expiring < 30 Days" },
                ].map((opt) => {
                  const active = statusFilter === opt.key;
                  return (
                    <button
                      key={opt.key}
                      type="button"
                      aria-pressed={active}
                      onClick={() => setStatusFilter(opt.key as "all" | "low" | "expiring")}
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

            <div className="relative flex items-center w-full sm:w-64">
              <span
                className="material-symbols-outlined text-[18px] text-on-surface-subtle absolute left-3 pointer-events-none"
                aria-hidden="true"
              >
                search
              </span>
              <input
                type="search"
                value={tableSearch}
                onChange={(e) => setTableSearch(e.target.value)}
                aria-label="Filter inventory table"
                placeholder="Filter SKU or batch..."
                className="w-full pl-9 pr-gutter-md py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm font-body text-on-surface placeholder:text-on-surface-subtle focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
              />
            </div>
          </section>

          {/* 3. Inventory & Batches Data Table */}
          <section
            aria-label="Inventory batches table"
            className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden"
          >
            <div className="overflow-x-auto">
              <table className="w-full text-left border-collapse">
                <thead className="bg-surface-subtle border-b border-outline-subtle">
                  <tr>
                    <th scope="col" className="px-gutter-md py-gutter-sm">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        Product Name &amp; Brand
                      </span>
                    </th>
                    <th scope="col" className="px-gutter-sm py-gutter-sm">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        HSN &amp; GST %
                      </span>
                    </th>
                    <th scope="col" className="px-gutter-sm py-gutter-sm">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        Unit Conversion
                      </span>
                    </th>
                    <th scope="col" className="px-gutter-sm py-gutter-sm">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        Active Batch
                      </span>
                    </th>
                    <th scope="col" className="px-gutter-sm py-gutter-sm">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        Expiry Date
                      </span>
                    </th>
                    <th scope="col" className="px-gutter-sm py-gutter-sm">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        Available Stock
                      </span>
                    </th>
                    <th scope="col" className="px-gutter-sm py-gutter-sm text-right">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        Rate (₹)
                      </span>
                    </th>
                    <th scope="col" className="px-gutter-md py-gutter-sm text-right">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        Actions
                      </span>
                    </th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-outline-subtle">
                  {filteredBatches.length === 0 ? (
                    <tr>
                      <td
                        colSpan={8}
                        className="px-gutter-md py-gutter-xl text-center font-body text-body-md text-on-surface-subtle"
                      >
                        {loading
                          ? "Loading inventory batches..."
                          : "No matching batches found. Use + Add Product and + Stock Inward to get started."}
                      </td>
                    </tr>
                  ) : (
                    filteredBatches.map((b) => {
                      const isSelected = selectedBatch?.batch_id === b.batch_id;
                      const expBadge =
                        b.days_to_expiry === null
                          ? "bg-surface-subtle text-on-surface-muted"
                          : b.days_to_expiry <= 7
                            ? "bg-danger-container text-on-danger-container"
                            : b.days_to_expiry <= 30
                              ? "bg-warning-container text-on-warning-container"
                              : "bg-success-container text-on-success-container";

                      return (
                        <tr
                          key={b.batch_id}
                          className={`${
                            isSelected ? "bg-primary-container/25" : ""
                          } hover:bg-surface-canvas transition-colors duration-state-change`}
                        >
                          <td className="px-gutter-md py-gutter-md">
                            <div className="flex flex-col">
                              <span className="font-title text-title-sm text-on-surface">
                                {b.product_name}
                              </span>
                              <span className="font-body text-body-sm text-on-surface-subtle">
                                {b.brand_name}
                              </span>
                            </div>
                          </td>
                          <td className="px-gutter-sm py-gutter-md">
                            <div className="flex flex-col">
                              <span className="font-mono text-mono-sm text-on-surface">
                                {b.hsn_code}
                              </span>
                              <span className="font-body text-body-sm text-on-surface-subtle">
                                {b.gst_percent}% GST
                              </span>
                            </div>
                          </td>
                          <td className="px-gutter-sm py-gutter-md">
                            <span className="font-body text-body-sm text-on-surface-muted">
                              1 {b.primary_uom} = {b.conversion_factor} {b.secondary_uom}s
                            </span>
                          </td>
                          <td className="px-gutter-sm py-gutter-md">
                            <span className="font-mono text-mono-sm text-on-surface">
                              {b.batch_no}
                            </span>
                          </td>
                          <td className="px-gutter-sm py-gutter-md">
                            <span
                              className={`inline-flex items-center px-gutter-sm py-0.5 rounded-full tabular-nums ${expBadge}`}
                            >
                              <span className="font-label text-label-sm">
                                {b.track_expiry ? formatDateIN(b.expiry_date) : "No Expiry"}
                              </span>
                            </span>
                          </td>
                          <td className="px-gutter-sm py-gutter-md">
                            <span
                              className={`font-label text-label-md tabular-nums ${
                                b.stock_status === "low" ? "text-danger" : "text-on-surface"
                              }`}
                            >
                              {formatUomQty(
                                b.qty_available_base,
                                b.primary_uom,
                                b.secondary_uom,
                                b.conversion_factor
                              )}
                            </span>
                          </td>
                          <td className="px-gutter-sm py-gutter-md text-right">
                            <span className="font-label text-label-md text-on-surface tabular-nums">
                              {formatINR(b.selling_rate)}
                            </span>
                          </td>
                          <td className="px-gutter-md py-gutter-md text-right">
                            <button
                              type="button"
                              onClick={() => openLedger(b)}
                              className="text-primary hover:text-primary-hover font-label text-label-sm"
                            >
                              View Ledger
                            </button>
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

        {/* Slide-Over Right Drawer: Stock Ledger Audit Trail */}
        {selectedBatch && (
          <aside
            aria-label="Stock Ledger Audit Trail"
            className="w-[340px] shrink-0 bg-surface border-l border-outline-subtle shadow-lg flex flex-col justify-between"
          >
            <div>
              <div className="p-gutter-lg border-b border-outline-subtle flex items-start justify-between gap-gutter-sm">
                <div>
                  <h2 className="font-title text-title-md text-on-surface">
                    Stock Ledger Audit Trail
                  </h2>
                  <p className="font-body text-body-sm text-on-surface-subtle mt-0.5">
                    {selectedBatch.product_name} · {selectedBatch.batch_no}
                  </p>
                </div>
                <button
                  type="button"
                  onClick={() => setSelectedBatch(null)}
                  aria-label="Close Stock Ledger drawer"
                  className="w-8 h-8 rounded inline-flex items-center justify-center text-on-surface-subtle hover:bg-surface-subtle hover:text-on-surface transition-colors duration-state-change shrink-0"
                >
                  <span className="material-symbols-outlined text-[18px]" aria-hidden="true">
                    close
                  </span>
                </button>
              </div>

              <div className="px-gutter-lg py-gutter-md bg-surface-canvas border-b border-outline-subtle flex items-center justify-between">
                <div>
                  <span className="font-label text-label-sm text-on-surface-subtle block">
                    Closing Balance
                  </span>
                  <span className="font-title text-title-sm text-on-surface tabular-nums">
                    {formatUomQty(
                      selectedBatch.qty_available_base,
                      selectedBatch.primary_uom,
                      selectedBatch.secondary_uom,
                      selectedBatch.conversion_factor
                    )}
                  </span>
                </div>
                {selectedBatch.expiry_date && (
                  <span className="inline-flex items-center px-gutter-sm py-0.5 rounded-full bg-warning-container text-on-warning-container">
                    <span className="font-label text-label-sm">
                      Exp: {formatDateIN(selectedBatch.expiry_date)}
                    </span>
                  </span>
                )}
              </div>

              <ul className="divide-y divide-outline-subtle p-gutter-lg flex flex-col gap-gutter-md max-h-[560px] overflow-y-auto">
                {ledgerLoading ? (
                  <li className="font-body text-body-sm text-on-surface-subtle">
                    Loading immutable ledger...
                  </li>
                ) : ledgerEntries.length === 0 ? (
                  <li className="font-body text-body-sm text-on-surface-subtle">
                    No ledger movements recorded yet.
                  </li>
                ) : (
                  ledgerEntries.map((entry) => {
                    const isIn = entry.qty_delta_base > 0;
                    return (
                      <li key={entry.id} className="pt-gutter-md first:pt-0 flex flex-col gap-gutter-xs">
                        <div className="flex items-center justify-between gap-gutter-sm">
                          <div className="flex items-center gap-gutter-xs">
                            <span
                              className={`inline-flex items-center px-gutter-xs py-0.5 rounded-sm ${
                                isIn
                                  ? "bg-success-container text-on-success-container"
                                  : "bg-danger-container text-on-danger-container"
                              }`}
                            >
                              <span className="font-label text-label-sm">
                                {isIn ? "IN" : "OUT"}
                              </span>
                            </span>
                            <span className="font-title text-title-sm text-on-surface">
                              {entry.movement_type}
                            </span>
                          </div>
                          <span
                            className={`font-label text-label-md tabular-nums ${
                              isIn ? "text-on-success-container" : "text-danger"
                            }`}
                          >
                            {isIn ? "+" : ""}
                            {formatUomQty(
                              entry.qty_delta_base,
                              selectedBatch.primary_uom,
                              selectedBatch.secondary_uom,
                              selectedBatch.conversion_factor
                            )}
                          </span>
                        </div>
                        <div className="flex items-center justify-between gap-gutter-sm">
                          <span className="font-mono text-mono-sm text-primary">
                            {entry.reference_no}
                          </span>
                          <span className="font-body text-body-sm text-on-surface-subtle tabular-nums">
                            {formatDateIN(entry.created_at)}
                          </span>
                        </div>
                      </li>
                    );
                  })
                )}
              </ul>
            </div>

            <div className="p-gutter-lg border-t border-outline-subtle bg-surface-canvas flex items-center gap-gutter-sm">
              <span className="material-symbols-outlined text-[16px] text-on-surface-subtle" aria-hidden="true">
                lock
              </span>
              <span className="font-body text-body-sm text-on-surface-subtle">
                Immutable audit log · Entries cannot be modified
              </span>
            </div>
          </aside>
        )}
      </div>

      {/* Modal: Add Product */}
      {showProductModal && (
        <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
          <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-lg p-gutter-xl flex flex-col gap-gutter-md max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between">
              <h2 className="font-headline text-headline-md text-on-surface">Add Product SKU</h2>
              <button
                type="button"
                onClick={() => setShowProductModal(false)}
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
            <form onSubmit={handleCreateProduct} className="grid grid-cols-2 gap-gutter-md">
              <div className="col-span-1 flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Existing Brand
                </label>
                <select
                  value={pBrandId}
                  onChange={(e) => setPBrandId(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                >
                  <option value="">-- Select Brand --</option>
                  {brands.map((b) => (
                    <option key={b.id} value={b.id}>
                      {b.name}
                    </option>
                  ))}
                </select>
              </div>
              <div className="col-span-1 flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Or New Brand Name
                </label>
                <input
                  type="text"
                  value={pBrandName}
                  onChange={(e) => setPBrandName(e.target.value)}
                  placeholder="e.g. Britannia"
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="col-span-2 flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Product Name *
                </label>
                <input
                  required
                  type="text"
                  value={pName}
                  onChange={(e) => setPName(e.target.value)}
                  placeholder="e.g. Britannia Good Day Butter 200g"
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">SKU Code</label>
                <input
                  type="text"
                  value={pSkuCode}
                  onChange={(e) => setPSkuCode(e.target.value)}
                  placeholder="GD-BUT-200"
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  HSN Code *
                </label>
                <input
                  required
                  type="text"
                  value={pHsn}
                  onChange={(e) => setPHsn(e.target.value)}
                  placeholder="1905"
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">GST % *</label>
                <select
                  value={pGst}
                  onChange={(e) => setPGst(Number(e.target.value))}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                >
                  {[0, 5, 12, 18, 28].map((g) => (
                    <option key={g} value={g}>
                      {g}%
                    </option>
                  ))}
                </select>
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  MRP (Primary UOM ₹)
                </label>
                <input
                  type="number"
                  step="0.01"
                  value={pMrp}
                  onChange={(e) => setPMrp(Number(e.target.value))}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Selling Rate (₹) *
                </label>
                <input
                  required
                  type="number"
                  step="0.01"
                  value={pSellingRate}
                  onChange={(e) => setPSellingRate(Number(e.target.value))}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              {isOwner && (
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">
                    Purchase Rate (Owner Only ₹)
                  </label>
                  <input
                    type="number"
                    step="0.01"
                    value={pPurchaseRate}
                    onChange={(e) => setPPurchaseRate(Number(e.target.value))}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                </div>
              )}
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Primary UOM
                </label>
                <input
                  required
                  type="text"
                  value={pPrimaryUom}
                  onChange={(e) => setPPrimaryUom(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Secondary UOM
                </label>
                <input
                  required
                  type="text"
                  value={pSecondaryUom}
                  onChange={(e) => setPSecondaryUom(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Conversion Factor (1 Primary = ? Secondary)
                </label>
                <input
                  required
                  min={1}
                  type="number"
                  value={pConvFactor}
                  onChange={(e) => setPConvFactor(Math.max(1, Number(e.target.value)))}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              <div className="flex items-center gap-gutter-sm pt-gutter-md">
                <input
                  id="track-exp"
                  type="checkbox"
                  checked={pTrackExpiry}
                  onChange={(e) => setPTrackExpiry(e.target.checked)}
                />
                <label htmlFor="track-exp" className="font-label text-label-sm text-on-surface">
                  Track Batch Expiry (FEFO)
                </label>
              </div>
              <div className="col-span-2 flex justify-end gap-gutter-sm pt-gutter-sm">
                <button
                  type="button"
                  onClick={() => setShowProductModal(false)}
                  className="px-gutter-md py-gutter-sm rounded border border-outline-subtle text-body-sm"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submitting}
                  className="px-gutter-lg py-gutter-sm rounded bg-primary text-on-primary font-label text-label-md"
                >
                  {submitting ? "Saving..." : "Save Product"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal: Stock Inward (Purchase) */}
      {showInwardModal && (
        <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
          <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-md p-gutter-xl flex flex-col gap-gutter-md">
            <div className="flex items-center justify-between">
              <h2 className="font-headline text-headline-md text-on-surface">
                Stock Inward (Purchase)
              </h2>
              <button
                type="button"
                onClick={() => setShowInwardModal(false)}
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
            <form onSubmit={handleStockInward} className="flex flex-col gap-gutter-md">
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">Product *</label>
                <select
                  required
                  value={inProductId}
                  onChange={(e) => setInProductId(e.target.value)}
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                >
                  {products.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.name} ({p.brand?.name})
                    </option>
                  ))}
                </select>
              </div>
              <div className="grid grid-cols-2 gap-gutter-md">
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">
                    Batch No *
                  </label>
                  <input
                    required
                    type="text"
                    value={inBatchNo}
                    onChange={(e) => setInBatchNo(e.target.value)}
                    placeholder="BCH-2612A"
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                </div>
                {selectedInwardProduct?.track_expiry !== false && (
                  <div className="flex flex-col gap-1">
                    <label className="font-label text-label-sm text-on-surface-muted">
                      Expiry Date *
                    </label>
                    <input
                      required
                      type="date"
                      value={inExpiry}
                      onChange={(e) => setInExpiry(e.target.value)}
                      className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                    />
                  </div>
                )}
              </div>
              <div className="grid grid-cols-2 gap-gutter-md">
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">
                    Quantity *
                  </label>
                  <input
                    required
                    min={1}
                    type="number"
                    value={inQty}
                    onChange={(e) => setInQty(Number(e.target.value))}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                </div>
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">Unit</label>
                  <select
                    value={inUom}
                    onChange={(e) => setInUom(e.target.value as "PRIMARY" | "SECONDARY")}
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  >
                    <option value="PRIMARY">
                      {selectedInwardProduct?.primary_uom ?? "Case"}
                    </option>
                    <option value="SECONDARY">
                      {selectedInwardProduct?.secondary_uom ?? "Piece"}
                    </option>
                  </select>
                </div>
              </div>
              <div className="flex flex-col gap-1">
                <label className="font-label text-label-sm text-on-surface-muted">
                  Purchase Ref / Bill No
                </label>
                <input
                  type="text"
                  value={inRefNo}
                  onChange={(e) => setInRefNo(e.target.value)}
                  placeholder="PUR/26-27/0110"
                  className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                />
              </div>
              {isOwner && (
                <div className="flex flex-col gap-1">
                  <label className="font-label text-label-sm text-on-surface-muted">
                    Update Purchase Rate (Owner Only ₹)
                  </label>
                  <input
                    type="number"
                    step="0.01"
                    value={inPurchaseRate}
                    onChange={(e) => setInPurchaseRate(e.target.value)}
                    placeholder="Optional"
                    className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
                  />
                </div>
              )}
              <div className="flex justify-end gap-gutter-sm pt-gutter-sm">
                <button
                  type="button"
                  onClick={() => setShowInwardModal(false)}
                  className="px-gutter-md py-gutter-sm rounded border border-outline-subtle text-body-sm"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submitting}
                  className="px-gutter-lg py-gutter-sm rounded bg-primary text-on-primary font-label text-label-md"
                >
                  {submitting ? "Posting..." : "Record Stock Inward"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </AppLayout>
  );
}
