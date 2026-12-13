import type { jsPDF } from 'jspdf';
import { formatDateTime, getSystemBranding, getSystemTimezone } from './roles';

const SAFE_DATA_IMAGE_REGEX = /^data:image\/(png|jpe?g|webp);base64,[A-Za-z0-9+/=]+$/i;
const SAFE_HTTPS_REGEX = /^https:\/\/[A-Za-z0-9.-]+/i;
const SAFE_ASSET_REGEX = /^\/assets\/[A-Za-z0-9._/-]+$/i;

function loadImageToPngDataUrl(url: string): Promise<string | null> {
  if (SAFE_DATA_IMAGE_REGEX.test(url)) {
    const ext = url.slice(11, url.indexOf(';')).toLowerCase();
    if (ext === 'png' || ext === 'jpeg' || ext === 'jpg') {
      return Promise.resolve(url);
    }
  }
  if (!SAFE_DATA_IMAGE_REGEX.test(url) && !SAFE_HTTPS_REGEX.test(url) && !SAFE_ASSET_REGEX.test(url)) {
    return Promise.resolve(null);
  }

  return new Promise((resolve) => {
    if (typeof window === 'undefined' || typeof Image === 'undefined') {
      resolve(null);
      return;
    }
    const img = new Image();
    img.crossOrigin = 'anonymous';
    const timer = window.setTimeout(() => resolve(null), 2500);
    img.onload = () => {
      window.clearTimeout(timer);
      try {
        const canvas = document.createElement('canvas');
        const maxDim = 128;
        const scale = Math.min(maxDim / Math.max(1, img.width), maxDim / Math.max(1, img.height), 1);
        canvas.width = Math.max(1, Math.round(img.width * scale));
        canvas.height = Math.max(1, Math.round(img.height * scale));
        const ctx = canvas.getContext('2d');
        if (!ctx) {
          resolve(null);
          return;
        }
        ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
        resolve(canvas.toDataURL('image/png'));
      } catch {
        resolve(null);
      }
    };
    img.onerror = () => {
      window.clearTimeout(timer);
      resolve(null);
    };
    img.src = url;
  });
}

export async function renderCorporatePdfHeader(
  doc: jsPDF,
  title: string,
  subtitleLine: string
): Promise<number> {
  const branding = getSystemBranding();
  const pageWidth = doc.internal.pageSize.getWidth();
  const marginX = 36;
  const bannerWidth = pageWidth - marginX * 2;
  const bannerTop = 30;

  let logoPng: string | null = null;
  if (branding.include_logo_in_documents && branding.company_logo_url) {
    logoPng = await loadImageToPngDataUrl(branding.company_logo_url);
  }

  const textOffsetX = logoPng ? marginX + 58 : marginX + 16;
  const maxTextWidth = bannerWidth - (textOffsetX - marginX) - 16;
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(13.5);
  const titleLines = doc.splitTextToSize(title, maxTextWidth) as string[];
  doc.setFont('helvetica', 'normal');
  doc.setFontSize(9.5);
  const subLines = doc.splitTextToSize(subtitleLine, maxTextWidth) as string[];
  const contactBits = [
    branding.company_name,
    branding.company_email,
    branding.company_phone,
  ]
    .filter(Boolean)
    .join('  ·  ');
  const bannerHeight = Math.max(70, 26 + titleLines.length * 16 + subLines.length * 13 + (contactBits ? 12 : 0));

  doc.setFillColor(20, 36, 60);
  doc.rect(marginX, bannerTop, bannerWidth, bannerHeight, 'F');
  doc.setFillColor(244, 123, 32);
  doc.rect(marginX, bannerTop, bannerWidth, 4, 'F');

  if (logoPng) {
    try {
      doc.setFillColor(255, 255, 255);
      doc.roundedRect(marginX + 12, bannerTop + 13, 38, 38, 4, 4, 'F');
      doc.addImage(logoPng, 'PNG', marginX + 14, bannerTop + 15, 34, 34);
    } catch {
      // Ignore logo decode issues safely
    }
  }

  let cursorY = bannerTop + 23;
  doc.setTextColor(255, 255, 255);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(13.5);
  doc.text(titleLines, textOffsetX, cursorY);
  cursorY += titleLines.length * 15;

  doc.setFont('helvetica', 'normal');
  doc.setFontSize(9.2);
  doc.setTextColor(255, 222, 196);
  doc.text(subLines, textOffsetX, cursorY);
  cursorY += subLines.length * 12;

  if (contactBits) {
    doc.setFontSize(7.8);
    doc.setTextColor(203, 213, 225);
    const contactLines = doc.splitTextToSize(contactBits, maxTextWidth) as string[];
    doc.text(contactLines.slice(0, 1), textOffsetX, cursorY + 2);
  }

  return bannerTop + bannerHeight + 22;
}

export function renderWrappedMetaRows(
  doc: jsPDF,
  rows: Array<[string, string]>,
  startY: number,
  options?: { labelX?: number; valueX?: number; maxValueWidth?: number }
): number {
  const pageWidth = doc.internal.pageSize.getWidth();
  const pageHeight = doc.internal.pageSize.getHeight();
  const labelX = options?.labelX ?? 40;
  const valueX = options?.valueX ?? 162;
  const maxValueWidth = options?.maxValueWidth ?? pageWidth - valueX - 42;

  let y = startY;
  doc.setFontSize(9);

  for (const [label, rawValue] of rows) {
    const valStr = (rawValue || '—').trim() || '—';
    doc.setFont('helvetica', 'normal');
    const wrapped = doc.splitTextToSize(valStr, maxValueWidth) as string[];
    const rowHeight = Math.max(15, wrapped.length * 12 + 4);

    if (y + rowHeight > pageHeight - 62) {
      doc.addPage();
      y = 48;
    }

    doc.setFont('helvetica', 'bold');
    doc.setTextColor(71, 85, 105);
    doc.text(`${label}:`, labelX, y);

    doc.setFont('helvetica', 'normal');
    doc.setTextColor(15, 23, 42);
    doc.text(wrapped, valueX, y);
    y += rowHeight;
  }

  return y;
}

export function applyCorporatePdfFooters(doc: jsPDF, documentRef: string) {
  const branding = getSystemBranding();
  const tz = getSystemTimezone();
  const totalPages = doc.getNumberOfPages();
  const generatedStamp = formatDateTime(new Date().toISOString(), tz);

  for (let p = 1; p <= totalPages; p++) {
    doc.setPage(p);
    const pageWidth = doc.internal.pageSize.getWidth();
    const pageHeight = doc.internal.pageSize.getHeight();
    doc.setDrawColor(226, 232, 240);
    doc.line(36, pageHeight - 40, pageWidth - 36, pageHeight - 40);

    doc.setFont('helvetica', 'normal');
    doc.setFontSize(7.5);
    doc.setTextColor(100, 116, 139);
    const footerText =
      branding.document_footer_text ||
      `${branding.company_name} · Official Operational Record`;
    doc.text(`${footerText}  |  ${documentRef}`, 36, pageHeight - 26);
    doc.text(`Generated ${generatedStamp} (${tz})  ·  Page ${p} of ${totalPages}`, pageWidth - 36, pageHeight - 26, {
      align: 'right',
    });
  }
}
