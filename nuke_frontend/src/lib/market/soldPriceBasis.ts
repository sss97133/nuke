/**
 * Label a recorded sale amount with its price basis when the reader already
 * carries one. Unknown or weak bases stay unlabeled — never invent "hammer".
 */
const BASIS_LABEL: Record<string, string> = {
  hammer: 'hammer',
  premium: 'w/ premium',
  buyers_premium: 'w/ premium',
  "buyer's_premium": 'w/ premium',
  gross: 'gross',
  owner_net: 'owner net',
  net: 'owner net',
};

export function soldBasisLabel(basis: string | null | undefined): string | null {
  if (!basis) return null;
  return BASIS_LABEL[basis.trim().toLowerCase()] ?? null;
}

export function formatSoldPrice(
  amount: number,
  basis?: string | null,
  money: (n: number) => string = (n) => `$${Math.round(n).toLocaleString('en-US')}`,
): string {
  const label = soldBasisLabel(basis);
  const price = money(amount);
  return label ? `${price} ${label}` : price;
}
