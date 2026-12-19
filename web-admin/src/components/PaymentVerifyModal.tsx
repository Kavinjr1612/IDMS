"use client";

import React, { useEffect, useState } from "react";
import { formatDateIN, formatINR, formatINRWhole } from "@/lib/format";
import { rejectPaymentOnServer, verifyPaymentOnServer } from "@/services/idms";
import type { PaymentHistoryRow } from "@/types/database";

interface PaymentVerifyModalProps {
  payment: PaymentHistoryRow | null;
  shopCurrentDue: number;
  onClose: () => void;
  onCompleted: () => Promise<void> | void;
}

export function PaymentVerifyModal({
  payment,
  shopCurrentDue,
  onClose,
  onCompleted,
}: PaymentVerifyModalProps) {
  const [verifiedAmt, setVerifiedAmt] = useState(0);
  const [rejectReason, setRejectReason] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [errMsg, setErrMsg] = useState<string | null>(null);

  useEffect(() => {
    if (!payment) return;
    const rec = Number(payment.amount || 0);
    setVerifiedAmt(shopCurrentDue > 0 && rec > shopCurrentDue ? shopCurrentDue : rec);
    setRejectReason("");
    setErrMsg(null);
  }, [payment, shopCurrentDue]);

  if (!payment) return null;

  const isOverstated = Number(payment.amount) > shopCurrentDue;

  async function handleConfirm() {
    if (!payment) return;
    if (!Number.isFinite(verifiedAmt) || verifiedAmt <= 0) {
      setErrMsg("Verified amount must be greater than ₹0.");
      return;
    }
    if (verifiedAmt > shopCurrentDue) {
      setErrMsg(`Verified amount cannot exceed shop due of ${formatINRWhole(shopCurrentDue)}.`);
      return;
    }
    setSubmitting(true);
    setErrMsg(null);
    try {
      await verifyPaymentOnServer(payment.id, verifiedAmt);
      await onCompleted();
      onClose();
    } catch (err) {
      setErrMsg(err instanceof Error ? err.message : "Verification failed.");
    } finally {
      setSubmitting(false);
    }
  }

  async function handleReject() {
    if (!payment) return;
    setSubmitting(true);
    setErrMsg(null);
    try {
      await rejectPaymentOnServer(payment.id, rejectReason);
      await onCompleted();
      onClose();
    } catch (err) {
      setErrMsg(err instanceof Error ? err.message : "Rejection failed.");
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className="fixed inset-0 z-50 bg-sidebar/50 flex items-center justify-center p-gutter-lg">
      <div className="bg-surface border border-outline-subtle rounded-md shadow-xl w-full max-w-lg p-gutter-xl flex flex-col gap-gutter-md">
        <div className="flex items-center justify-between">
          <div>
            <h2 className="font-headline text-headline-md text-on-surface">
              Confirm Field Payment
            </h2>
            <p className="font-body text-body-sm text-on-surface-subtle">
              2nd-step Owner verification before reducing shop due balance
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="text-on-surface-subtle hover:text-on-surface"
          >
            <span className="material-symbols-outlined">close</span>
          </button>
        </div>

        <div className="bg-surface-canvas border border-outline-subtle rounded p-gutter-md grid grid-cols-2 gap-gutter-sm text-body-sm">
          <div>
            <span className="text-on-surface-subtle block">Receipt #</span>
            <span className="font-mono text-mono-sm text-primary">{payment.receipt_no}</span>
          </div>
          <div>
            <span className="text-on-surface-subtle block">Date &amp; Mode</span>
            <span className="font-label text-label-sm">
              {formatDateIN(payment.payment_date)} · {payment.payment_mode}
            </span>
          </div>
          <div>
            <span className="text-on-surface-subtle block">Shop Name</span>
            <span className="font-title text-title-sm">{payment.retailer?.shop_name || "—"}</span>
          </div>
          <div>
            <span className="text-on-surface-subtle block">Collected By</span>
            <span className="font-label text-label-sm">{payment.collector?.full_name || "Staff"}</span>
          </div>
          <div>
            <span className="text-on-surface-subtle block">Official Shop Due</span>
            <span className="font-title text-title-sm text-on-surface tabular-nums">
              {formatINRWhole(shopCurrentDue)}
            </span>
          </div>
          <div>
            <span className="text-on-surface-subtle block">Salesman Entered</span>
            <span
              className={`font-title text-title-sm tabular-nums ${
                isOverstated ? "text-danger" : "text-primary"
              }`}
            >
              {formatINR(payment.amount)}
            </span>
          </div>
        </div>

        {isOverstated && (
          <div className="bg-danger-container text-on-danger-container px-gutter-md py-gutter-sm rounded text-body-sm">
            Warning: Salesman entered {formatINR(payment.amount)}, which exceeds the shop&apos;s
            current due of {formatINRWhole(shopCurrentDue)}. Adjust the verified amount below or
            Reject this receipt.
          </div>
        )}

        {errMsg && (
          <div className="bg-danger-container text-on-danger-container px-gutter-md py-gutter-sm rounded text-body-sm">
            {errMsg}
          </div>
        )}

        <div className="flex flex-col gap-1">
          <label className="font-label text-label-sm text-on-surface-muted">
            Verified Amount to Deduct from Due (₹)
          </label>
          <input
            type="number"
            min={1}
            max={shopCurrentDue > 0 ? shopCurrentDue : undefined}
            step="0.01"
            value={verifiedAmt}
            onChange={(e) => setVerifiedAmt(Number(e.target.value))}
            className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-md font-mono"
          />
          {verifiedAmt > shopCurrentDue && (
            <span className="text-body-sm text-danger">
              Cannot exceed current shop due of {formatINRWhole(shopCurrentDue)}.
            </span>
          )}
        </div>

        <div className="flex flex-col gap-1">
          <label className="font-label text-label-sm text-on-surface-muted">
            Rejection Reason (only if rejecting)
          </label>
          <input
            type="text"
            value={rejectReason}
            onChange={(e) => setRejectReason(e.target.value)}
            placeholder="e.g. Typo extra zero, cash not received..."
            className="px-gutter-sm py-gutter-xs bg-surface-canvas border border-outline-subtle rounded text-body-sm"
          />
        </div>

        <div className="flex flex-wrap justify-between gap-gutter-sm pt-gutter-sm">
          <button
            type="button"
            disabled={submitting}
            onClick={handleReject}
            className="px-gutter-md py-gutter-sm rounded border border-danger/40 text-danger hover:bg-danger-container font-label text-label-sm disabled:opacity-60"
          >
            Reject / Void Receipt
          </button>
          <div className="flex gap-gutter-sm">
            <button
              type="button"
              onClick={onClose}
              className="px-gutter-md py-gutter-sm rounded border border-outline-subtle text-body-sm"
            >
              Cancel
            </button>
            <button
              type="button"
              disabled={
                submitting ||
                !Number.isFinite(verifiedAmt) ||
                verifiedAmt <= 0 ||
                shopCurrentDue <= 0 ||
                verifiedAmt > shopCurrentDue
              }
              onClick={handleConfirm}
              className="px-gutter-lg py-gutter-sm rounded bg-success text-on-primary font-label text-label-md disabled:opacity-60"
            >
              {submitting ? "Processing..." : "Confirm & Update Due"}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
