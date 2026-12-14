export const GM_TRUCK_BRANDS = ['Chevrolet', 'GMC'] as const;
export function isGmTruckBrand(make: string | null | undefined): boolean {
  return GM_TRUCK_BRANDS.some(brand => brand.toLowerCase() === make?.trim().toLowerCase());
}
