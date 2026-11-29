import { useMemo, useState } from "react";

type Props = {
  value: string;
  onChange: (isoDate: string) => void;
  id?: string;
  name?: string;
  placeholder?: string;
  required?: boolean;
  disabled?: boolean;
  readOnly?: boolean;
  max?: string;
  min?: string;
  className?: string;
  "aria-label"?: string;
};

function isoToDisplay(value: string) {
  const match = String(value || "").match(/^(\d{4})-(\d{2})-(\d{2})$/);
  return match ? `${match[3]}-${match[2]}-${match[1]}` : "";
}
function digitsToDisplay(value: string) {
  const digits = value.replace(/\D/g, "").slice(0, 8);
  if (digits.length <= 2) return digits.length === 2 ? `${digits}-` : digits;
  if (digits.length <= 4) return `${digits.slice(0, 2)}-${digits.slice(2)}${digits.length === 4 ? "-" : ""}`;
  return `${digits.slice(0, 2)}-${digits.slice(2, 4)}-${digits.slice(4)}`;
}
function displayToIso(value: string, min?: string, max?: string) {
  const match = value.match(/^(\d{2})-(\d{2})-(\d{4})$/);
  if (!match) return "";
  const day = Number(match[1]), month = Number(match[2]), year = Number(match[3]);
  const date = new Date(Date.UTC(year, month - 1, day));
  if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return "";
  const iso = date.toISOString().slice(0, 10);
  if ((min && iso < min) || (max && iso > max)) return "";
  return iso;
}

export default function DateInput({ value, onChange, id, name, placeholder = "DD-MM-YYYY", required, disabled, readOnly, max, min, className, "aria-label": ariaLabel }: Props) {
  const [draft, setDraft] = useState("");
  const display = useMemo(() => isoToDisplay(value), [value]);
  const shown = draft || display;
  function handleChange(next: string) {
    const formatted = digitsToDisplay(next);
    setDraft(formatted);
    const iso = displayToIso(formatted, min, max);
    if (iso) onChange(iso);
    else if (!formatted.replace(/\D/g, "")) onChange("");
  }
  function handleBlur() {
    setDraft("");
  }
  return <input id={id} name={name} type="text" inputMode="numeric" autoComplete="off" value={shown} onChange={e => handleChange(e.target.value)} onBlur={handleBlur} placeholder={placeholder} required={required} disabled={disabled} readOnly={readOnly} maxLength={10} className={className} aria-label={ariaLabel} aria-invalid={Boolean(shown && shown.replace(/\D/g, "").length === 8 && !displayToIso(shown, min, max))} data-date-format="DD-MM-YYYY" />;
}
