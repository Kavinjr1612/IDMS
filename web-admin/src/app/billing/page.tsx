"use client";

import React, { Suspense, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { AppLayout } from "@/components/AppLayout";
import { createClient } from "@/lib/supabase/client";
import { fetchBillingBootstrap } from "@/services/idms";
import { calculateGstInvoice, validateInvoiceLine } from "@/lib/billing-math";
import { formatDateIN, formatINR } from "@/lib/format";
import type {
  CompanySettings,
  InventoryBatchView,
  Product,
  RetailerBalanceView,
  SyncedOrderRow,
} from "@/types/database";

interface LineRow {
  uid: string;
  productId: string;
  query: string;
  hsnCode: string;
  uomUsed: "PRIMARY" | "SECONDARY";
  qty: number;
  freeQty: number;
  rate: number;
  discountPercent: number;
  gstPercent: number;
}

interface PrintInvoiceSnapshot {
  invoiceNo: string;
  invoiceDate: string;
  invoiceMode: "B2B" | "B2C";
  status: "DRAFT" | "FINAL";
  isInterState: boolean;
  retailer: RetailerBalanceView | null;
  items: Array<{
    name: string;
    batchNo: string;
    hsnCode: string;
    uomLabel: string;
    qty: number;
    freeQty: number;
    rate: number;
    discountPercent: number;
    taxable: number;
    gstPercent: number;
    cgst: number;
    sgst: number;
    igst: number;
    lineTotal: number;
  }>;
  hsnBreakdown: Array<{
    hsn: string;
    taxable: number;
    cgst: number;
    sgst: number;
    igst: number;
    totalTax: number;
  }>;
  subtotal: number;
  totalDiscount: number;
  totalGst: number;
  roundOff: number;
  grandTotal: number;
  notes: string;
}

function makeEmptyRow(): LineRow {
  return {
    uid: Math.random().toString(36).slice(2, 10),
    productId: "",
    query: "",
    hsnCode: "",
    uomUsed: "PRIMARY",
    qty: 1,
    freeQty: 0,
    rate: 0,
    discountPercent: 0,
    gstPercent: 18,
  };
}

function BillingWorkspace() {
  const router = useRouter();
  const searchParams = useSearchParams();
  const orderId = searchParams.get("orderId");
  const supabase = useMemo(() => createClient(), []);

  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  const [company, setCompany] = useState<CompanySettings | null>(null);
  const [retailers, setRetailers] = useState<RetailerBalanceView[]>([]);
  const [products, setProducts] = useState<Product[]>([]);
  const [batches, setBatches] = useState<InventoryBatchView[]>([]);

  const [invoiceNo, setInvoiceNo] = useState("INV/26-27/0001");
  const [invoiceDate, setInvoiceDate] = useState(() => new Date().toISOString().slice(0, 10));
  const [invoiceMode, setInvoiceMode] = useState<"B2B" | "B2C">("B2B");
  const [selectedRetailerId, setSelectedRetailerId] = useState("");
  const [activeOrderId, setActiveOrderId] = useState<string | null>(orderId);
  const [pendingOrders, setPendingOrders] = useState<SyncedOrderRow[]>([]);
  const [rows, setRows] = useState<LineRow[]>([makeEmptyRow()]);
  const [openDropdownUid, setOpenDropdownUid] = useState<string | null>(null);
  const [notes, setNotes] = useState("");
  const [printSnapshot, setPrintSnapshot] = useState<PrintInvoiceSnapshot | null>(null);
  const [recentInvoices, setRecentInvoices] = useState<
    Array<{
      id: string;
      invoice_no: string;
      invoice_date: string;
      retailer_id: string;
      invoice_type: "B2B" | "B2C";
      supply_type: "INTRA_STATE" | "INTER_STATE";
      subtotal_amount: number;
      discount_amount: number;
      total_gst_amount: number;
      round_off: number;
      grand_total: number;
      status: "DRAFT" | "FINAL";
      notes: string;
      retailer?: { shop_name: string; gstin: string | null } | null;
    }>
  >([]);

  const loadRecentInvoices = useCallback(async () => {
    const [invRes, ordRes] = await Promise.all([
      supabase
        .from("invoices")
        .select(
          "id, invoice_no, invoice_date, retailer_id, invoice_type, supply_type, subtotal_amount, discount_amount, total_gst_amount, round_off, grand_total, status, notes, retailer:retailers(shop_name, gstin)"
        )
        .order("created_at", { ascending: false })
        .limit(20),
      supabase
        .from("sales_orders")
        .select(
          "id, order_no, order_date, status, subtotal_amount, notes, retailer_id, items:sales_order_items(id, product_id, uom_used, qty, free_qty, unit_rate, discount_percent)"
        )
        .eq("status", "SUBMITTED")
        .order("created_at", { ascending: false }),
    ]);
    setRecentInvoices(
      (invRes.data as unknown as typeof recentInvoices | null) ?? []
    );
    setPendingOrders(
      (ordRes.data as unknown as SyncedOrderRow[] | null) ?? []
    );
  }, [supabase]);

  const skuInputRefs = useRef<Record<string, HTMLInputElement | null>>({});

  useEffect(() => {
    let active = true;
    async function load() {
      setLoading(true);
      const data = await fetchBillingBootstrap(orderId);
      if (!active) return;

      setCompany(data.company);
      setRetailers(data.retailers);
      setProducts(data.products);
      setBatches(data.batches);
      setInvoiceNo(data.nextInvoiceNo);

      if (data.prefillOrder) {
        setActiveOrderId(data.prefillOrder.id);
        setSelectedRetailerId(data.prefillOrder.retailer_id);
        const r = data.retailers.find((x) => x.id === data.prefillOrder?.retailer_id);
        if (r) setInvoiceMode(r.gstin && r.gstin.length === 15 ? "B2B" : "B2C");
        setNotes(`Converted from ${data.prefillOrder.order_no}`);

        const mappedRows: LineRow[] = (data.prefillOrder.items ?? []).map((it) => {
          const p = data.products.find((pr) => pr.id === it.product_id);
          return {
            uid: it.id || Math.random().toString(36).slice(2, 10),
            productId: it.product_id,
            query: p?.name ?? "",
            hsnCode: p?.hsn_code ?? "",
            uomUsed: it.uom_used,
            qty: Number(it.qty || 1),
            freeQty: Number(it.free_qty || 0),
            rate: Number(it.unit_rate || p?.selling_rate || 0),
            discountPercent: Number(it.discount_percent || 0),
            gstPercent: Number(p?.gst_percent ?? 18),
          };
        });
        setRows(mappedRows.length > 0 ? mappedRows : [makeEmptyRow()]);
      } else if (data.retailers.length > 0) {
        setActiveOrderId(null);
        const first = data.retailers[0];
        setSelectedRetailerId(first.id);
        setInvoiceMode(first.gstin && first.gstin.length === 15 ? "B2B" : "B2C");
      }

      setLoading(false);
      loadRecentInvoices();
    }
    load();
    return () => {
      active = false;
    };
  }, [orderId, loadRecentInvoices]);

  const selectedRetailer = useMemo(
    () => retailers.find((r) => r.id === selectedRetailerId) ?? null,
    [retailers, selectedRetailerId]
  );

  const isInterState = useMemo(() => {
    if (!company || !selectedRetailer) return false;
    const compState = (company.state_code || "").trim();
    const retState = (selectedRetailer.state_code || compState).trim();
    return Boolean(compState && retState && compState !== retState);
  }, [company, selectedRetailer]);

  // Earliest-expiring batch lookup (FEFO preview)
  const fefoBatchByProduct = useMemo(() => {
    const map = new Map<string, InventoryBatchView>();
    for (const b of batches) {
      if (!map.has(b.product_id) && b.qty_available_base > 0) {
        map.set(b.product_id, b);
      }
    }
    return map;
  }, [batches]);

  const productMap = useMemo(() => {
    const m = new Map<string, Product>();
    for (const p of products) m.set(p.id, p);
    return m;
  }, [products]);

  const addRow = useCallback(() => {
    const newRow = makeEmptyRow();
    setRows((prev) => [...prev, newRow]);
    setTimeout(() => {
      skuInputRefs.current[newRow.uid]?.focus();
    }, 30);
  }, []);

  function updateRow(uid: string, patch: Partial<LineRow>) {
    setRows((prev) => prev.map((r) => (r.uid === uid ? { ...r, ...patch } : r)));
  }

  function selectProductForRow(uid: string, prod: Product) {
    const fefo = fefoBatchByProduct.get(prod.id);
    setRows((prev) =>
      prev.map((r) => {
        if (r.uid !== uid) return r;
        const rate = fefo?.selling_rate ? Number(fefo.selling_rate) : Number(prod.selling_rate);
        const free =
          prod.scheme_buy_qty > 0 && r.qty >= prod.scheme_buy_qty
            ? Math.floor(r.qty / prod.scheme_buy_qty) * prod.scheme_free_qty
            : r.freeQty;
        return {
          ...r,
          productId: prod.id,
          query: prod.name,
          hsnCode: prod.hsn_code,
          uomUsed: "PRIMARY",
          rate,
          freeQty: free,
          gstPercent: Number(prod.gst_percent),
        };
      })
    );
    setOpenDropdownUid(null);
  }

  function removeRow(uid: string) {
    setRows((prev) => (prev.length > 1 ? prev.filter((r) => r.uid !== uid) : prev));
  }

  const computed = useMemo(
    () => calculateGstInvoice(rows, isInterState),
    [rows, isInterState]
  );

  const buildPrintSnapshotFromDb = useCallback(
    async (invMeta: {
      id: string;
      invoice_no: string;
      invoice_date: string;
      retailer_id: string;
      invoice_type: "B2B" | "B2C";
      supply_type: "INTRA_STATE" | "INTER_STATE";
      subtotal_amount: number;
      discount_amount: number;
      total_gst_amount: number;
      round_off: number;
      grand_total: number;
      status: "DRAFT" | "FINAL";
      notes: string;
    }) => {
      const { data: itemsData } = await supabase
        .from("invoice_items")
        .select(
          "batch_no, hsn_code, uom_used, qty, free_qty, rate, discount_percent, taxable_amount, gst_percent, cgst_amount, sgst_amount, igst_amount, line_total, product:products(name)"
        )
        .eq("invoice_id", invMeta.id);

      const dbItems = (itemsData ?? []) as unknown as Array<{
        batch_no: string;
        hsn_code: string;
        uom_used: "PRIMARY" | "SECONDARY";
        qty: number;
        free_qty: number;
        rate: number;
        discount_percent: number;
        taxable_amount: number;
        gst_percent: number;
        cgst_amount: number;
        sgst_amount: number;
        igst_amount: number;
        line_total: number;
        product: { name: string } | null;
      }>;

      const hsnMap = new Map<
        string,
        { hsn: string; taxable: number; cgst: number; sgst: number; igst: number; totalTax: number }
      >();
      const mapped = dbItems.map((it) => {
        const h = hsnMap.get(it.hsn_code) ?? {
          hsn: it.hsn_code,
          taxable: 0,
          cgst: 0,
          sgst: 0,
          igst: 0,
          totalTax: 0,
        };
        h.taxable += Number(it.taxable_amount);
        h.cgst += Number(it.cgst_amount);
        h.sgst += Number(it.sgst_amount);
        h.igst += Number(it.igst_amount);
        h.totalTax += Number(it.cgst_amount) + Number(it.sgst_amount) + Number(it.igst_amount);
        hsnMap.set(it.hsn_code, h);

        return {
          name: it.product?.name ?? "Item",
          batchNo: it.batch_no || "FEFO",
          hsnCode: it.hsn_code,
          uomLabel: Number(it.qty) === 1 ? "item" : "items",
          qty: Number(it.qty),
          freeQty: Number(it.free_qty),
          rate: Number(it.rate),
          discountPercent: Number(it.discount_percent),
          taxable: Number(it.taxable_amount),
          gstPercent: Number(it.gst_percent),
          cgst: Number(it.cgst_amount),
          sgst: Number(it.sgst_amount),
          igst: Number(it.igst_amount),
          lineTotal: Number(it.line_total),
        };
      });

      const ret = retailers.find((r) => r.id === invMeta.retailer_id) ?? null;
      setPrintSnapshot({
        invoiceNo: invMeta.invoice_no,
        invoiceDate: invMeta.invoice_date,
        invoiceMode: invMeta.invoice_type,
        status: invMeta.status,
        isInterState: invMeta.supply_type === "INTER_STATE",
        retailer: ret,
        items: mapped,
        hsnBreakdown: Array.from(hsnMap.values()),
        subtotal: Number(invMeta.subtotal_amount),
        totalDiscount: Number(invMeta.discount_amount),
        totalGst: Number(invMeta.total_gst_amount),
        roundOff: Number(invMeta.round_off),
        grandTotal: Number(invMeta.grand_total),
        notes: invMeta.notes || "",
      });
    },
    [supabase, retailers]
  );

  const handleSave = useCallback(
    async (mode: "DRAFT" | "FINAL_PRINT") => {
      if (saving) return;
      setErrorMsg(null);
      setSuccessMsg(null);

      if (!selectedRetailerId) {
        setErrorMsg("Please select a Retailer / Shop before saving.");
        return;
      }

      const selectedRows = rows.filter((r) => Boolean(r.productId));
      if (selectedRows.length === 0) {
        setErrorMsg("Add at least one valid product row.");
        return;
      }

      for (const r of selectedRows) {
        const invalidMsg = validateInvoiceLine(r);
        if (invalidMsg) {
          setErrorMsg(invalidMsg);
          return;
        }
      }

      const validItems = selectedRows.map((r) => ({
        product_id: r.productId,
        uom_used: r.uomUsed,
        qty: r.qty,
        free_qty: r.freeQty,
        rate: r.rate,
        discount_percent: r.discountPercent,
        gst_percent: r.gstPercent,
        hsn_code: r.hsnCode,
      }));

      setSaving(true);
      try {
        const status = mode === "DRAFT" ? "DRAFT" : "FINAL";
        const { data, error } = await supabase.rpc("create_gst_invoice", {
          p_retailer_id: selectedRetailerId,
          p_invoice_date: invoiceDate,
          p_invoice_type: invoiceMode,
          p_sales_order_id: activeOrderId || null,
          p_status: status,
          p_notes: notes,
          p_items: validItems,
        });

        if (error) {
          setErrorMsg(error.message);
          return;
        }

        const created = Array.isArray(data) ? data[0] : data;
        const createdId = created?.invoice_id as string | undefined;
        const createdNo = created?.invoice_no ?? invoiceNo;

        if (orderId && typeof window !== "undefined" && window.location.pathname === "/billing") {
          window.history.replaceState(null, "", "/billing");
        }

        let snapshotBuiltFromDb = false;
        if (createdId && status === "FINAL") {
          const { data: savedInv } = await supabase
            .from("invoices")
            .select(
              "id, invoice_no, invoice_date, retailer_id, invoice_type, supply_type, subtotal_amount, discount_amount, total_gst_amount, round_off, grand_total, status, notes"
            )
            .eq("id", createdId)
            .maybeSingle();
          if (savedInv) {
            await buildPrintSnapshotFromDb(
              savedInv as Parameters<typeof buildPrintSnapshotFromDb>[0]
            );
            snapshotBuiltFromDb = true;
          }
        }

        if (!snapshotBuiltFromDb) {
          setPrintSnapshot({
            invoiceNo: createdNo,
            invoiceDate,
            invoiceMode,
            status,
            isInterState,
            retailer: selectedRetailer,
            items: rows
              .filter((r) => r.productId && (r.qty > 0 || r.freeQty > 0))
              .map((r) => {
                const prod = productMap.get(r.productId);
                const fefo = fefoBatchByProduct.get(r.productId);
                const gross = r.qty * r.rate;
                const discAmt = gross * (r.discountPercent / 100);
                const taxable = gross - discAmt;
                const gstAmt = taxable * (r.gstPercent / 100);
                return {
                  name: prod?.name ?? r.query,
                  batchNo: fefo?.batch_no ?? "FEFO",
                  hsnCode: r.hsnCode,
                  uomLabel: r.qty === 1 ? "item" : "items",
                  qty: r.qty,
                  freeQty: r.freeQty,
                  rate: r.rate,
                  discountPercent: r.discountPercent,
                  taxable,
                  gstPercent: r.gstPercent,
                  cgst: isInterState ? 0 : gstAmt / 2,
                  sgst: isInterState ? 0 : gstAmt / 2,
                  igst: isInterState ? gstAmt : 0,
                  lineTotal: taxable + gstAmt,
                };
              }),
            hsnBreakdown: computed.hsnBreakdown,
            subtotal: computed.subtotal,
            totalDiscount: computed.totalDiscount,
            totalGst: computed.totalGst,
            roundOff: computed.roundOff,
            grandTotal: computed.grandTotal,
            notes,
          });
        }

        // Refresh next invoice number & batches after commit, and reset draft form for next shop/bill
        const refreshed = await fetchBillingBootstrap(null);
        setInvoiceNo(refreshed.nextInvoiceNo);
        setBatches(refreshed.batches);
        setRetailers(refreshed.retailers);
        setRows([makeEmptyRow()]);
        setNotes("");
        setActiveOrderId(null);
        await loadRecentInvoices();

        setSuccessMsg(
          `Saved ${status === "DRAFT" ? "Draft " : ""}Invoice ${createdNo} with FEFO batch allocation.`
        );

        if (mode === "FINAL_PRINT") {
          setTimeout(() => window.print(), 200);
        }
      } finally {
        setSaving(false);
      }
    },
    [
      saving,
      selectedRetailerId,
      rows,
      supabase,
      invoiceDate,
      invoiceMode,
      activeOrderId,
      orderId,
      notes,
      invoiceNo,
      productMap,
      fefoBatchByProduct,
      isInterState,
      selectedRetailer,
      computed,
      buildPrintSnapshotFromDb,
      loadRecentInvoices,
    ]
  );

  async function handleReprintInvoice(inv: (typeof recentInvoices)[number]) {
    await buildPrintSnapshotFromDb(inv);
    setTimeout(() => window.print(), 200);
  }

  async function handleFinalizeDraft(inv: (typeof recentInvoices)[number]) {
    if (saving) return;
    setErrorMsg(null);
    setSuccessMsg(null);
    setSaving(true);
    try {
      const { data, error } = await supabase.rpc("finalize_draft_invoice", {
        p_invoice_id: inv.id,
      });
      if (error) {
        setErrorMsg(error.message);
        return;
      }
      const fin = Array.isArray(data) ? data[0] : data;
      const finNo = fin?.invoice_no ?? inv.invoice_no;
      setSuccessMsg(`Finalized draft into official GST Invoice ${finNo} with FEFO stock deduction.`);
      await loadRecentInvoices();
      await handleReprintInvoice({ ...inv, invoice_no: finNo, status: "FINAL" });
    } finally {
      setSaving(false);
    }
  }

  async function handleDeleteDraft(inv: (typeof recentInvoices)[number]) {
    if (saving) return;
    if (!window.confirm(`Delete draft ${inv.invoice_no}? Any linked field order will return to Pending.`)) {
      return;
    }
    setErrorMsg(null);
    setSuccessMsg(null);
    setSaving(true);
    try {
      const { error } = await supabase.rpc("delete_draft_invoice", {
        p_invoice_id: inv.id,
      });
      if (error) {
        setErrorMsg(error.message);
        return;
      }
      setSuccessMsg(`Deleted draft ${inv.invoice_no}.`);
      await loadRecentInvoices();
    } finally {
      setSaving(false);
    }
  }

  // Global keyboard shortcuts: Enter (inside table) adds row; Ctrl+S saves final invoice
  useEffect(() => {
    function onKeyDown(e: KeyboardEvent) {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "s") {
        e.preventDefault();
        handleSave("FINAL_PRINT");
      }
    }
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [handleSave]);

  const overCreditLimit =
    selectedRetailer &&
    selectedRetailer.credit_limit > 0 &&
    selectedRetailer.current_balance + computed.grandTotal > selectedRetailer.credit_limit;

  const activePrint: PrintInvoiceSnapshot = printSnapshot ?? {
    invoiceNo,
    invoiceDate,
    invoiceMode,
    status: "FINAL",
    isInterState,
    retailer: selectedRetailer,
    items: rows
      .filter((r) => r.productId && (r.qty > 0 || r.freeQty > 0))
      .map((r) => {
        const prod = productMap.get(r.productId);
        const fefo = fefoBatchByProduct.get(r.productId);
        const gross = r.qty * r.rate;
        const discAmt = gross * (r.discountPercent / 100);
        const taxable = gross - discAmt;
        const gstAmt = taxable * (r.gstPercent / 100);
        return {
          name: prod?.name ?? r.query,
          batchNo: fefo?.batch_no ?? "FEFO",
          hsnCode: r.hsnCode,
          uomLabel: r.qty === 1 ? "item" : "items",
          qty: r.qty,
          freeQty: r.freeQty,
          rate: r.rate,
          discountPercent: r.discountPercent,
          taxable,
          gstPercent: r.gstPercent,
          cgst: isInterState ? 0 : gstAmt / 2,
          sgst: isInterState ? 0 : gstAmt / 2,
          igst: isInterState ? gstAmt : 0,
          lineTotal: taxable + gstAmt,
        };
      }),
    hsnBreakdown: computed.hsnBreakdown,
    subtotal: computed.subtotal,
    totalDiscount: computed.totalDiscount,
    totalGst: computed.totalGst,
    roundOff: computed.roundOff,
    grandTotal: computed.grandTotal,
    notes,
  };

  return (
    <AppLayout hideSearch>
      <main className="flex-1 p-gutter-xl max-w-[1440px] w-full mx-auto flex flex-col gap-gutter-lg print:hidden">
        {/* 1. Invoice Top Bar */}
        <section
          aria-label="Invoice metadata"
          className="flex flex-wrap items-center justify-between gap-gutter-lg"
        >
          <div className="flex flex-wrap items-center gap-gutter-md">
            <h1 className="font-headline text-headline-lg text-on-surface">New GST Invoice</h1>
            <span className="inline-flex items-center px-gutter-md py-gutter-xs rounded-full bg-primary-container text-on-primary-container">
              <span className="font-mono text-mono-md">{invoiceNo}</span>
            </span>
            <span
              className={`inline-flex items-center px-gutter-sm py-gutter-xs rounded-full ${
                isInterState
                  ? "bg-warning-container text-on-warning-container"
                  : "bg-success-container text-on-success-container"
              }`}
            >
              <span className="font-label text-label-sm">
                {isInterState ? "Inter-State (IGST)" : "Intra-State (CGST + SGST)"}
              </span>
            </span>
          </div>

          <div className="flex flex-wrap items-center gap-gutter-md">
            <div className="flex items-center gap-gutter-sm bg-surface border border-outline-subtle rounded px-gutter-md py-gutter-xs">
              <label
                htmlFor="invoice-date"
                className="font-label text-label-md text-on-surface-muted"
              >
                Date
              </label>
              <input
                id="invoice-date"
                type="date"
                value={invoiceDate}
                onChange={(e) => setInvoiceDate(e.target.value)}
                className="border-0 bg-transparent p-0 text-body-md font-body text-on-surface focus:ring-0 tabular-nums"
              />
            </div>

            <div
              role="group"
              aria-label="Invoice tax mode"
              className="inline-flex items-center bg-surface-subtle p-gutter-xs rounded border border-outline-subtle"
            >
              <button
                type="button"
                aria-pressed={invoiceMode === "B2B"}
                onClick={() => setInvoiceMode("B2B")}
                className={`px-gutter-md py-gutter-xs rounded-sm transition-colors duration-state-change ${
                  invoiceMode === "B2B"
                    ? "bg-primary text-on-primary"
                    : "text-on-surface-muted hover:text-on-surface"
                }`}
              >
                <span className="font-label text-label-md">B2B (GSTIN)</span>
              </button>
              <button
                type="button"
                aria-pressed={invoiceMode === "B2C"}
                onClick={() => setInvoiceMode("B2C")}
                className={`px-gutter-md py-gutter-xs rounded-sm transition-colors duration-state-change ${
                  invoiceMode === "B2C"
                    ? "bg-primary text-on-primary"
                    : "text-on-surface-muted hover:text-on-surface"
                }`}
              >
                <span className="font-label text-label-md">B2C</span>
              </button>
            </div>
          </div>
        </section>

        {errorMsg && (
          <div
            role="alert"
            className="bg-danger-container text-on-danger-container px-gutter-lg py-gutter-md rounded-md font-body text-body-sm"
          >
            {errorMsg}
          </div>
        )}
        {successMsg && (
          <div
            role="status"
            className="bg-success-container text-on-success-container px-gutter-lg py-gutter-md rounded-md font-label text-label-md flex items-center gap-gutter-sm"
          >
            <span className="material-symbols-outlined text-[18px]" aria-hidden="true">
              check_circle
            </span>
            <span>{successMsg}</span>
          </div>
        )}

        {/* 2. Customer & Credit Strip */}
        <section
          aria-label="Customer and credit status"
          className="bg-surface border border-outline-subtle rounded-md p-gutter-lg shadow-sm flex flex-wrap items-center justify-between gap-gutter-lg"
        >
          <div className="flex flex-wrap items-center gap-gutter-lg flex-1 min-w-0">
            <div className="flex flex-col gap-gutter-xs min-w-[280px] flex-1 max-w-md">
              <label
                htmlFor="retailer-select"
                className="font-label text-label-sm text-on-surface-muted"
              >
                Retailer / Shop
              </label>
              <div className="relative">
                <span
                  className="material-symbols-outlined text-[18px] text-on-surface-subtle absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none"
                  aria-hidden="true"
                >
                  storefront
                </span>
                <select
                  id="retailer-select"
                  value={selectedRetailerId}
                  onChange={(e) => {
                    const id = e.target.value;
                    setSelectedRetailerId(id);
                    const r = retailers.find((x) => x.id === id);
                    if (r) setInvoiceMode(r.gstin && r.gstin.length === 15 ? "B2B" : "B2C");
                    // Clear previous shop's pre-filled items & order link so orders never bleed across shops
                    setActiveOrderId(null);
                    setRows([makeEmptyRow()]);
                    setNotes("");
                    setErrorMsg(null);
                    setSuccessMsg(null);
                    if (orderId) {
                      router.replace("/billing");
                    }
                  }}
                  className="w-full pl-9 pr-8 py-gutter-sm bg-surface-canvas border border-outline-subtle rounded text-title-sm font-title text-on-surface focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
                >
                  {retailers.length === 0 && <option value="">No retailers configured</option>}
                  {retailers.map((r) => (
                    <option key={r.id} value={r.id}>
                      {r.shop_name} — {r.beat_name}
                    </option>
                  ))}
                </select>
              </div>
            </div>

            <div className="flex flex-wrap items-center gap-gutter-xl">
              <div className="flex flex-col gap-gutter-xs">
                <span className="font-label text-label-sm text-on-surface-subtle">
                  Customer GSTIN
                </span>
                <span className="font-mono text-mono-md text-on-surface">
                  {selectedRetailer?.gstin || "Unregistered (B2C)"}
                </span>
              </div>
              <div className="h-8 w-px bg-outline-subtle hidden sm:block" aria-hidden="true" />
              <div className="flex flex-col gap-gutter-xs">
                <span className="font-label text-label-sm text-on-surface-subtle">Beat</span>
                <span className="font-title text-title-sm text-on-surface">
                  {selectedRetailer?.beat_name ?? "—"}
                </span>
              </div>
            </div>
          </div>

          {selectedRetailer && (
            <div
              role="status"
              className={`inline-flex items-center gap-gutter-sm px-gutter-md py-gutter-sm rounded-full shrink-0 ${
                overCreditLimit || selectedRetailer.is_overdue
                  ? "bg-danger-container text-on-danger-container"
                  : "bg-warning-container text-on-warning-container"
              }`}
            >
              <span className="material-symbols-outlined text-[18px]" aria-hidden="true">
                warning
              </span>
              <span className="font-label text-label-md tabular-nums">
                Balance: {formatINR(selectedRetailer.current_balance, 0)} / Limit:{" "}
                {formatINR(selectedRetailer.credit_limit, 0)}
                {selectedRetailer.is_overdue ? ` · ${selectedRetailer.overdue_days}d overdue` : ""}
              </span>
            </div>
          )}
        </section>

        {/* Pending Field Orders Banner for the Currently Selected Shop */}
        {(() => {
          const shopOrders = pendingOrders.filter((o) => o.retailer_id === selectedRetailerId);
          if (shopOrders.length === 0 || activeOrderId) return null;
          return (
            <section
              aria-label="Pending field orders for selected shop"
              className="bg-primary-container/50 border border-primary/30 rounded-md px-gutter-lg py-gutter-md flex flex-wrap items-center justify-between gap-gutter-md"
            >
              <div className="flex items-center gap-gutter-sm">
                <span className="material-symbols-outlined text-[18px] text-primary" aria-hidden="true">
                  move_to_inbox
                </span>
                <span className="font-body text-body-sm text-on-surface">
                  <strong>{selectedRetailer?.shop_name}</strong> has{" "}
                  <strong>{shopOrders.length}</strong> pending incoming field{" "}
                  {shopOrders.length === 1 ? "order" : "orders"}:
                </span>
              </div>
              <div className="flex flex-wrap items-center gap-gutter-sm">
                {shopOrders.map((ord) => (
                  <button
                    key={ord.id}
                    type="button"
                    onClick={() => {
                      setActiveOrderId(ord.id);
                      setNotes(`Converted from ${ord.order_no}`);
                      const mappedRows: LineRow[] = (ord.items ?? []).map((it) => {
                        const p = products.find((pr) => pr.id === it.product_id);
                        return {
                          uid: it.id || Math.random().toString(36).slice(2, 10),
                          productId: it.product_id,
                          query: p?.name ?? "",
                          hsnCode: p?.hsn_code ?? "",
                          uomUsed: it.uom_used,
                          qty: Number(it.qty || 1),
                          freeQty: Number(it.free_qty || 0),
                          rate: Number(it.unit_rate || p?.selling_rate || 0),
                          discountPercent: Number(it.discount_percent || 0),
                          gstPercent: Number(p?.gst_percent ?? 18),
                        };
                      });
                      setRows(mappedRows.length > 0 ? mappedRows : [makeEmptyRow()]);
                    }}
                    className="inline-flex items-center gap-gutter-xs bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-xs rounded font-label text-label-sm transition-colors duration-state-change"
                  >
                    <span>Load {ord.order_no}</span>
                    <span className="opacity-85 tabular-nums">({formatINR(ord.subtotal_amount, 0)})</span>
                  </button>
                ))}
              </div>
            </section>
          );
        })()}

        {/* 3. Main Line-Item Data Grid */}
        <section
          aria-label="Invoice line items"
          className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-visible flex flex-col"
        >
          <div className="px-gutter-lg py-gutter-md border-b border-outline-subtle flex items-center justify-between gap-gutter-md bg-surface">
            <div className="flex items-center gap-gutter-sm">
              <h2 className="font-title text-title-sm text-on-surface">Line Items</h2>
              <span className="font-body text-body-sm text-on-surface-subtle">
                Tab across cells · Press Enter to add row
              </span>
            </div>
            <span className="font-label text-label-sm text-primary">
              Auto-FEFO Batch Allocation Active
            </span>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th scope="col" className="px-gutter-sm py-gutter-sm w-7">
                    <span className="font-label text-label-sm text-on-surface-muted">#</span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm min-w-[200px]">
                    <span className="font-label text-label-sm text-on-surface-muted">
                      Product / SKU Search
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm w-32">
                    <span className="font-label text-label-sm text-on-surface-muted">Batch</span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm w-16">
                    <span className="font-label text-label-sm text-on-surface-muted">HSN</span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm w-20 text-right">
                    <span className="font-label text-label-sm text-on-surface-muted">Items</span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm w-14 text-right">
                    <span className="font-label text-label-sm text-on-surface-muted">Free</span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm w-24 text-right">
                    <span className="font-label text-label-sm text-on-surface-muted">Rate (₹)</span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm w-14 text-right">
                    <span className="font-label text-label-sm text-on-surface-muted">Disc%</span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm w-16 text-right">
                    <span className="font-label text-label-sm text-on-surface-muted">GST %</span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm w-28 text-right">
                    <span className="font-label text-label-sm text-on-surface-muted">
                      Line Total
                    </span>
                  </th>
                  <th scope="col" className="px-gutter-xs py-gutter-sm w-9 text-center">
                    <span className="sr-only">Delete</span>
                  </th>
                </tr>
              </thead>
              <tbody
                className="divide-y divide-outline-subtle"
                onKeyDown={(e) => {
                  if (e.key === "Enter" && (e.target as HTMLElement).tagName !== "BUTTON") {
                    e.preventDefault();
                    addRow();
                  }
                }}
              >
                {rows.map((row, idx) => {
                  const fefo = row.productId ? fefoBatchByProduct.get(row.productId) : undefined;
                  const matches =
                    openDropdownUid === row.uid
                      ? products
                          .filter((p) => {
                            const q = row.query.trim().toLowerCase();
                            if (!q) return true;
                            return (
                              p.name.toLowerCase().includes(q) ||
                              (p.sku_code ?? "").toLowerCase().includes(q) ||
                              p.hsn_code.toLowerCase().includes(q) ||
                              (p.brand?.name ?? "").toLowerCase().includes(q)
                            );
                          })
                          .slice(0, 8)
                      : [];

                  return (
                    <tr
                      key={row.uid}
                      className="hover:bg-surface-canvas transition-colors duration-state-change"
                    >
                      <td className="px-gutter-sm py-gutter-sm">
                        <span className="font-mono text-mono-sm text-on-surface-subtle tabular-nums">
                          {idx + 1}
                        </span>
                      </td>
                      <td className="px-gutter-xs py-gutter-sm relative">
                        <input
                          ref={(el) => {
                            skuInputRefs.current[row.uid] = el;
                          }}
                          type="text"
                          value={row.query}
                          placeholder={loading ? "Loading SKUs..." : "Search SKU or product..."}
                          onFocus={() => setOpenDropdownUid(row.uid)}
                          onBlur={() => setTimeout(() => setOpenDropdownUid(null), 160)}
                          onChange={(e) => {
                            updateRow(row.uid, { query: e.target.value, productId: "" });
                            setOpenDropdownUid(row.uid);
                          }}
                          className="w-full px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded-sm text-body-sm font-body text-on-surface focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
                        />
                        {openDropdownUid === row.uid && matches.length > 0 && (
                          <div className="absolute left-0 top-full z-30 mt-1 w-80 max-h-60 overflow-y-auto bg-surface border border-outline rounded-md shadow-lg divide-y divide-outline-subtle">
                            {matches.map((p) => {
                              const b = fefoBatchByProduct.get(p.id);
                              return (
                                <button
                                  key={p.id}
                                  type="button"
                                  onMouseDown={(e) => {
                                    e.preventDefault();
                                    selectProductForRow(row.uid, p);
                                  }}
                                  className="w-full text-left px-gutter-md py-gutter-sm hover:bg-surface-subtle flex items-center justify-between gap-gutter-sm"
                                >
                                  <div className="min-w-0">
                                    <p className="font-title text-title-sm text-on-surface truncate">
                                      {p.name}
                                    </p>
                                    <p className="font-body text-body-sm text-on-surface-subtle">
                                      {p.brand?.name} · HSN {p.hsn_code} · {p.gst_percent}%
                                    </p>
                                  </div>
                                  <div className="text-right shrink-0">
                                    <p className="font-mono text-mono-sm text-primary tabular-nums">
                                      {formatINR(p.selling_rate)}
                                    </p>
                                    <p className="font-body text-body-sm text-on-surface-subtle">
                                      {b ? `Stock: ${b.qty_available_base} items` : "No Stock"}
                                    </p>
                                  </div>
                                </button>
                              );
                            })}
                          </div>
                        )}
                      </td>
                      <td className="px-gutter-xs py-gutter-sm">
                        <div className="flex flex-col gap-0.5">
                          <span className="font-mono text-mono-sm text-on-surface">
                            {fefo ? fefo.batch_no : row.productId ? "NO STOCK" : "—"}
                          </span>
                          {fefo && (
                            <span className="inline-flex self-start items-center px-gutter-xs rounded-sm bg-primary-container text-on-primary-container">
                              <span className="font-label text-label-sm">Auto-FEFO</span>
                            </span>
                          )}
                        </div>
                      </td>
                      <td className="px-gutter-xs py-gutter-sm">
                        <input
                          type="text"
                          value={row.hsnCode}
                          onChange={(e) => updateRow(row.uid, { hsnCode: e.target.value })}
                          className="w-16 px-gutter-xs py-gutter-xs bg-surface-canvas border border-outline-subtle rounded-sm text-mono-sm font-mono text-on-surface focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
                        />
                      </td>
                      <td className="px-gutter-xs py-gutter-sm">
                        <input
                          type="number"
                          min={0}
                          value={row.qty}
                          onChange={(e) =>
                            updateRow(row.uid, { qty: Math.max(0, Number(e.target.value)) })
                          }
                          className="w-20 text-right px-gutter-xs py-gutter-xs bg-surface-canvas border border-outline-subtle rounded-sm text-body-sm font-body text-on-surface tabular-nums focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
                        />
                      </td>
                      <td className="px-gutter-xs py-gutter-sm">
                        <input
                          type="number"
                          min={0}
                          value={row.freeQty}
                          onChange={(e) =>
                            updateRow(row.uid, { freeQty: Math.max(0, Number(e.target.value)) })
                          }
                          className="w-14 text-right px-gutter-xs py-gutter-xs bg-surface-canvas border border-outline-subtle rounded-sm text-body-sm font-body text-on-surface tabular-nums focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
                        />
                      </td>
                      <td className="px-gutter-xs py-gutter-sm">
                        <input
                          type="number"
                          min={0}
                          step="0.01"
                          value={row.rate}
                          onChange={(e) =>
                            updateRow(row.uid, { rate: Math.max(0, Number(e.target.value)) })
                          }
                          className="w-24 text-right px-gutter-xs py-gutter-xs bg-surface-canvas border border-outline-subtle rounded-sm text-body-sm font-body text-on-surface tabular-nums focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
                        />
                      </td>
                      <td className="px-gutter-xs py-gutter-sm">
                        <input
                          type="number"
                          min={0}
                          max={100}
                          step="0.5"
                          value={row.discountPercent}
                          onChange={(e) =>
                            updateRow(row.uid, {
                              discountPercent: Math.min(100, Math.max(0, Number(e.target.value))),
                            })
                          }
                          className="w-14 text-right px-gutter-xs py-gutter-xs bg-surface-canvas border border-outline-subtle rounded-sm text-body-sm font-body text-on-surface tabular-nums focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
                        />
                      </td>
                      <td className="px-gutter-xs py-gutter-sm">
                        <select
                          value={row.gstPercent}
                          onChange={(e) =>
                            updateRow(row.uid, { gstPercent: Number(e.target.value) })
                          }
                          className="w-16 text-right px-gutter-xs py-gutter-xs bg-surface-canvas border border-outline-subtle rounded-sm text-body-sm font-body text-on-surface tabular-nums focus:bg-surface focus:border-primary focus:ring-1 focus:ring-primary focus:outline-none"
                        >
                          <option value={0}>0%</option>
                          <option value={5}>5%</option>
                          <option value={12}>12%</option>
                          <option value={18}>18%</option>
                          <option value={28}>28%</option>
                        </select>
                      </td>
                      <td className="px-gutter-xs py-gutter-sm text-right">
                        <span className="font-label text-label-md text-on-surface tabular-nums">
                          {formatINR(computed.rowTotals.get(row.uid) ?? 0)}
                        </span>
                      </td>
                      <td className="px-gutter-xs py-gutter-sm text-center">
                        <button
                          type="button"
                          onClick={() => removeRow(row.uid)}
                          aria-label={`Delete row ${idx + 1}`}
                          className="w-7 h-7 rounded inline-flex items-center justify-center text-on-surface-subtle hover:text-danger hover:bg-danger-container transition-colors duration-state-change"
                        >
                          <span className="material-symbols-outlined text-[18px]" aria-hidden="true">
                            delete
                          </span>
                        </button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>

          <div className="px-gutter-lg py-gutter-md bg-surface-canvas border-t border-outline-subtle flex items-center justify-between">
            <button
              type="button"
              onClick={addRow}
              className="inline-flex items-center gap-gutter-sm px-gutter-md py-gutter-sm rounded bg-surface border border-outline-subtle hover:border-primary text-primary transition-colors duration-state-change focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
            >
              <span className="material-symbols-outlined text-[18px]" aria-hidden="true">
                add
              </span>
              <span className="font-label text-label-md">+ Add Row (Enter)</span>
            </button>
            <span className="font-body text-body-sm text-on-surface-subtle tabular-nums">
              {computed.activeItemCount} line items · {computed.freeUnits} free scheme units
            </span>
          </div>
        </section>

        {/* 4. Bottom Split Section: HSN Tax Breakdown + Totals Card */}
        <section
          aria-label="Tax breakdown and invoice totals"
          className="grid grid-cols-1 lg:grid-cols-12 gap-gutter-xl items-stretch"
        >
          <article className="lg:col-span-7 h-full bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden flex flex-col">
            <header className="px-gutter-lg py-gutter-md border-b border-outline-subtle flex items-center justify-between">
              <h2 className="font-title text-title-sm text-on-surface">HSN-wise Tax Breakdown</h2>
              <span className="font-body text-body-sm text-on-surface-subtle">
                {isInterState ? "IGST Applied" : "CGST + SGST Split"}
              </span>
            </header>
            <div className="overflow-x-auto flex-1">
              <table className="w-full text-left border-collapse">
                <thead className="bg-surface-subtle border-b border-outline-subtle">
                  <tr>
                    <th scope="col" className="px-gutter-lg py-gutter-sm">
                      <span className="font-label text-label-sm text-on-surface-muted">HSN</span>
                    </th>
                    <th scope="col" className="px-gutter-lg py-gutter-sm text-right">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        Taxable Value
                      </span>
                    </th>
                    {isInterState ? (
                      <th scope="col" className="px-gutter-lg py-gutter-sm text-right">
                        <span className="font-label text-label-sm text-on-surface-muted">IGST</span>
                      </th>
                    ) : (
                      <>
                        <th scope="col" className="px-gutter-lg py-gutter-sm text-right">
                          <span className="font-label text-label-sm text-on-surface-muted">
                            CGST
                          </span>
                        </th>
                        <th scope="col" className="px-gutter-lg py-gutter-sm text-right">
                          <span className="font-label text-label-sm text-on-surface-muted">
                            SGST
                          </span>
                        </th>
                      </>
                    )}
                    <th scope="col" className="px-gutter-lg py-gutter-sm text-right">
                      <span className="font-label text-label-sm text-on-surface-muted">
                        Total Tax
                      </span>
                    </th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-outline-subtle">
                  {computed.hsnBreakdown.length === 0 ? (
                    <tr>
                      <td
                        colSpan={isInterState ? 4 : 5}
                        className="px-gutter-lg py-gutter-lg text-center font-body text-body-sm text-on-surface-subtle"
                      >
                        Select products above to view HSN-wise tax summary.
                      </td>
                    </tr>
                  ) : (
                    computed.hsnBreakdown.map((h) => (
                      <tr key={h.hsn}>
                        <td className="px-gutter-lg py-gutter-sm">
                          <span className="font-mono text-mono-sm text-on-surface">{h.hsn}</span>
                        </td>
                        <td className="px-gutter-lg py-gutter-sm text-right">
                          <span className="font-body text-body-sm text-on-surface tabular-nums">
                            {formatINR(h.taxable)}
                          </span>
                        </td>
                        {isInterState ? (
                          <td className="px-gutter-lg py-gutter-sm text-right">
                            <span className="font-body text-body-sm text-on-surface-muted tabular-nums">
                              {formatINR(h.igst)}
                            </span>
                          </td>
                        ) : (
                          <>
                            <td className="px-gutter-lg py-gutter-sm text-right">
                              <span className="font-body text-body-sm text-on-surface-muted tabular-nums">
                                {formatINR(h.cgst)}
                              </span>
                            </td>
                            <td className="px-gutter-lg py-gutter-sm text-right">
                              <span className="font-body text-body-sm text-on-surface-muted tabular-nums">
                                {formatINR(h.sgst)}
                              </span>
                            </td>
                          </>
                        )}
                        <td className="px-gutter-lg py-gutter-sm text-right">
                          <span className="font-label text-label-md text-on-surface tabular-nums">
                            {formatINR(h.totalTax)}
                          </span>
                        </td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </article>

          <article className="lg:col-span-5 h-full bg-surface border border-outline-subtle rounded-md p-gutter-xl shadow-sm flex flex-col justify-between gap-gutter-md">
            <div className="flex flex-col gap-gutter-sm">
              <div className="flex items-center justify-between">
                <span className="font-body text-body-md text-on-surface-muted">Subtotal</span>
                <span className="font-label text-label-lg text-on-surface tabular-nums">
                  {formatINR(computed.subtotal)}
                </span>
              </div>
              <div className="flex items-center justify-between">
                <span className="font-body text-body-md text-on-surface-muted">
                  Total Discount
                </span>
                <span className="font-label text-label-lg text-on-success-container tabular-nums">
                  -{formatINR(computed.totalDiscount)}
                </span>
              </div>
              <div className="flex items-center justify-between">
                <span className="font-body text-body-md text-on-surface-muted">Total GST</span>
                <span className="font-label text-label-lg text-on-surface tabular-nums">
                  {formatINR(computed.totalGst)}
                </span>
              </div>
              <div className="flex items-center justify-between">
                <span className="font-body text-body-md text-on-surface-muted">Round Off</span>
                <span className="font-label text-label-lg text-on-surface-muted tabular-nums">
                  {computed.roundOff >= 0 ? "+" : "-"}
                  {formatINR(Math.abs(computed.roundOff))}
                </span>
              </div>
            </div>

            <div className="pt-gutter-md border-t border-outline-subtle flex items-baseline justify-between">
              <span className="font-title text-title-md text-on-surface">Grand Total (₹)</span>
              <span className="font-headline text-headline-lg text-primary tabular-nums">
                {formatINR(computed.grandTotal)}
              </span>
            </div>
          </article>
        </section>

        {/* 5. Footer Action Bar */}
        <footer className="bg-surface border border-outline-subtle rounded-md px-gutter-xl py-gutter-lg shadow-sm flex flex-wrap items-center justify-between gap-gutter-md print:hidden">
          <div className="flex items-center gap-gutter-sm">
            <span className="material-symbols-outlined text-[18px] text-on-surface-subtle" aria-hidden="true">
              keyboard
            </span>
            <span className="font-body text-body-sm text-on-surface-subtle">
              Press Enter to add a new line item · Ctrl+S to save
            </span>
          </div>

          <div className="flex flex-wrap items-center gap-gutter-md">
            <button
              type="button"
              disabled={saving}
              onClick={() => handleSave("DRAFT")}
              className="inline-flex items-center justify-center gap-gutter-sm bg-surface hover:bg-surface-subtle text-on-surface border border-outline-subtle px-gutter-lg py-gutter-sm rounded transition-colors duration-state-change focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:opacity-60"
            >
              <span className="font-label text-label-md">Save Draft</span>
            </button>

            <button
              type="button"
              disabled={saving}
              onClick={() => handleSave("FINAL_PRINT")}
              className="inline-flex items-center justify-center gap-gutter-sm bg-primary hover:bg-primary-hover text-on-primary px-gutter-lg py-gutter-sm rounded transition-colors duration-state-change ease-state-change focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:opacity-60"
            >
              <span className="material-symbols-outlined text-[18px]" aria-hidden="true">
                print
              </span>
              <span className="font-label text-label-md">
                {saving ? "Saving..." : "Save & Print A4/A5"}
              </span>
            </button>
          </div>
        </footer>

        {/* 6. Recent GST Invoices Register */}
        <section
          aria-label="Recent GST Invoices"
          className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden"
        >
          <div className="px-gutter-lg py-gutter-md border-b border-outline-subtle flex items-center justify-between">
            <div>
              <h2 className="font-title text-title-md text-on-surface">Recent GST Invoices</h2>
              <p className="font-body text-body-sm text-on-surface-subtle">
                Sequential financial-year GST bills with FEFO batch deductions
              </p>
            </div>
            <span className="font-label text-label-sm text-primary tabular-nums">
              {recentInvoices.length} recent bills
            </span>
          </div>
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Invoice #
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Date
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Retailer
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Type / Tax
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-on-surface-muted text-right">
                    GST (₹)
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-on-surface-muted text-right">
                    Grand Total
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-on-surface-muted">
                    Status
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-on-surface-muted text-right">
                    Action
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {recentInvoices.length === 0 ? (
                  <tr>
                    <td colSpan={8} className="px-gutter-md py-gutter-lg text-center text-body-sm">
                      No GST invoices saved yet.
                    </td>
                  </tr>
                ) : (
                  recentInvoices.map((inv) => (
                    <tr key={inv.id} className="hover:bg-surface-canvas">
                      <td className="px-gutter-md py-gutter-sm font-mono text-mono-sm text-on-surface">
                        {inv.invoice_no}
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-body-sm tabular-nums">
                        {formatDateIN(inv.invoice_date)}
                      </td>
                      <td className="px-gutter-md py-gutter-sm">
                        <div className="font-title text-title-sm text-on-surface">
                          {inv.retailer?.shop_name ?? "—"}
                        </div>
                        <div className="font-mono text-mono-sm text-on-surface-subtle">
                          {inv.retailer?.gstin || "B2C"}
                        </div>
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-body-sm">
                        {inv.invoice_type} ·{" "}
                        {inv.supply_type === "INTER_STATE" ? "IGST" : "CGST+SGST"}
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right tabular-nums text-body-sm">
                        {formatINR(inv.total_gst_amount)}
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right tabular-nums font-label text-label-md">
                        {formatINR(inv.grand_total)}
                      </td>
                      <td className="px-gutter-md py-gutter-sm">
                        <span
                          className={`inline-flex px-gutter-sm py-0.5 rounded-full font-label text-label-sm ${
                            inv.status === "DRAFT"
                              ? "bg-warning-container text-on-warning-container"
                              : "bg-success-container text-on-success-container"
                          }`}
                        >
                          {inv.status}
                        </span>
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right">
                        <div className="inline-flex items-center gap-gutter-xs">
                          {inv.status === "DRAFT" && (
                            <>
                              <button
                                type="button"
                                disabled={saving}
                                onClick={() => handleFinalizeDraft(inv)}
                                className="inline-flex items-center gap-1 px-gutter-sm py-gutter-xs rounded bg-primary hover:bg-primary-hover text-on-primary font-label text-label-sm disabled:opacity-60"
                              >
                                Finalize &amp; Print
                              </button>
                              <button
                                type="button"
                                disabled={saving}
                                onClick={() => handleDeleteDraft(inv)}
                                className="inline-flex items-center px-gutter-sm py-gutter-xs rounded border border-danger/30 text-danger hover:bg-danger-container font-label text-label-sm disabled:opacity-60"
                              >
                                Delete
                              </button>
                            </>
                          )}
                          <button
                            type="button"
                            onClick={() => handleReprintInvoice(inv)}
                            className="inline-flex items-center gap-1 px-gutter-sm py-gutter-xs rounded border border-outline-subtle hover:bg-surface-subtle font-label text-label-sm text-primary"
                          >
                            <span className="material-symbols-outlined text-[16px]" aria-hidden="true">
                              print
                            </span>
                            <span>Print A4/A5</span>
                          </button>
                        </div>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </section>
      </main>

      {/* Clean A4/A5 Print-Ready GST Tax Invoice */}
      <section
        aria-label="Printable GST Invoice"
        className="hidden print:block bg-white text-on-surface p-2 text-[11px] leading-snug"
      >
        <div className="border border-slate-400">
          {/* Header */}
          <div className="flex justify-between items-start border-b border-slate-400 p-3">
            <div>
              <h1 className="text-[16px] font-bold uppercase tracking-tight">
                {company?.company_name || "Distributor"}
              </h1>
              {company?.address && <p className="text-slate-700 mt-0.5">{company.address}</p>}
              <p className="text-slate-700 mt-0.5">
                GSTIN: <span className="font-mono font-semibold">{company?.gstin || "—"}</span>
                {company?.state_code ? ` · State Code: ${company.state_code}` : ""}
              </p>
              {(company?.phone || company?.email) && (
                <p className="text-slate-700">
                  {[company.phone, company.email].filter(Boolean).join(" · ")}
                </p>
              )}
            </div>
            <div className="text-right">
              <div className="text-[14px] font-bold uppercase">
                {activePrint.status === "DRAFT" ? "DRAFT PROFORMA" : "TAX INVOICE"}
              </div>
              <div className="font-mono font-semibold text-[12px] mt-0.5">
                {activePrint.invoiceNo}
              </div>
              <div className="mt-0.5">Date: {formatDateIN(activePrint.invoiceDate)}</div>
              <div>
                Type: {activePrint.invoiceMode} ·{" "}
                {activePrint.isInterState ? "Inter-State (IGST)" : "Intra-State (CGST+SGST)"}
              </div>
            </div>
          </div>

          {/* Billed To */}
          <div className="grid grid-cols-2 border-b border-slate-400">
            <div className="p-3 border-r border-slate-400">
              <div className="text-[10px] font-bold uppercase text-slate-600">Billed To</div>
              <div className="font-bold text-[12px] mt-0.5">
                {activePrint.retailer?.shop_name || "—"}
              </div>
              {activePrint.retailer?.owner_name && (
                <div>Attn: {activePrint.retailer.owner_name}</div>
              )}
              {activePrint.retailer?.address && <div>{activePrint.retailer.address}</div>}
              <div>
                Phone: {activePrint.retailer?.phone || "—"} · Beat:{" "}
                {activePrint.retailer?.beat_name || "—"}
              </div>
            </div>
            <div className="p-3">
              <div className="text-[10px] font-bold uppercase text-slate-600">
                Customer Tax &amp; Supply Details
              </div>
              <div className="mt-0.5">
                Customer GSTIN:{" "}
                <span className="font-mono font-semibold">
                  {activePrint.retailer?.gstin || "Unregistered (B2C)"}
                </span>
              </div>
              <div>
                Place of Supply: State Code{" "}
                {activePrint.retailer?.state_code || company?.state_code || "—"}
              </div>
              {activePrint.notes && <div className="mt-1">Remarks: {activePrint.notes}</div>}
            </div>
          </div>

          {/* Itemized Table */}
          <table className="w-full border-collapse text-left">
            <thead>
              <tr className="bg-slate-100 border-b border-slate-400">
                <th className="py-1.5 px-2 border-r border-slate-300 w-7">#</th>
                <th className="py-1.5 px-2 border-r border-slate-300">Item Description</th>
                <th className="py-1.5 px-2 border-r border-slate-300">HSN</th>
                <th className="py-1.5 px-2 border-r border-slate-300">Batch</th>
                <th className="py-1.5 px-2 border-r border-slate-300 text-right">Qty</th>
                <th className="py-1.5 px-2 border-r border-slate-300 text-right">Free</th>
                <th className="py-1.5 px-2 border-r border-slate-300 text-right">Rate</th>
                <th className="py-1.5 px-2 border-r border-slate-300 text-right">Disc%</th>
                <th className="py-1.5 px-2 border-r border-slate-300 text-right">Taxable</th>
                <th className="py-1.5 px-2 border-r border-slate-300 text-right">GST%</th>
                <th className="py-1.5 px-2 text-right">Amount (₹)</th>
              </tr>
            </thead>
            <tbody>
              {activePrint.items.map((it, idx) => (
                <tr key={idx} className="border-b border-slate-300">
                  <td className="py-1.5 px-2 border-r border-slate-300 tabular-nums">{idx + 1}</td>
                  <td className="py-1.5 px-2 border-r border-slate-300 font-medium">{it.name}</td>
                  <td className="py-1.5 px-2 border-r border-slate-300 font-mono">{it.hsnCode}</td>
                  <td className="py-1.5 px-2 border-r border-slate-300 font-mono">{it.batchNo}</td>
                  <td className="py-1.5 px-2 border-r border-slate-300 text-right tabular-nums">
                    {it.qty} {it.uomLabel}
                  </td>
                  <td className="py-1.5 px-2 border-r border-slate-300 text-right tabular-nums">
                    {it.freeQty}
                  </td>
                  <td className="py-1.5 px-2 border-r border-slate-300 text-right tabular-nums">
                    {formatINR(it.rate)}
                  </td>
                  <td className="py-1.5 px-2 border-r border-slate-300 text-right tabular-nums">
                    {it.discountPercent}%
                  </td>
                  <td className="py-1.5 px-2 border-r border-slate-300 text-right tabular-nums">
                    {formatINR(it.taxable)}
                  </td>
                  <td className="py-1.5 px-2 border-r border-slate-300 text-right tabular-nums">
                    {it.gstPercent}%
                  </td>
                  <td className="py-1.5 px-2 text-right font-semibold tabular-nums">
                    {formatINR(it.lineTotal)}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>

          {/* HSN Tax Summary + Totals */}
          <div className="grid grid-cols-12 border-t border-slate-400">
            <div className="col-span-7 border-r border-slate-400 p-2">
              <div className="text-[10px] font-bold uppercase mb-1">HSN-Wise Tax Summary</div>
              <table className="w-full border-collapse text-left">
                <thead>
                  <tr className="border-b border-slate-300 bg-slate-50">
                    <th className="py-1 px-1.5">HSN</th>
                    <th className="py-1 px-1.5 text-right">Taxable</th>
                    {activePrint.isInterState ? (
                      <th className="py-1 px-1.5 text-right">IGST</th>
                    ) : (
                      <>
                        <th className="py-1 px-1.5 text-right">CGST</th>
                        <th className="py-1 px-1.5 text-right">SGST</th>
                      </>
                    )}
                    <th className="py-1 px-1.5 text-right">Total Tax</th>
                  </tr>
                </thead>
                <tbody>
                  {activePrint.hsnBreakdown.map((h) => (
                    <tr key={h.hsn} className="border-b border-slate-200">
                      <td className="py-1 px-1.5 font-mono">{h.hsn}</td>
                      <td className="py-1 px-1.5 text-right tabular-nums">
                        {formatINR(h.taxable)}
                      </td>
                      {activePrint.isInterState ? (
                        <td className="py-1 px-1.5 text-right tabular-nums">
                          {formatINR(h.igst)}
                        </td>
                      ) : (
                        <>
                          <td className="py-1 px-1.5 text-right tabular-nums">
                            {formatINR(h.cgst)}
                          </td>
                          <td className="py-1 px-1.5 text-right tabular-nums">
                            {formatINR(h.sgst)}
                          </td>
                        </>
                      )}
                      <td className="py-1 px-1.5 text-right font-semibold tabular-nums">
                        {formatINR(h.totalTax)}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>

            <div className="col-span-5 p-3 flex flex-col justify-between">
              <div className="space-y-1">
                <div className="flex justify-between">
                  <span>Subtotal</span>
                  <span className="tabular-nums">{formatINR(activePrint.subtotal)}</span>
                </div>
                <div className="flex justify-between">
                  <span>Discount</span>
                  <span className="tabular-nums">-{formatINR(activePrint.totalDiscount)}</span>
                </div>
                <div className="flex justify-between">
                  <span>Total GST</span>
                  <span className="tabular-nums">{formatINR(activePrint.totalGst)}</span>
                </div>
                <div className="flex justify-between">
                  <span>Round Off</span>
                  <span className="tabular-nums">
                    {activePrint.roundOff >= 0 ? "+" : "-"}
                    {formatINR(Math.abs(activePrint.roundOff))}
                  </span>
                </div>
              </div>
              <div className="border-t border-slate-400 pt-2 mt-2 flex justify-between items-baseline text-[13px] font-bold">
                <span>Grand Total</span>
                <span className="tabular-nums">{formatINR(activePrint.grandTotal)}</span>
              </div>
            </div>
          </div>

          {/* Declaration & Signatory */}
          <div className="grid grid-cols-2 border-t border-slate-400 p-3 text-[10px]">
            <div>
              <div className="font-bold">Declaration:</div>
              <p className="text-slate-600">
                We declare that this invoice shows the actual price of the goods described and that
                all particulars are true and correct. Goods once sold will not be taken back.
              </p>
            </div>
            <div className="text-right flex flex-col justify-between">
              <div className="font-bold">For {company?.company_name || "Distributor"}</div>
              <div className="mt-6 border-t border-slate-400 inline-block pt-1 ml-auto px-4">
                Authorised Signatory
              </div>
            </div>
          </div>
        </div>
      </section>
    </AppLayout>
  );
}

export default function BillingPage() {
  return (
    <Suspense
      fallback={
        <AppLayout>
          <div className="p-gutter-xl font-body text-body-md text-on-surface-muted">
            Loading GST Billing workspace...
          </div>
        </AppLayout>
      }
    >
      <BillingWorkspace />
    </Suspense>
  );
}
