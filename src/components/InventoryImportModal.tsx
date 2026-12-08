import React, { useState } from 'react';
import {
  AlertTriangle,
  CheckCircle2,
  Download,
  FileSpreadsheet,
  Upload,
  X,
} from 'lucide-react';
import { tcemsApi } from '../lib/api';
import type { BulkImportValidationResult } from '../types/tcems';

interface InventoryImportModalProps {
  token: string;
  onClose: () => void;
  onImported: (summaryMessage: string) => Promise<void>;
}

function arrayBufferToBase64(buffer: ArrayBuffer): string {
  const bytes = new Uint8Array(buffer);
  const chunkSize = 0x8000;
  let binary = '';
  for (let i = 0; i < bytes.length; i += chunkSize) {
    const chunk = bytes.subarray(i, i + chunkSize);
    binary += String.fromCharCode(...chunk);
  }
  return btoa(binary);
}

export const InventoryImportModal: React.FC<InventoryImportModalProps> = ({
  token,
  onClose,
  onImported,
}) => {
  const [fileName, setFileName] = useState<string>('');
  const [fileBase64, setFileBase64] = useState<string>('');
  const [validating, setValidating] = useState(false);
  const [committing, setCommitting] = useState(false);
  const [downloadingFormat, setDownloadingFormat] = useState<'csv' | 'xlsx' | null>(null);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [validation, setValidation] = useState<BulkImportValidationResult | null>(null);

  const handleDownloadTemplate = async (format: 'csv' | 'xlsx') => {
    setErrorMsg(null);
    setDownloadingFormat(format);
    try {
      const blob = await tcemsApi.downloadImportTemplate(token, format);
      const url = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.download = `tcems-inventory-import-template.${format}`;
      document.body.appendChild(link);
      link.click();
      link.remove();
      URL.revokeObjectURL(url);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to download import template.');
    } finally {
      setDownloadingFormat(null);
    }
  };

  const handleFileChange = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;

    setErrorMsg(null);
    setValidation(null);
    setFileName(file.name);
    setValidating(true);

    try {
      const buffer = await file.arrayBuffer();
      const base64 = arrayBufferToBase64(buffer);
      setFileBase64(base64);
      const result = await tcemsApi.validateBulkImport(token, {
        fileName: file.name,
        fileBase64: base64,
      });
      setValidation(result);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Unable to validate spreadsheet file.');
    } finally {
      setValidating(false);
    }
  };

  const handleCommit = async () => {
    if (!validation || !validation.canCommit || !fileBase64) return;
    setErrorMsg(null);
    setCommitting(true);
    try {
      const result = await tcemsApi.commitBulkImport(token, {
        fileName,
        fileBase64,
      });
      await onImported(
        `Bulk imported ${result.imported_count} stock record(s) atomically (${result.asset_ids.slice(0, 3).join(', ')}${
          result.asset_ids.length > 3 ? '...' : ''
        }).`
      );
      onClose();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Bulk import failed.');
    } finally {
      setCommitting(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs"
      role="dialog"
      aria-modal="true"
      aria-label="Bulk Inventory Import"
    >
      <div className="flex max-h-[92vh] w-full max-w-5xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl">
        {/* Modal Header */}
        <div className="flex items-center justify-between border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white">
          <div>
            <h2 className="font-display text-base font-semibold">
              Bulk Inventory Import (Excel / CSV)
            </h2>
            <p className="text-xs text-slate-300">
              All rows are validated against active equipment types, quantities, and duplicate serial numbers before atomic database commit.
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-lg p-1.5 text-slate-300 transition-colors hover:bg-white/10 hover:text-white"
            aria-label="Close import modal"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        {/* Body */}
        <div className="flex-1 space-y-5 overflow-y-auto p-6">
          {/* Template Download & File Picker */}
          <div className="grid grid-cols-1 gap-4 lg:grid-cols-12">
            <div className="rounded-xl border border-slate-200 bg-slate-50/70 p-4 lg:col-span-5">
              <div className="flex items-center gap-2 text-xs font-semibold text-slate-900">
                <FileSpreadsheet className="h-4 w-4 text-blue-700" />
                Step 1 · Download Import Template
              </div>
              <p className="mt-1.5 text-xs leading-relaxed text-slate-600">
                Required column: <span className="font-mono font-medium text-slate-800">sku_code</span>,{' '}
                <span className="font-mono font-medium text-slate-800">current_location</span>. Optional:{' '}
                <span className="font-mono text-slate-700">
                  kit_serial_number, ut_id, router_serial_number, condition, date_received, quantity, status, notes
                </span>.
              </p>
              <div className="mt-3 flex flex-wrap gap-2">
                <button
                  type="button"
                  disabled={downloadingFormat !== null}
                  onClick={() => handleDownloadTemplate('xlsx')}
                  className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-60"
                >
                  <Download className="h-3.5 w-3.5 text-blue-700" />
                  {downloadingFormat === 'xlsx' ? 'Preparing...' : 'Excel (.xlsx) Template'}
                </button>
                <button
                  type="button"
                  disabled={downloadingFormat !== null}
                  onClick={() => handleDownloadTemplate('csv')}
                  className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-60"
                >
                  <Download className="h-3.5 w-3.5 text-slate-600" />
                  {downloadingFormat === 'csv' ? 'Preparing...' : 'CSV (.csv) Template'}
                </button>
              </div>
            </div>

            <div className="rounded-xl border border-dashed border-slate-300 bg-white p-4 lg:col-span-7">
              <div className="flex items-center gap-2 text-xs font-semibold text-slate-900">
                <Upload className="h-4 w-4 text-blue-700" />
                Step 2 · Upload & Validate File
              </div>
              <p className="mt-1 text-xs text-slate-500">
                Select a <span className="font-mono">.xlsx</span> or <span className="font-mono">.csv</span> file to run pre-save validation.
              </p>
              <div className="mt-3 flex flex-wrap items-center gap-3">
                <label className="inline-flex cursor-pointer items-center gap-2 rounded-lg bg-[#0F172A] px-4 py-2 text-xs font-medium text-white hover:bg-[#1E293B]">
                  <Upload className="h-3.5 w-3.5" />
                  <span>{validating ? 'Validating...' : 'Choose Excel or CSV File'}</span>
                  <input
                    type="file"
                    accept=".csv,.xlsx,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                    onChange={handleFileChange}
                    disabled={validating || committing}
                    className="sr-only"
                  />
                </label>
                {fileName && (
                  <span className="font-mono text-xs text-slate-600">{fileName}</span>
                )}
              </div>
            </div>
          </div>

          {errorMsg && (
            <div role="alert" className="flex items-start gap-2 rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-xs text-red-800">
              <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" />
              <span>{errorMsg}</span>
            </div>
          )}

          {/* Validation Result Summary & Row Table */}
          {validation && (
            <div className="space-y-4">
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                <div className="rounded-lg border border-slate-200 bg-slate-50 px-4 py-3">
                  <p className="text-[11px] font-medium text-slate-500">Total Rows Parsed</p>
                  <p className="font-display mt-0.5 text-lg font-semibold text-slate-900 tabular-nums">
                    {validation.totalRows}
                  </p>
                </div>
                <div className="rounded-lg border border-emerald-200 bg-emerald-50/70 px-4 py-3">
                  <p className="text-[11px] font-medium text-emerald-700">Valid Rows</p>
                  <p className="font-display mt-0.5 text-lg font-semibold text-emerald-900 tabular-nums">
                    {validation.validCount}
                  </p>
                </div>
                <div
                  className={`rounded-lg border px-4 py-3 ${
                    validation.invalidCount > 0
                      ? 'border-red-200 bg-red-50/80'
                      : 'border-slate-200 bg-slate-50'
                  }`}
                >
                  <p
                    className={`text-[11px] font-medium ${
                      validation.invalidCount > 0 ? 'text-red-700' : 'text-slate-500'
                    }`}
                  >
                    Rows With Errors
                  </p>
                  <p
                    className={`font-display mt-0.5 text-lg font-semibold tabular-nums ${
                      validation.invalidCount > 0 ? 'text-red-900' : 'text-slate-900'
                    }`}
                  >
                    {validation.invalidCount}
                  </p>
                </div>
              </div>

              {validation.invalidCount > 0 && (
                <div className="rounded-lg border border-amber-200 bg-amber-50 px-4 py-3 text-xs text-amber-900">
                  Fix the highlighted errors in your spreadsheet and re-upload. Partial saves are blocked so every bulk import executes atomically.
                </div>
              )}

              <div className="overflow-hidden rounded-xl border border-slate-200">
                <div className="max-h-72 overflow-auto">
                  <table className="w-full text-left text-xs">
                    <thead className="sticky top-0 border-b border-slate-200 bg-slate-50 text-slate-500">
                      <tr>
                        <th className="px-3 py-2.5 font-medium">Row</th>
                        <th className="px-3 py-2.5 font-medium">Validation</th>
                        <th className="px-3 py-2.5 font-medium">SKU / Equipment</th>
                        <th className="px-3 py-2.5 font-medium">Serials / UT ID</th>
                        <th className="px-3 py-2.5 font-medium">Qty & Status</th>
                        <th className="px-3 py-2.5 font-medium">Location</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100">
                      {validation.rows.map((row) => (
                        <tr
                          key={row.rowNumber}
                          className={row.valid ? 'bg-white' : 'bg-red-50/40'}
                        >
                          <td className="px-3 py-2.5 font-mono text-slate-600 tabular-nums">
                            #{row.rowNumber}
                          </td>
                          <td className="px-3 py-2.5">
                            {row.valid ? (
                              <span className="inline-flex items-center gap-1 font-medium text-emerald-700">
                                <CheckCircle2 className="h-3.5 w-3.5 shrink-0" />
                                Valid
                              </span>
                            ) : (
                              <div className="space-y-0.5 text-red-700">
                                {row.errors.map((errText, idx) => (
                                  <div key={idx} className="flex items-start gap-1">
                                    <AlertTriangle className="mt-0.5 h-3 w-3 shrink-0" />
                                    <span>{errText}</span>
                                  </div>
                                ))}
                              </div>
                            )}
                          </td>
                          <td className="px-3 py-2.5">
                            <div className="font-mono font-medium text-slate-900">
                              {row.normalized.sku_code || '—'}
                            </div>
                            <div className="text-slate-500">{row.normalized.equipment_name}</div>
                          </td>
                          <td className="px-3 py-2.5 font-mono text-[11px] text-slate-700">
                            {row.normalized.tracking_mode === 'quantity' ? (
                              <span className="text-slate-400">Quantity-based</span>
                            ) : (
                              <div>
                                {row.normalized.kit_serial_number && (
                                  <div>KIT: {row.normalized.kit_serial_number}</div>
                                )}
                                {row.normalized.ut_id && <div>UT: {row.normalized.ut_id}</div>}
                                {row.normalized.router_serial_number && (
                                  <div>RTR: {row.normalized.router_serial_number}</div>
                                )}
                                {!row.normalized.kit_serial_number &&
                                  !row.normalized.ut_id &&
                                  !row.normalized.router_serial_number && (
                                    <span className="text-slate-400">None</span>
                                  )}
                              </div>
                            )}
                          </td>
                          <td className="px-3 py-2.5 font-mono tabular-nums text-slate-800">
                            <div>Qty: {row.normalized.quantity}</div>
                            <div className="text-slate-500">{row.normalized.status}</div>
                          </td>
                          <td className="px-3 py-2.5 text-slate-700">
                            {row.normalized.current_location || '—'}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>
            </div>
          )}
        </div>

        {/* Footer */}
        <div className="flex items-center justify-between border-t border-slate-200 bg-slate-50 px-6 py-3.5">
          <p className="text-xs text-slate-500">
            Asset IDs (<span className="font-mono">TC-AST-XXXXXX</span>) are assigned automatically during commit.
          </p>
          <div className="flex items-center gap-3">
            <button
              type="button"
              onClick={onClose}
              className="rounded-lg border border-slate-200 bg-white px-4 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50"
            >
              Cancel
            </button>
            <button
              type="button"
              disabled={!validation?.canCommit || committing || validating}
              onClick={handleCommit}
              className="rounded-lg bg-[#2563EB] px-4 py-2 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:cursor-not-allowed disabled:opacity-50"
            >
              {committing
                ? 'Importing Atomically...'
                : `Confirm & Save Valid Stock${validation?.validCount ? ` (${validation.validCount})` : ''}`}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
};
