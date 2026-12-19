import JSZip from "jszip";
import type { SupabaseClient } from "@supabase/supabase-js";

export interface BackupZipResult {
  blob: Blob;
  filename: string;
  tableCounts: Record<string, number>;
}

function getIstParts(date: Date): Record<string, string> {
  const formatter = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Kolkata",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hourCycle: "h23",
  });
  const parts: Record<string, string> = {};
  for (const part of formatter.formatToParts(date)) {
    if (part.type !== "literal") {
      parts[part.type] = part.value;
    }
  }
  return parts;
}

export function formatIstBackupFilename(date = new Date()): string {
  const p = getIstParts(date);
  return `IDMS_Backup_${p.year}-${p.month}-${p.day}_${p.hour}-${p.minute}.zip`;
}

function formatIstDisplay(date: Date): string {
  return (
    new Intl.DateTimeFormat("en-IN", {
      timeZone: "Asia/Kolkata",
      day: "2-digit",
      month: "short",
      year: "numeric",
      hour: "2-digit",
      minute: "2-digit",
      second: "2-digit",
      hour12: true,
    }).format(date) + " IST"
  );
}

function escapeCsvCell(value: unknown): string {
  if (value === null || value === undefined) return "";
  const raw = typeof value === "object" ? JSON.stringify(value) : String(value);
  if (/[",\n\r]/.test(raw)) {
    return `"${raw.replace(/"/g, '""')}"`;
  }
  return raw;
}

export function convertRowsToCsv(rows: Array<Record<string, unknown>>): string {
  const UTF8_BOM = "\uFEFF";
  if (rows.length === 0) {
    return UTF8_BOM;
  }

  const columns: string[] = [];
  const seen = new Set<string>();
  for (const row of rows) {
    for (const key of Object.keys(row)) {
      if (!seen.has(key)) {
        seen.add(key);
        columns.push(key);
      }
    }
  }

  const headerLine = columns.map(escapeCsvCell).join(",");
  const dataLines = rows.map((row) =>
    columns.map((col) => escapeCsvCell(row[col])).join(",")
  );

  return UTF8_BOM + [headerLine, ...dataLines].join("\r\n") + "\r\n";
}

/**
 * Exports a full database snapshot via the owner-only `export_full_backup` RPC
 * and packages per-table Excel-friendly CSVs, raw JSON, and a summary into a ZIP archive.
 */
export async function generateFullBackupZip(
  supabase: SupabaseClient
): Promise<BackupZipResult> {
  const { data, error } = await supabase.rpc("export_full_backup");
  if (error) {
    throw new Error(error.message || "Backup export is restricted to the Owner role.");
  }
  if (!data || typeof data !== "object") {
    throw new Error("Backup export returned an empty response.");
  }

  const payload = data as Record<string, unknown>;
  const zip = new JSZip();
  const csvFolder = zip.folder("csv");
  const tableCounts: Record<string, number> = {};

  for (const [key, value] of Object.entries(payload)) {
    if (Array.isArray(value)) {
      const rows = value as Array<Record<string, unknown>>;
      tableCounts[key] = rows.length;
      csvFolder?.file(`${key}.csv`, convertRowsToCsv(rows));
    }
  }

  const now = new Date();
  const settingsArr = Array.isArray(payload.company_settings)
    ? (payload.company_settings as Array<Record<string, unknown>>)
    : [];
  const company = settingsArr[0] ?? {};
  const companyName = String(company.company_name || "IDMS Distributor");
  const companyGstin = String(company.gstin || "Not Configured");

  const infoLines = [
    "IDMS — Full Database Backup Summary",
    "===================================",
    `Export Date & Time : ${formatIstDisplay(now)}`,
    `Company Name       : ${companyName}`,
    `Company GSTIN      : ${companyGstin}`,
    "",
    "Table Row Counts:",
    ...Object.entries(tableCounts).map(
      ([table, count]) => `  - ${table.padEnd(22, " ")} : ${count}`
    ),
    "",
    "Files Included:",
    "  - full_backup.json  (Complete raw JSON snapshot)",
    "  - csv/*.csv         (UTF-8 BOM Excel-ready table exports)",
  ];

  zip.file("BACKUP_INFO.txt", infoLines.join("\r\n") + "\r\n");
  zip.file("full_backup.json", JSON.stringify(payload, null, 2));

  const blob = await zip.generateAsync({
    type: "blob",
    compression: "DEFLATE",
    compressionOptions: { level: 6 },
  });

  return {
    blob,
    filename: formatIstBackupFilename(now),
    tableCounts,
  };
}
