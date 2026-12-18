import { useEffect, useRef, useState } from "react";
import { formatDateDmy, formatDmyDateInput, parseDmyDateInput } from "../utils/format-date.mjs";

type DateFieldProps = {
  label: string;
  value: string;
  onChange: (isoDate: string) => void;
  minDate?: string;
  maxDate?: string;
  required?: boolean;
  readOnly?: boolean;
};

export default function DateField({ label, value, onChange, minDate, maxDate, required, readOnly }: DateFieldProps) {
  const pickerRef = useRef<HTMLInputElement>(null);
  const editingRef = useRef(false);
  const [typed, setTyped] = useState(() => formatDateDmy(value, ""));
  const [error, setError] = useState("");

  useEffect(() => {
    if (!editingRef.current) setTyped(formatDateDmy(value, ""));
  }, [value]);

  function validateAndCommit(next: string) {
    if (!next) {
      setError("");
      onChange("");
      return;
    }
    const iso = parseDmyDateInput(next);
    if (!iso) {
      setError(next.length === 10 ? "Enter a valid date in DD-MM-YYYY format." : "");
      onChange("");
      return;
    }
    if (minDate && iso < minDate) {
      setError(`Choose a date on or after ${formatDateDmy(minDate)}.`);
      onChange("");
      return;
    }
    if (maxDate && iso > maxDate) {
      setError(`Choose a date on or before ${formatDateDmy(maxDate)}.`);
      onChange("");
      return;
    }
    setError("");
    onChange(iso);
  }

  function onType(raw: string) {
    editingRef.current = true;
    const next = formatDmyDateInput(raw);
    setTyped(next);
    validateAndCommit(next);
  }

  function openPicker() {
    if (readOnly) return;
    const picker = pickerRef.current;
    if (!picker) return;
    try {
      if (typeof picker.showPicker === "function") picker.showPicker();
      else picker.click();
    } catch {
      picker.click();
    }
  }

  return (
    <label className="field athleten-date-field">
      <span>{label}{required ? " *" : ""}</span>
      <span className="athleten-date-row">
        <input
          aria-label={label}
          aria-invalid={Boolean(error)}
          aria-describedby={error ? `${label.replace(/\W+/g, "-")}-date-error` : undefined}
          autoComplete="off"
          inputMode="numeric"
          maxLength={10}
          placeholder="DD-MM-YYYY"
          readOnly={readOnly}
          required={required}
          type="text"
          value={typed}
          onFocus={() => { editingRef.current = true; }}
          onBlur={() => { validateAndCommit(typed); editingRef.current = false; }}
          onChange={(event) => onType(event.target.value)}
        />
        <button
          aria-label={`Choose ${label}`}
          className="athleten-date-picker-button"
          disabled={readOnly}
          type="button"
          onClick={openPicker}
        >
          <span aria-hidden="true">▦</span>
        </button>
        <input
          ref={pickerRef}
          aria-label={`${label} calendar picker`}
          className="athleten-date-picker-native"
          max={maxDate}
          min={minDate}
          tabIndex={-1}
          type="date"
          value={value}
          onChange={(event) => {
            const iso = event.target.value;
            const dmy = iso ? formatDateDmy(iso, "") : "";
            setTyped(dmy);
            validateAndCommit(dmy);
          }}
        />
      </span>
      {error ? <small className="athleten-date-error" id={`${label.replace(/\W+/g, "-")}-date-error`} role="alert">{error}</small> : null}
    </label>
  );
}
