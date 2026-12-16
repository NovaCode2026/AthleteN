export function formatDateDmy(
  value: Date | string | number | null | undefined,
  fallback?: string,
): string;

export function formatDateTimeDmy(
  value: Date | string | number | null | undefined,
  fallback?: string,
): string;

export function parseDmyDateInput(value: string): string | null;

export function formatDmyDateInput(value: string): string;

export function getIndiaDateIso(value?: Date | string | number): string;
export function getIndiaYearMonth(value?: Date | string | number): string;
export function getIndiaIsoWeek(value?: Date | string | number): string;
export function getIndiaMonthStartDateIso(value?: Date | string | number, monthsBack?: number): string;
export function getIndiaMonthStartTimestampIso(value?: Date | string | number, monthsBack?: number): string;

export function addDaysToDateIso(value: string, days: number): string | null;
