/**
 * E-mail addresses and phone numbers in listing prose, replaced for readers who are not tied to the vehicle.
 * Same two patterns as the database's text_redact_contact (and redactContact in supabase/functions/extract-ebay-motors/
 * deletedMembers.ts). The stored text stays as captured, so every public reader of vehicles.description goes through this.
 */
export const CONTACT_REDACTED = '[contact through Nuke]';

export function redactContact(text: string): string {
  return text
    .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}/g, CONTACT_REDACTED)
    .replace(/(\(\d{3}\)|\b\d{3})[-. )]*\d{3}[-. ]*\d{4}(?![0-9])/g, CONTACT_REDACTED);
}

/** A vehicles row as the public may read it: the description without contact details. */
export function publicVehicleRow<T extends Record<string, unknown>>(row: T): T {
  return typeof row.description === 'string' ? { ...row, description: redactContact(row.description) } : row;
}
