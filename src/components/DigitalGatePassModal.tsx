import React, { useEffect, useState } from 'react';
import QRCode from 'qrcode';
import { jsPDF } from 'jspdf';
import { Download, Printer, ShieldCheck, X } from 'lucide-react';
import { formatDateTime, getSystemBranding } from '../lib/roles';
import { applyCorporatePdfFooters, renderCorporatePdfHeader, renderWrappedMetaRows } from '../lib/pdfLayout';
import type { DigitalGatePass } from '../types/tcems';

interface DigitalGatePassModalProps {
  gatePass: DigitalGatePass;
  onClose: () => void;
}

export const DigitalGatePassModal: React.FC<DigitalGatePassModalProps> = ({
  gatePass,
  onClose,
}) => {
  const [qrDataUrl, setQrDataUrl] = useState<string>('');
  const [downloadingPdf, setDownloadingPdf] = useState(false);

  // QR code carries ONLY an opaque verification token.
  // Contains zero client, serial, or employee data and never authorizes release on its own.
  const qrPayload = `TCEMS-GP:${gatePass.qr_verification_token}`;

  useEffect(() => {
    let mounted = true;
    QRCode.toDataURL(qrPayload, {
      width: 240,
      margin: 2,
      errorCorrectionLevel: 'M',
      color: {
        dark: '#080E1F',
        light: '#FFFFFF',
      },
    })
      .then((url) => {
        if (mounted) setQrDataUrl(url);
      })
      .catch(() => undefined);

    return () => {
      mounted = false;
    };
  }, [qrPayload]);

  const handlePrint = () => {
    window.print();
  };

  const handleDownloadPdf = async () => {
    setDownloadingPdf(true);
    try {
      const branding = getSystemBranding();
      const doc = new jsPDF({ unit: 'pt', format: 'a4' });
      const pageWidth = doc.internal.pageSize.getWidth();
      const pageHeight = doc.internal.pageSize.getHeight();
      const shortName = (branding.company_short_name || 'T-Connect').toUpperCase();

      let y = await renderCorporatePdfHeader(
        doc,
        `${shortName} EQUIPMENT DIGITAL GATE PASS`,
        `Gate Pass: ${gatePass.gate_pass_number}  |  Request: ${gatePass.request_ref}  |  Status: ${gatePass.status}`
      );

      // QR Code on top right
      if (qrDataUrl) {
        doc.addImage(qrDataUrl, 'PNG', pageWidth - 134, y - 6, 94, 94);
        doc.setTextColor(71, 85, 105);
        doc.setFontSize(7);
        doc.text('Authenticated QR Verification', pageWidth - 134, y + 98);
        doc.text('Requires Security Officer sign-in', pageWidth - 134, y + 108);
      }

      doc.setTextColor(15, 23, 42);
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(11);
      doc.text('Requester & Destination Details', 40, y);
      y += 16;

      const metaRows: Array<[string, string]> = [
        ['Requester', `${gatePass.requester_name} (${gatePass.requester_employee_code})`],
        ['Department', `${gatePass.department_name} (${gatePass.department_code})`],
        ['Client / Recipient', gatePass.client_or_recipient],
        ['Delivery Site', gatePass.delivery_site],
        ['Account / Contract Ref', gatePass.account_or_contract_ref || 'N/A'],
        ['Commercial / Purpose', `${gatePass.commercial_status} · ${gatePass.purpose}`],
        ['Expected Return Date', gatePass.expected_return_date || 'N/A'],
        ['Issued Timestamp', formatDateTime(gatePass.issued_at)],
      ];

      y = renderWrappedMetaRows(doc, metaRows, y, {
        labelX: 40,
        valueX: 162,
        maxValueWidth: qrDataUrl ? pageWidth - 162 - 150 : pageWidth - 162 - 42,
      });

      y = Math.max(y + 14, qrDataUrl ? 245 : y + 14);
      if (y > pageHeight - 130) {
        doc.addPage();
        y = 48;
      }

      doc.setFont('helvetica', 'bold');
      doc.setFontSize(11);
      doc.setTextColor(15, 23, 42);
      doc.text('Allocated Equipment & Serial Identifiers', 40, y);
      y += 12;

      const drawAllocHeader = (topY: number) => {
        doc.setFillColor(241, 245, 249);
        doc.rect(40, topY, pageWidth - 80, 20, 'F');
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(8.5);
        doc.setTextColor(51, 65, 85);
        doc.text('Asset ID', 46, topY + 13);
        doc.text('Equipment', 120, topY + 13);
        doc.text('Qty', 270, topY + 13);
        doc.text('Cond.', 305, topY + 13);
        doc.text('Kit / UT / Router Serials', 360, topY + 13);
        return topY + 30;
      };

      y = drawAllocHeader(y);

      const allocs = gatePass.allocations || [];
      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8.5);
      for (const alloc of allocs) {
        const serialParts = [
          alloc.kit_serial_number ? `KIT:${alloc.kit_serial_number}` : '',
          alloc.ut_id ? `UT:${alloc.ut_id}` : '',
          alloc.router_serial_number ? `RTR:${alloc.router_serial_number}` : '',
        ]
          .filter(Boolean)
          .join(' | ');
        const eqLines = doc.splitTextToSize(alloc.equipment_name, 142) as string[];
        const serialLines = doc.splitTextToSize(serialParts || 'Quantity batch (non-serialized)', pageWidth - 402) as string[];
        const rowH = Math.max(18, Math.max(eqLines.length, serialLines.length) * 11 + 6);

        if (y + rowH > pageHeight - 70) {
          doc.addPage();
          y = drawAllocHeader(44);
          doc.setFont('helvetica', 'normal');
          doc.setFontSize(8.5);
        }

        doc.setTextColor(15, 23, 42);
        doc.text(alloc.asset_id, 46, y);
        doc.text(eqLines, 120, y);
        doc.text(String(alloc.allocated_quantity), 270, y);
        doc.text(alloc.verified_condition, 305, y);
        doc.text(serialLines, 360, y);
        y += rowH;
      }

      y += 14;
      if (y > pageHeight - 130) {
        doc.addPage();
        y = 48;
      }

      doc.setFont('helvetica', 'bold');
      doc.setFontSize(11);
      doc.setTextColor(15, 23, 42);
      doc.text('Sequential Verification & Management Approvals', 40, y);
      y += 16;

      const approvalRows: Array<[string, string]> = [
        ['Stock Controller', `${gatePass.stock_verified_by_name} (${gatePass.stock_verified_by_designation}) · ${formatDateTime(gatePass.stock_verified_at)}`],
        ['Finance Manager', `${gatePass.finance_approved_by_name} (${gatePass.finance_approved_by_designation}) · ${formatDateTime(gatePass.finance_approved_at)}`],
        ['Managing Director', `${gatePass.md_approved_by_name} (${gatePass.md_approved_by_designation}) · ${formatDateTime(gatePass.md_approved_at)}`],
      ];

      if (gatePass.verification) {
        approvalRows.push([
          'Security Exit Release',
          `${gatePass.verification.security_officer_name} · Collector: ${gatePass.verification.collector_name} (${gatePass.verification.vehicle_registration}) · ${formatDateTime(gatePass.verification.exited_at)}`,
        ]);
      }

      renderWrappedMetaRows(doc, approvalRows, y, { labelX: 40, valueX: 158 });
      applyCorporatePdfFooters(doc, gatePass.gate_pass_number);
      doc.save(`${gatePass.gate_pass_number}.pdf`);
    } finally {
      setDownloadingPdf(false);
    }
  };

  const allocations = gatePass.allocations || [];

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-[#060B18]/75 p-4 backdrop-blur-xs print:static print:bg-white print:p-0"
      role="dialog"
      aria-modal="true"
      aria-labelledby="gate-pass-modal-title"
    >
      <div className="flex max-h-[92vh] w-full max-w-4xl flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-2xl print:max-h-none print:border-0 print:shadow-none">
        {/* Toolbar (hidden when printing) */}
        <div className="flex flex-wrap items-center justify-between gap-3 border-b border-slate-200 bg-[#080E1F] px-6 py-4 text-white print:hidden">
          <div className="flex items-center gap-3">
            <ShieldCheck className="h-5 w-5 text-blue-400" />
            <div>
              <h2 id="gate-pass-modal-title" className="font-display text-base font-semibold tracking-tight">
                Digital Gate Pass · {gatePass.gate_pass_number}
              </h2>
              <p className="text-xs text-slate-300">
                Linked Request {gatePass.request_ref} · Status: {gatePass.status}
              </p>
            </div>
          </div>

          <div className="flex items-center gap-2">
            <button
              type="button"
              onClick={handlePrint}
              className="inline-flex items-center gap-1.5 rounded-lg border border-white/15 bg-white/10 px-3 py-1.5 text-xs font-medium text-white hover:bg-white/15 whitespace-nowrap"
            >
              <Printer className="h-3.5 w-3.5" />
              Print
            </button>
            <button
              type="button"
              onClick={handleDownloadPdf}
              disabled={downloadingPdf}
              className="inline-flex items-center gap-1.5 rounded-lg bg-[#2563EB] px-3 py-1.5 text-xs font-medium text-white hover:bg-[#1D4ED8] disabled:opacity-60 whitespace-nowrap"
            >
              <Download className="h-3.5 w-3.5" />
              {downloadingPdf ? 'Generating PDF...' : 'Download PDF'}
            </button>
            <button
              type="button"
              onClick={onClose}
              className="rounded-lg p-1.5 text-slate-300 hover:bg-white/10 hover:text-white"
              aria-label="Close gate pass"
            >
              <X className="h-5 w-5" />
            </button>
          </div>
        </div>

        {/* Printable Document Content */}
        <div className="flex-1 space-y-6 overflow-y-auto p-6 sm:p-8 print:overflow-visible print:p-4">
          {/* Document Header + Opaque QR Verification Panel */}
          <div className="flex flex-col justify-between gap-6 border-b border-slate-200 pb-6 sm:flex-row sm:items-start">
            <div className="space-y-2">
              <p className="text-xs font-semibold tracking-wider text-blue-700 uppercase">
                T-Connect Equipment Management System
              </p>
              <h3 className="font-display text-2xl font-semibold text-slate-900">
                Gate Pass {gatePass.gate_pass_number}
              </h3>
              <div className="flex flex-wrap items-center gap-2 text-xs text-slate-600">
                <span className="font-mono font-medium text-slate-900">{gatePass.request_ref}</span>
                <span aria-hidden="true">·</span>
                <span>Revision #{gatePass.approval_revision}</span>
                <span aria-hidden="true">·</span>
                <span
                  className={`font-semibold ${
                    gatePass.status === 'Active'
                      ? 'text-blue-700'
                      : gatePass.status === 'Used'
                        ? 'text-emerald-700'
                        : 'text-red-700'
                  }`}
                >
                  {gatePass.status === 'Active'
                    ? 'Active · Awaiting Security Gate Release'
                    : gatePass.status === 'Used'
                      ? 'Used · Equipment Released'
                      : 'Voided'}
                </span>
              </div>
              <p className="text-xs text-slate-500">
                Issued: <span className="font-mono tabular-nums">{formatDateTime(gatePass.issued_at)}</span>
              </p>
            </div>

            <div className="flex items-center gap-4 rounded-xl border border-slate-200 bg-slate-50 p-3.5 shrink-0">
              {qrDataUrl ? (
                <img
                  src={qrDataUrl}
                  alt={`QR Verification Code for ${gatePass.gate_pass_number}`}
                  className="h-24 w-24 rounded-md border border-slate-200 bg-white p-1"
                />
              ) : (
                <div className="flex h-24 w-24 items-center justify-center rounded-md border border-slate-200 bg-white text-[10px] text-slate-400">
                  QR Ready
                </div>
              )}
              <div className="max-w-[190px] space-y-1 text-[11px] text-slate-600">
                <p className="font-semibold text-slate-900">Authenticated QR Verification</p>
                <p className="font-mono text-[10px] break-all text-slate-500">
                  {gatePass.qr_verification_token.slice(0, 18)}…
                </p>
                <p className="leading-snug text-slate-500">
                  Opaque lookup token only. Contains no confidential data and requires Security Officer confirmation to release gear.
                </p>
              </div>
            </div>
          </div>

          {/* Requester, Client & Destination Grid */}
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
            <div className="rounded-lg border border-slate-200 bg-slate-50/60 p-3.5 text-xs">
              <p className="font-medium text-slate-500">Requester & Department</p>
              <p className="mt-1 font-semibold text-slate-900">{gatePass.requester_name}</p>
              <p className="font-mono text-slate-600">{gatePass.requester_employee_code}</p>
              <p className="mt-1 text-slate-700">
                {gatePass.department_name} ({gatePass.department_code})
              </p>
            </div>

            <div className="rounded-lg border border-slate-200 bg-slate-50/60 p-3.5 text-xs">
              <p className="font-medium text-slate-500">Client & Destination</p>
              <p className="mt-1 font-semibold text-slate-900">{gatePass.client_or_recipient}</p>
              <p className="mt-0.5 text-slate-700">{gatePass.delivery_site}</p>
              <p className="mt-1 font-mono text-slate-500">
                Ref: {gatePass.account_or_contract_ref || 'N/A'}
              </p>
            </div>

            <div className="rounded-lg border border-slate-200 bg-slate-50/60 p-3.5 text-xs">
              <p className="font-medium text-slate-500">Purpose & Terms</p>
              <p className="mt-1 font-semibold text-slate-900">{gatePass.purpose}</p>
              <p className="mt-0.5 text-slate-700">Commercial: {gatePass.commercial_status}</p>
              <p className="mt-1 font-mono text-slate-600">
                Return Date: {gatePass.expected_return_date || 'N/A'}
              </p>
            </div>
          </div>

          {/* Allocated Equipment & Serial Identifiers Table */}
          <div>
            <h4 className="font-display text-sm font-semibold text-slate-900">
              Authorized Equipment & Serial Identifiers
            </h4>
            <div className="mt-2.5 overflow-x-auto rounded-lg border border-slate-200">
              <table className="w-full text-left text-xs">
                <thead>
                  <tr className="border-b border-slate-200 bg-slate-50 text-slate-500">
                    <th className="px-3.5 py-2.5 font-medium">Asset ID</th>
                    <th className="px-3.5 py-2.5 font-medium">Equipment</th>
                    <th className="px-3.5 py-2.5 font-medium">Condition</th>
                    <th className="px-3.5 py-2.5 font-medium">Serial Identifiers (Kit / UT / Router)</th>
                    <th className="px-3.5 py-2.5 text-right font-medium">Qty</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {allocations.map((alloc) => (
                    <tr key={alloc.id}>
                      <td className="px-3.5 py-2.5 font-mono font-medium text-slate-900 tabular-nums">
                        {alloc.asset_id}
                      </td>
                      <td className="px-3.5 py-2.5">
                        <p className="font-medium text-slate-900">{alloc.equipment_name}</p>
                        <p className="text-[11px] text-slate-500">{alloc.warehouse_location}</p>
                      </td>
                      <td className="px-3.5 py-2.5 text-slate-700">{alloc.verified_condition}</td>
                      <td className="px-3.5 py-2.5 font-mono text-[11px] text-slate-700">
                        {alloc.tracking_mode === 'serialized' ? (
                          <div className="space-y-0.5">
                            {alloc.kit_serial_number && <p>Kit: {alloc.kit_serial_number}</p>}
                            {alloc.ut_id && <p>UT ID: {alloc.ut_id}</p>}
                            {alloc.router_serial_number && <p>Router: {alloc.router_serial_number}</p>}
                          </div>
                        ) : (
                          <span className="text-slate-500">Quantity-tracked accessory batch</span>
                        )}
                      </td>
                      <td className="px-3.5 py-2.5 text-right font-mono font-semibold text-slate-900 tabular-nums">
                        {alloc.allocated_quantity}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>

          {/* Sequential Approvals & Security Sign-Off */}
          <div>
            <h4 className="font-display text-sm font-semibold text-slate-900">
              Sequential Verification & Approval Sign-Offs
            </h4>
            <div className="mt-2.5 grid grid-cols-1 gap-3 sm:grid-cols-3">
              <div className="rounded-lg border border-slate-200 p-3.5 text-xs">
                <p className="font-medium text-slate-500">1. Stock Controller Confirmation</p>
                <p className="mt-1 font-semibold text-slate-900">{gatePass.stock_verified_by_name}</p>
                <p className="text-slate-600">{gatePass.stock_verified_by_designation}</p>
                <p className="mt-1 font-mono text-[11px] text-slate-500 tabular-nums">
                  {formatDateTime(gatePass.stock_verified_at)}
                </p>
              </div>

              <div className="rounded-lg border border-slate-200 p-3.5 text-xs">
                <p className="font-medium text-slate-500">2. Finance Manager Approval</p>
                <p className="mt-1 font-semibold text-slate-900">{gatePass.finance_approved_by_name}</p>
                <p className="text-slate-600">{gatePass.finance_approved_by_designation}</p>
                <p className="mt-1 font-mono text-[11px] text-slate-500 tabular-nums">
                  {formatDateTime(gatePass.finance_approved_at)}
                </p>
              </div>

              <div className="rounded-lg border border-slate-200 p-3.5 text-xs">
                <p className="font-medium text-slate-500">3. Managing Director Approval</p>
                <p className="mt-1 font-semibold text-slate-900">{gatePass.md_approved_by_name}</p>
                <p className="text-slate-600">{gatePass.md_approved_by_designation}</p>
                <p className="mt-1 font-mono text-[11px] text-slate-500 tabular-nums">
                  {formatDateTime(gatePass.md_approved_at)}
                </p>
              </div>
            </div>
          </div>

          {/* Security Exit Verification Details (if Used) */}
          {gatePass.verification && (
            <div className="rounded-lg border border-emerald-200 bg-emerald-50/70 p-4 text-xs text-emerald-950">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <span className="font-display text-sm font-semibold">
                  4. Security Exit Verification Completed
                </span>
                <span className="font-mono font-medium tabular-nums">
                  Exit: {formatDateTime(gatePass.verification.exited_at)}
                </span>
              </div>
              <div className="mt-2 grid grid-cols-1 gap-3 sm:grid-cols-4">
                <div>
                  <span className="text-emerald-800">Collector:</span>{' '}
                  <strong>{gatePass.verification.collector_name}</strong>
                </div>
                <div>
                  <span className="text-emerald-800">ID / Emp #:</span>{' '}
                  <strong className="font-mono">{gatePass.verification.collector_id_number}</strong>
                </div>
                <div>
                  <span className="text-emerald-800">Vehicle Reg:</span>{' '}
                  <strong className="font-mono">{gatePass.verification.vehicle_registration}</strong>
                </div>
                <div>
                  <span className="text-emerald-800">Security Officer:</span>{' '}
                  <strong>{gatePass.verification.security_officer_name}</strong>
                </div>
              </div>
            </div>
          )}

          {gatePass.status === 'Voided' && (
            <div className="rounded-lg border border-red-200 bg-red-50 p-3.5 text-xs text-red-900">
              <strong>Gate Pass Voided:</strong> {gatePass.void_reason || 'Associated request was cancelled, rejected, or reopened.'}
            </div>
          )}
        </div>
      </div>
    </div>
  );
};
