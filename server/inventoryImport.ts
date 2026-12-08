import ExcelJS from 'exceljs';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  EQUIPMENT_CONDITIONS,
  MANUAL_OPERATIONAL_STATUSES,
  type BulkImportValidationResult,
  type EquipmentCondition,
  type EquipmentStatus,
  type EquipmentType,
  type ValidatedImportRow,
} from '../src/types/tcems.ts';

const MAX_IMPORT_ROWS = 500;
const DATE_REGEX = /^\d{4}-\d{2}-\d{2}$/;

function normalizeHeader(raw: string): string {
  return raw
    .replace(/^\uFEFF/, '')
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '_');
}

function cellToString(value: ExcelJS.CellValue): string {
  if (value === null || value === undefined) return '';
  if (value instanceof Date) {
    return value.toISOString().slice(0, 10);
  }
  if (typeof value === 'object') {
    if ('text' in value && typeof value.text === 'string') return value.text.trim();
    if ('result' in value && value.result !== undefined && value.result !== null) {
      return String(value.result).trim();
    }
    if ('richText' in value && Array.isArray(value.richText)) {
      return value.richText.map((part) => part.text || '').join('').trim();
    }
  }
  return String(value).trim();
}

export function parseCsvRows(csvText: string): string[][] {
  const cleaned = csvText.replace(/^\uFEFF/, '');
  const rows: string[][] = [];
  let currentRow: string[] = [];
  let currentField = '';
  let inQuotes = false;

  for (let i = 0; i < cleaned.length; i += 1) {
    const ch = cleaned[i];
    const next = cleaned[i + 1];

    if (inQuotes) {
      if (ch === '"' && next === '"') {
        currentField += '"';
        i += 1;
      } else if (ch === '"') {
        inQuotes = false;
      } else {
        currentField += ch;
      }
    } else if (ch === '"') {
      inQuotes = true;
    } else if (ch === ',') {
      currentRow.push(currentField.trim());
      currentField = '';
    } else if (ch === '\r' && next === '\n') {
      currentRow.push(currentField.trim());
      if (currentRow.some((cell) => cell !== '')) rows.push(currentRow);
      currentRow = [];
      currentField = '';
      i += 1;
    } else if (ch === '\n' || ch === '\r') {
      currentRow.push(currentField.trim());
      if (currentRow.some((cell) => cell !== '')) rows.push(currentRow);
      currentRow = [];
      currentField = '';
    } else {
      currentField += ch;
    }
  }

  currentRow.push(currentField.trim());
  if (currentRow.some((cell) => cell !== '')) {
    rows.push(currentRow);
  }

  return rows;
}

export async function parseSpreadsheetFile(
  fileName: string,
  fileBase64: string
): Promise<Array<Record<string, string>>> {
  const lowerName = fileName.trim().toLowerCase();
  const buffer = Buffer.from(fileBase64, 'base64');

  if (buffer.length === 0) {
    throw new Error('Uploaded file is empty.');
  }
  if (buffer.length > 4 * 1024 * 1024) {
    throw new Error('File exceeds the 4 MB import limit.');
  }

  let rawRows: string[][] = [];

  if (lowerName.endsWith('.csv')) {
    rawRows = parseCsvRows(buffer.toString('utf8'));
  } else if (lowerName.endsWith('.xlsx')) {
    const workbook = new ExcelJS.Workbook();
    await workbook.xlsx.load(buffer as unknown as ArrayBuffer);
    const worksheet = workbook.worksheets[0];
    if (!worksheet) {
      throw new Error('Excel workbook does not contain any worksheets.');
    }
    worksheet.eachRow({ includeEmpty: false }, (row) => {
      const cells: string[] = [];
      const colCount = Math.max(row.cellCount, row.actualCellCount, 14);
      for (let c = 1; c <= colCount; c += 1) {
        cells.push(cellToString(row.getCell(c).value));
      }
      if (cells.some((val) => val !== '')) {
        rawRows.push(cells);
      }
    });
  } else {
    throw new Error('Unsupported file format. Upload a .csv or .xlsx spreadsheet.');
  }

  if (rawRows.length < 2) {
    throw new Error('Spreadsheet must include a header row and at least one equipment row.');
  }
  if (rawRows.length - 1 > MAX_IMPORT_ROWS) {
    throw new Error(`Bulk import is limited to ${MAX_IMPORT_ROWS} rows per upload.`);
  }

  const headers = rawRows[0].map(normalizeHeader);
  const objects: Array<Record<string, string>> = [];

  for (let i = 1; i < rawRows.length; i += 1) {
    const row = rawRows[i];
    if (!row.some((v) => v !== '')) continue;
    const obj: Record<string, string> = {};
    for (let c = 0; c < headers.length; c += 1) {
      const key = headers[c];
      if (key) {
        obj[key] = (row[c] ?? '').trim();
      }
    }
    objects.push(obj);
  }

  return objects;
}

function pickField(row: Record<string, string>, keys: string[]): string {
  for (const key of keys) {
    if (row[key] !== undefined && row[key] !== '') {
      return row[key].trim();
    }
  }
  return '';
}

function matchCondition(raw: string): EquipmentCondition | null {
  if (!raw) return 'New';
  const found = EQUIPMENT_CONDITIONS.find((c) => c.toLowerCase() === raw.trim().toLowerCase());
  return found ?? null;
}

function matchStatus(raw: string): EquipmentStatus | null {
  if (!raw) return 'Available';
  const found = MANUAL_OPERATIONAL_STATUSES.find((s) => s.toLowerCase() === raw.trim().toLowerCase());
  return found ?? null;
}

export async function validateBulkInventoryRows(
  userClient: SupabaseClient,
  fileName: string,
  fileBase64: string
): Promise<BulkImportValidationResult> {
  const parsedObjects = await parseSpreadsheetFile(fileName, fileBase64);

  const [{ data: typesData, error: typeErr }, { data: existingItems, error: itemErr }] = await Promise.all([
    userClient
      .from('equipment_types')
      .select('*, category:equipment_categories!inner(id, is_active)')
      .eq('is_active', true)
      .eq('category.is_active', true),
    userClient.from('equipment_items').select('kit_serial_number, ut_id, router_serial_number'),
  ]);

  if (typeErr || itemErr) {
    throw new Error('Unable to validate import against current inventory catalog.');
  }

  const activeTypes = (typesData || []) as EquipmentType[];
  const bySku = new Map<string, EquipmentType>();
  const byIdentity = new Map<string, EquipmentType>();
  const byName = new Map<string, EquipmentType[]>();

  for (const t of activeTypes) {
    bySku.set(t.sku_code.toUpperCase(), t);
    byIdentity.set(
      `${t.name.trim().toLowerCase()}|${t.manufacturer.trim().toLowerCase()}|${t.model.trim().toLowerCase()}`,
      t
    );
    const list = byName.get(t.name.trim().toLowerCase()) || [];
    list.push(t);
    byName.set(t.name.trim().toLowerCase(), list);
  }

  const dbKitSerials = new Set<string>();
  const dbUtIds = new Set<string>();
  const dbRouterSerials = new Set<string>();
  for (const existing of existingItems || []) {
    if (existing.kit_serial_number) dbKitSerials.add(existing.kit_serial_number.trim().toUpperCase());
    if (existing.ut_id) dbUtIds.add(existing.ut_id.trim().toUpperCase());
    if (existing.router_serial_number) dbRouterSerials.add(existing.router_serial_number.trim().toUpperCase());
  }

  const fileKitSerials = new Map<string, number>();
  const fileUtIds = new Map<string, number>();
  const fileRouterSerials = new Map<string, number>();

  const todayStr = new Date().toISOString().slice(0, 10);
  const validatedRows: ValidatedImportRow[] = [];

  parsedObjects.forEach((raw, idx) => {
    const rowNumber = idx + 2;
    const errors: string[] = [];

    const skuInput = pickField(raw, ['sku_code', 'sku', 'equipment_sku', 'type_code']).toUpperCase();
    const nameInput = pickField(raw, ['equipment_name', 'name', 'equipment']);
    const mfgInput = pickField(raw, ['manufacturer', 'make']);
    const modelInput = pickField(raw, ['model']);

    let matchedType: EquipmentType | undefined;
    if (skuInput) {
      matchedType = bySku.get(skuInput);
      if (!matchedType) {
        errors.push(`Unknown or inactive SKU code "${skuInput}".`);
      }
    } else if (nameInput && mfgInput && modelInput) {
      matchedType = byIdentity.get(
        `${nameInput.toLowerCase()}|${mfgInput.toLowerCase()}|${modelInput.toLowerCase()}`
      );
      if (!matchedType) {
        errors.push(`Equipment type "${nameInput} (${mfgInput} ${modelInput})" not found in catalog.`);
      }
    } else if (nameInput) {
      const candidates = byName.get(nameInput.toLowerCase()) || [];
      if (candidates.length === 1) {
        matchedType = candidates[0];
      } else if (candidates.length > 1) {
        errors.push(`Multiple equipment types match "${nameInput}". Provide sku_code.`);
      } else {
        errors.push(`Equipment type "${nameInput}" not found. Register the equipment type first.`);
      }
    } else {
      errors.push('Missing sku_code or equipment_name.');
    }

    const conditionRaw = pickField(raw, ['condition']);
    const condition = matchCondition(conditionRaw);
    if (!condition) {
      errors.push(`Invalid condition "${conditionRaw}". Allowed: ${EQUIPMENT_CONDITIONS.join(', ')}.`);
    }

    const statusRaw = pickField(raw, ['status', 'equipment_status']);
    const status = matchStatus(statusRaw);
    if (!status) {
      errors.push(
        `Invalid status "${statusRaw}". Manual import allows only: ${MANUAL_OPERATIONAL_STATUSES.join(', ')}.`
      );
    }

    const currentLocation = pickField(raw, ['current_location', 'location', 'warehouse_location']);
    if (!currentLocation) {
      errors.push('current_location is required.');
    }

    const dateRaw = pickField(raw, ['date_received', 'received_date']);
    const dateReceived = dateRaw || todayStr;
    if (!DATE_REGEX.test(dateReceived) || Number.isNaN(new Date(`${dateReceived}T00:00:00Z`).getTime())) {
      errors.push(`Invalid date_received "${dateRaw}". Expected YYYY-MM-DD.`);
    }

    const qtyRaw = pickField(raw, ['quantity', 'qty']);
    let quantity = qtyRaw ? Number(qtyRaw) : 1;
    if (!Number.isInteger(quantity) || quantity < 1) {
      errors.push(`Invalid quantity "${qtyRaw}". Must be a positive integer >= 1.`);
      quantity = 1;
    }

    const kitSerial = pickField(raw, ['kit_serial_number', 'kit_serial', 'serial_number']) || null;
    const utId = pickField(raw, ['ut_id', 'utid']) || null;
    const routerSerial = pickField(raw, ['router_serial_number', 'router_serial']) || null;
    const notes = pickField(raw, ['notes', 'additional_notes']);

    if (matchedType) {
      if (matchedType.tracking_mode === 'serialized') {
        if (qtyRaw && quantity !== 1) {
          errors.push('Serialized equipment must have quantity = 1.');
        }
        quantity = 1;
        if (matchedType.requires_kit_serial && !kitSerial) {
          errors.push(`${matchedType.sku_code} requires kit_serial_number.`);
        }
        if (matchedType.requires_ut_id && !utId) {
          errors.push(`${matchedType.sku_code} requires ut_id.`);
        }
        if (matchedType.requires_router_serial && !routerSerial) {
          errors.push(`${matchedType.sku_code} requires router_serial_number.`);
        }
        if (!kitSerial && !utId && !routerSerial) {
          errors.push('Serialized equipment requires an appropriate serial identifier.');
        }
      } else if (kitSerial || utId || routerSerial) {
        errors.push('Quantity-based accessories cannot include serial numbers or UT IDs.');
      }
    }

    if (kitSerial) {
      const key = kitSerial.toUpperCase();
      if (dbKitSerials.has(key)) {
        errors.push(`Duplicate Kit Serial "${kitSerial}" already exists in inventory.`);
      } else if (fileKitSerials.has(key)) {
        errors.push(`Duplicate Kit Serial "${kitSerial}" also appears on row ${fileKitSerials.get(key)}.`);
      } else {
        fileKitSerials.set(key, rowNumber);
      }
    }

    if (utId) {
      const key = utId.toUpperCase();
      if (dbUtIds.has(key)) {
        errors.push(`Duplicate UT ID "${utId}" already exists in inventory.`);
      } else if (fileUtIds.has(key)) {
        errors.push(`Duplicate UT ID "${utId}" also appears on row ${fileUtIds.get(key)}.`);
      } else {
        fileUtIds.set(key, rowNumber);
      }
    }

    if (routerSerial) {
      const key = routerSerial.toUpperCase();
      if (dbRouterSerials.has(key)) {
        errors.push(`Duplicate Router Serial "${routerSerial}" already exists in inventory.`);
      } else if (fileRouterSerials.has(key)) {
        errors.push(`Duplicate Router Serial "${routerSerial}" also appears on row ${fileRouterSerials.get(key)}.`);
      } else {
        fileRouterSerials.set(key, rowNumber);
      }
    }

    validatedRows.push({
      rowNumber,
      valid: errors.length === 0,
      errors,
      normalized: {
        equipment_type_id: matchedType?.id ?? null,
        sku_code: matchedType?.sku_code ?? skuInput,
        equipment_name: matchedType?.name ?? nameInput,
        tracking_mode: matchedType?.tracking_mode ?? null,
        condition: condition ?? 'New',
        current_location: currentLocation,
        date_received: dateReceived,
        quantity,
        status: status ?? 'Available',
        kit_serial_number: kitSerial,
        ut_id: utId,
        router_serial_number: routerSerial,
        notes,
      },
    });
  });

  const validCount = validatedRows.filter((r) => r.valid).length;
  const invalidCount = validatedRows.length - validCount;

  return {
    fileName,
    totalRows: validatedRows.length,
    validCount,
    invalidCount,
    canCommit: validCount > 0 && invalidCount === 0,
    rows: validatedRows,
  };
}

export async function generateImportTemplateBuffer(
  format: 'csv' | 'xlsx',
  sampleSkus: Array<{ sku_code: string; name: string; tracking_mode: string }>
): Promise<{ contentType: string; fileName: string; body: Buffer }> {
  const headers = [
    'sku_code',
    'equipment_name',
    'condition',
    'current_location',
    'date_received',
    'quantity',
    'status',
    'kit_serial_number',
    'ut_id',
    'router_serial_number',
    'notes',
  ];
  const today = new Date().toISOString().slice(0, 10);
  const serSample = sampleSkus.find((s) => s.tracking_mode === 'serialized');
  const qtySample = sampleSkus.find((s) => s.tracking_mode === 'quantity');

  const sampleRows = [
    [
      serSample?.sku_code || 'SLK-ENT-KIT',
      serSample?.name || 'Starlink Enterprise Kit',
      'New',
      'HQ Warehouse · Rack A1',
      today,
      '1',
      'Available',
      'KIT-2026-0001',
      'UT-2026-0001',
      'RTR-2026-0001',
      'Fictional template example (serialized)',
    ],
    [
      qtySample?.sku_code || 'CBL-CAT6A-10M',
      qtySample?.name || 'Cat6A Shielded Patch Cable 10m',
      'New',
      'HQ Warehouse · Bin B2',
      today,
      '20',
      'Available',
      '',
      '',
      '',
      'Fictional template example (quantity)',
    ],
  ];

  if (format === 'xlsx') {
    const workbook = new ExcelJS.Workbook();
    const sheet = workbook.addWorksheet('Inventory Import');
    sheet.addRow(headers);
    for (const r of sampleRows) sheet.addRow(r);
    const buf = Buffer.from(await workbook.xlsx.writeBuffer());
    return {
      contentType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      fileName: 'tcems-inventory-import-template.xlsx',
      body: buf,
    };
  }

  const csvLines = [headers.join(','), ...sampleRows.map((r) => r.map((v) => `"${v.replace(/"/g, '""')}"`).join(','))];
  return {
    contentType: 'text/csv; charset=utf-8',
    fileName: 'tcems-inventory-import-template.csv',
    body: Buffer.from(csvLines.join('\n'), 'utf8'),
  };
}
