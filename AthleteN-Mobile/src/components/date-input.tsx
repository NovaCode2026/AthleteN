import { useMemo, useState } from 'react';
import { TextInput, type TextInputProps } from 'react-native';

type Props = Omit<TextInputProps, 'value' | 'onChangeText' | 'keyboardType'> & {
  value: string;
  onChangeText: (isoDate: string) => void;
};

function isoToDisplay(value: string) {
  const match = String(value || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
  return match ? `${match[3]}-${match[2]}-${match[1]}` : '';
}
function formatDigits(value: string) {
  const digits = value.replace(/\D/g, '').slice(0, 8);
  if (digits.length <= 2) return digits.length === 2 ? `${digits}-` : digits;
  if (digits.length <= 4) return `${digits.slice(0,2)}-${digits.slice(2)}${digits.length === 4 ? '-' : ''}`;
  return `${digits.slice(0,2)}-${digits.slice(2,4)}-${digits.slice(4)}`;
}
function parseDate(value: string) {
  const match = value.match(/^(\d{2})-(\d{2})-(\d{4})$/);
  if (!match) return '';
  const day = Number(match[1]), month = Number(match[2]), year = Number(match[3]);
  const date = new Date(Date.UTC(year, month - 1, day));
  if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return '';
  return date.toISOString().slice(0, 10);
}
export default function DateInput({ value, onChangeText, ...props }: Props) {
  const [draft, setDraft] = useState('');
  const display = useMemo(() => isoToDisplay(value), [value]);
  const shown = draft || display;
  return <TextInput {...props} value={shown} keyboardType="number-pad" maxLength={10} onChangeText={raw => {
    const formatted = formatDigits(raw);
    setDraft(formatted);
    const iso = parseDate(formatted);
    if (iso) onChangeText(iso);
    else if (!formatted.replace(/\D/g, '')) onChangeText('');
  }} onBlur={() => { setDraft(''); props.onBlur?.(); }} placeholder={props.placeholder || 'DD-MM-YYYY'} autoCorrect={false} />;
}
