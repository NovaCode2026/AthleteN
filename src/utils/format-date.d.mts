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
