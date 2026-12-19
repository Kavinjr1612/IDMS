"use client";

import React, { useEffect, useMemo, useState } from "react";
import { AppLayout } from "@/components/AppLayout";
import { createClient } from "@/lib/supabase/client";
import { formatINR } from "@/lib/format";

interface HsnRow {
  tax_month: string;
  hsn_code: string;
  uqc: string;
  total_qty: number;
  total_value: number;
  taxable_value: number;
  cgst_amount: number;
  sgst_amount: number;
  igst_amount: number;
  gst_percent: number;
}

export default function ReportsPage() {
  const supabase = useMemo(() => createClient(), []);
  const [rows, setRows] = useState<HsnRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [searchQuery, setSearchQuery] = useState("");
  const [ownerProfit, setOwnerProfit] = useState<{ revenue: number; profit: number } | null>(null);

  useEffect(() => {
    let active = true;
    async function load() {
      setLoading(true);
      const [hsnRes, profitRes] = await Promise.all([
        supabase.from("gstr1_hsn_summary_view").select("*").order("tax_month", { ascending: false }),
        supabase.from("invoice_item_costs").select("cogs_amount, gross_profit"),
      ]);
      if (!active) return;
      setRows((hsnRes.data as HsnRow[] | null) ?? []);
      if (!profitRes.error && profitRes.data) {
        const profit = profitRes.data.reduce((s, r) => s + Number(r.gross_profit || 0), 0);
        const cogs = profitRes.data.reduce((s, r) => s + Number(r.cogs_amount || 0), 0);
        setOwnerProfit({ revenue: cogs + profit, profit });
      }
      setLoading(false);
    }
    load();
    return () => {
      active = false;
    };
  }, [supabase]);

  const filteredRows = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q) return rows;
    return rows.filter(
      (r) =>
        r.hsn_code.toLowerCase().includes(q) ||
        r.tax_month.toLowerCase().includes(q) ||
        String(r.gst_percent).includes(q)
    );
  }, [rows, searchQuery]);

  function escapeCsvCell(val: string | number): string {
    const str = String(val ?? "");
    const safe = /^[=+\-@\t\r]/.test(str) ? `'${str}` : str;
    return /[",\n\r]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe;
  }

  function exportCsv() {
    const header = [
      "Month",
      "HSN",
      "UQC",
      "TotalQty",
      "TotalValue",
      "TaxableValue",
      "CGST",
      "SGST",
      "IGST",
      "RatePct",
    ];
    const lines = [
      header.join(","),
      ...filteredRows.map((r) =>
        [
          r.tax_month,
          r.hsn_code,
          r.uqc,
          r.total_qty,
          r.total_value,
          r.taxable_value,
          r.cgst_amount,
          r.sgst_amount,
          r.igst_amount,
          r.gst_percent,
        ]
          .map(escapeCsvCell)
          .join(",")
      ),
    ];
    const blob = new Blob([lines.join("\n")], { type: "text/csv;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `gstr1-hsn-summary-${new Date().toISOString().slice(0, 10)}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  }

  return (
    <AppLayout
      searchQuery={searchQuery}
      onSearchChange={setSearchQuery}
      searchPlaceholder="Filter HSN Code, Month, or GST %..."
    >
      <main className="flex-1 p-gutter-xl max-w-[1440px] w-full mx-auto flex flex-col gap-gutter-lg">
        <div className="flex flex-wrap items-center justify-between gap-gutter-md">
          <div>
            <h1 className="font-headline text-headline-lg text-on-surface">
              Reports &amp; GSTR-1 HSN Summary
            </h1>
            <p className="font-body text-body-md text-on-surface-muted">
              Monthly HSN tax registers ready for GST portal filing
            </p>
          </div>
          <button
            type="button"
            onClick={exportCsv}
            className="inline-flex items-center gap-gutter-xs bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-sm rounded font-label text-label-md"
          >
            Export GSTR-1 CSV
          </button>
        </div>

        {ownerProfit && (
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-gutter-lg">
            <article className="bg-surface border border-outline-subtle rounded-md p-gutter-lg">
              <span className="font-label text-label-sm text-on-surface-muted">
                Owner Taxable Revenue
              </span>
              <p className="font-headline text-headline-md text-on-surface tabular-nums mt-1">
                {formatINR(ownerProfit.revenue)}
              </p>
            </article>
            <article className="bg-surface border border-outline-subtle rounded-md p-gutter-lg">
              <span className="font-label text-label-sm text-on-surface-muted">
                Owner Gross Profit Margin
              </span>
              <p className="font-headline text-headline-md text-success tabular-nums mt-1">
                {formatINR(ownerProfit.profit)}
              </p>
            </article>
          </div>
        )}

        <section className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden">
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm">Month</th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm">HSN</th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                    GST %
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                    Qty
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                    Taxable
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                    CGST
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                    SGST
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                    IGST
                  </th>
                  <th className="px-gutter-md py-gutter-sm font-label text-label-sm text-right">
                    Total
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {filteredRows.length === 0 ? (
                  <tr>
                    <td colSpan={9} className="px-gutter-md py-gutter-xl text-center text-body-sm">
                      {loading ? "Loading GSTR-1 summary..." : "No finalized GST invoices yet."}
                    </td>
                  </tr>
                ) : (
                  filteredRows.map((r, i) => (
                    <tr key={`${r.tax_month}-${r.hsn_code}-${i}`} className="hover:bg-surface-canvas">
                      <td className="px-gutter-md py-gutter-sm text-body-sm">{r.tax_month}</td>
                      <td className="px-gutter-md py-gutter-sm font-mono text-mono-sm">
                        {r.hsn_code}
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right text-body-sm">
                        {r.gst_percent}%
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right tabular-nums text-body-sm">
                        {r.total_qty}
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right tabular-nums text-body-sm">
                        {formatINR(r.taxable_value)}
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right tabular-nums text-body-sm">
                        {formatINR(r.cgst_amount)}
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right tabular-nums text-body-sm">
                        {formatINR(r.sgst_amount)}
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right tabular-nums text-body-sm">
                        {formatINR(r.igst_amount)}
                      </td>
                      <td className="px-gutter-md py-gutter-sm text-right tabular-nums font-label text-label-sm">
                        {formatINR(r.total_value)}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </section>
      </main>
    </AppLayout>
  );
}
