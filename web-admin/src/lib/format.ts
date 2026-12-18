export function formatINR(amount: number | string | null | undefined, decimals = 2): string {
  const num = Number(amount ?? 0);
  if (!Number.isFinite(num)) return "₹0.00";
  return (
    "₹" +
    num.toLocaleString("en-IN", {
      minimumFractionDigits: decimals,
      maximumFractionDigits: decimals,
    })
  );
}

export function formatINRWhole(amount: number | string | null | undefined): string {
  return formatINR(amount, 0);
}

export function formatINRCompact(amount: number): string {
  if (amount >= 10000000) {
    return `₹${(amount / 10000000).toFixed(2)}Cr`;
  }
  if (amount >= 100000) {
    return `₹${(amount / 100000).toFixed(1)}L`;
  }
  if (amount >= 1000) {
    return `₹${(amount / 1000).toFixed(1)}K`;
  }
  return formatINRWhole(amount);
}

export function formatDateIN(dateInput: string | Date | null | undefined): string {
  if (!dateInput) return "—";
  const d = typeof dateInput === "string" ? new Date(dateInput) : dateInput;
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleDateString("en-IN", {
    day: "2-digit",
    month: "short",
    year: "numeric",
  });
}

export function formatUomQty(
  baseQty: number,
  primaryUom: string,
  secondaryUom: string,
  conversionFactor: number
): string {
  const factor = Math.max(conversionFactor || 1, 1);
  const abs = Math.abs(baseQty);
  const primary = Math.floor(abs / factor);
  const rem = abs % factor;
  const sign = baseQty < 0 ? "-" : "";
  const pLabel = primary === 1 ? primaryUom : `${primaryUom}s`;
  const sLabel = rem === 1 ? secondaryUom : `${secondaryUom}s`;

  if (primary > 0 && rem > 0) return `${sign}${primary} ${pLabel} + ${rem} ${sLabel}`;
  if (primary > 0) return `${sign}${primary} ${pLabel}`;
  return `${sign}${rem} ${sLabel}`;
}

export function getInitials(name: string | null | undefined): string {
  if (!name) return "ID";
  const parts = name.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase();
}

export function formatRelativeSync(isoDate: string | null | undefined): string {
  if (!isoDate) return "No field sync yet";
  const diffMs = Date.now() - new Date(isoDate).getTime();
  const mins = Math.max(0, Math.floor(diffMs / 60000));
  if (mins < 1) return "Field sync: just now";
  if (mins < 60) return `Field sync: ${mins} min${mins === 1 ? "" : "s"} ago`;
  const hrs = Math.floor(mins / 60);
  if (hrs < 24) return `Field sync: ${hrs} hr${hrs === 1 ? "" : "s"} ago`;
  const days = Math.floor(hrs / 24);
  return `Field sync: ${days}d ago`;
}
