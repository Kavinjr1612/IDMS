"use client";

import React, { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { AppLayout } from "@/components/AppLayout";
import { createClient } from "@/lib/supabase/client";
import { formatDateIN, formatUomQty } from "@/lib/format";

interface PurchaseLedgerRow {
  id: string;
  reference_no: string;
  qty_delta_base: number;
  balance_after_base: number;
  created_at: string;
  product: {
    name: string;
    primary_uom: string;
    secondary_uom: string;
    conversion_factor: number;
  } | null;
  batch: {
    batch_no: string;
    expiry_date: string | null;
  } | null;
}

export default function PurchasesPage() {
  const supabase = useMemo(() => createClient(), []);
  const [rows, setRows] = useState<PurchaseLedgerRow[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    let active = true;
    async function load() {
      setLoading(true);
      const { data } = await supabase
        .from("stock_ledger")
        .select(
          `
          id, reference_no, qty_delta_base, balance_after_base, created_at,
          product:products(name, primary_uom, secondary_uom, conversion_factor),
          batch:product_batches(batch_no, expiry_date)
        `
        )
        .eq("movement_type", "INWARD")
        .order("created_at", { ascending: false })
        .limit(100);
      if (!active) return;
      setRows((data as unknown as PurchaseLedgerRow[] | null) ?? []);
      setLoading(false);
    }
    load();
    return () => {
      active = false;
    };
  }, [supabase]);

  return (
    <AppLayout>
      <main className="flex-1 p-gutter-xl max-w-[1440px] w-full mx-auto flex flex-col gap-gutter-lg">
        <div className="flex flex-wrap items-center justify-between gap-gutter-md">
          <div>
            <h1 className="font-headline text-headline-lg text-on-surface">
              Purchases &amp; Stock Inward Log
            </h1>
            <p className="font-body text-body-md text-on-surface-muted">
              Immutable batch-wise inward receipts from brand suppliers
            </p>
          </div>
          <Link
            href="/inventory"
            className="inline-flex items-center gap-gutter-xs bg-primary hover:bg-primary-hover text-on-primary px-gutter-md py-gutter-sm rounded font-label text-label-md"
          >
            + New Stock Inward
          </Link>
        </div>

        <section className="bg-surface border border-outline-subtle rounded-md shadow-sm overflow-hidden">
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-surface-subtle border-b border-outline-subtle">
                <tr>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Purchase Ref
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Product
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Batch &amp; Expiry
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted text-right">
                    Inward Qty
                  </th>
                  <th className="px-gutter-lg py-gutter-md font-label text-label-sm text-on-surface-muted">
                    Date
                  </th>
                </tr>
              </thead>
              <tbody className="divide-y divide-outline-subtle">
                {rows.length === 0 ? (
                  <tr>
                    <td
                      colSpan={5}
                      className="px-gutter-lg py-gutter-xl text-center font-body text-body-md text-on-surface-subtle"
                    >
                      {loading ? "Loading inward log..." : "No purchase inward records yet."}
                    </td>
                  </tr>
                ) : (
                  rows.map((r) => (
                    <tr key={r.id} className="hover:bg-surface-canvas">
                      <td className="px-gutter-lg py-gutter-md font-mono text-mono-sm text-primary">
                        {r.reference_no}
                      </td>
                      <td className="px-gutter-lg py-gutter-md font-title text-title-sm text-on-surface">
                        {r.product?.name ?? "—"}
                      </td>
                      <td className="px-gutter-lg py-gutter-md font-mono text-mono-sm text-on-surface-muted">
                        {r.batch?.batch_no ?? "—"} · Exp {formatDateIN(r.batch?.expiry_date)}
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-right font-label text-label-md text-on-success-container tabular-nums">
                        +
                        {r.product
                          ? formatUomQty(
                              r.qty_delta_base,
                              r.product.primary_uom,
                              r.product.secondary_uom,
                              r.product.conversion_factor
                            )
                          : r.qty_delta_base}
                      </td>
                      <td className="px-gutter-lg py-gutter-md text-body-sm tabular-nums">
                        {formatDateIN(r.created_at)}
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
