/**
 * Old Wood and Irmaos Pinheiro Santos: truck suppliers whose transport share
 * (50 % of the purchase price, the truck multiplier 1.5) is added AFTER the
 * margins instead of being multiplied through them.
 *
 *   old: purchasePrice × 1.5 × 2.1 × 2.4
 *   new: purchasePrice × 2.1 × 2.4 + 0.5 × purchasePrice
 *
 * then the general rounding to whole euros + €1. Requested by Sanne, confirmed
 * by Karsten on 24-11-2026; only these two suppliers. The margin (2.1), retail
 * multiplier (2.4) and truck multiplier (1.5) still come from the supplier's
 * pricing profile in Management, so they stay editable there.
 */
import {
  TRUCK_ADDITIVE_FORMULA_VERSION,
  type SupplierPricingProfile,
} from '@/lib/pricing';

export const TRUCK_ADDITIVE_SUPPLIER_NAMES = ['Old Wood', 'Irmaos Pinheiro Santos'] as const;

/** Lowercase, accents stripped (Irmãos → irmaos), punctuation and extra spaces removed. */
function normalizeSupplierName(value: string | null | undefined): string {
  return (value ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

const NORMALIZED_NAMES = new Set(TRUCK_ADDITIVE_SUPPLIER_NAMES.map(normalizeSupplierName));

export function isTruckAdditiveSupplierName(name: string | null | undefined): boolean {
  return NORMALIZED_NAMES.has(normalizeSupplierName(name));
}

/**
 * Profile used to price a quote: for Old Wood / Irmaos Pinheiro Santos the
 * stored profile is kept (margins, truck multiplier) but priced with the
 * additive truck formula. Other suppliers get their profile unchanged.
 */
export function withTruckAdditiveFormula(
  profile: SupplierPricingProfile,
  supplierName: string | null | undefined
): SupplierPricingProfile {
  if (!isTruckAdditiveSupplierName(supplierName)) {
    return profile;
  }
  return { ...profile, transportMode: 'truck', formulaVersion: TRUCK_ADDITIVE_FORMULA_VERSION };
}
