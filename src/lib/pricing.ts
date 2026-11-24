/**
 * Pricing defaults and calculations.
 * All calculations are server-side only.
 */

export type TransportMode = 'none' | 'container' | 'truck';

export interface PricingSettings {
  containerPriceEur: number;
  containerVolumeM3: number;
  productMarginFactor: number;
  /** Legacy name. Semantically this is the retail multiplier. */
  shippingMarginFactor: number;
}

export interface SupplierPricingProfile {
  supplierId: string;
  transportMode: TransportMode;
  formulaVersion: string;
  containerPriceEur: number | null;
  containerVolumeM3: number | null;
  productMarginFactor: number;
  retailMultiplierFactor: number;
  truckMultiplierFactor: number | null;
}

export interface SupplierPricingResult {
  /** Legacy column alias. For non-container modes this is 0. */
  shippingCostCalculated: number;
  transportCostCalculated: number;
  productPriceAfterMargin: number;
  costIncludingTransport: number;
  transportAdjustedBasePrice: number | null;
  finalPriceCalculated: number;
  pricingSettingsSnapshot: Record<string, unknown>;
}

export const DEFAULT_PRICING_SETTINGS: PricingSettings = {
  containerPriceEur: 7500,
  containerVolumeM3: 67,
  productMarginFactor: 2.1,
  shippingMarginFactor: 2.4,
};

export const DEFAULT_TRUCK_MULTIPLIER_FACTOR = 1.5;
export const SUPPLIER_PRICING_FORMULA_VERSION = 'supplier_transport_v1';
/** Truck variant: transport share added after the margins instead of multiplied in. */
export const TRUCK_ADDITIVE_FORMULA_VERSION = 'truck_additive_v1';

function roundTo(value: number, decimals: number): number {
  const factor = 10 ** decimals;
  return Math.round(value * factor) / factor;
}

/** Added after rounding the retail price to whole euros. */
export const RETAIL_PRICE_ROUNDING_SURCHARGE_EUR = 1;
export const RETAIL_PRICE_ROUNDING = 'round_to_euro_plus_1';

/**
 * Every final (retail) price is rounded to whole euros (below ,50 down, from ,50 up)
 * and then gets € 1 extra, so quotes show clean prices: 100,48 → 101, 100,51 → 102.
 */
export function roundRetailPrice(value: number): number {
  return Math.round(roundTo(value, 2)) + RETAIL_PRICE_ROUNDING_SURCHARGE_EUR;
}

function assertPositiveNumber(value: number | null, label: string): asserts value is number {
  if (!Number.isFinite(value) || value === null || value <= 0) {
    throw new Error(`${label} must be a positive number.`);
  }
}

export function calculateVolumeM3FromCm(lengthCm: number, widthCm: number, heightCm: number): number {
  assertPositiveNumber(lengthCm, 'Length');
  assertPositiveNumber(widthCm, 'Width');
  assertPositiveNumber(heightCm, 'Height');

  return roundTo((lengthCm * widthCm * heightCm) / 1_000_000, 6);
}

/** Without transport the supplier volume is not used, so no dimensions are asked (e.g. Jardinico). */
export function isDimensionlessTransportMode(mode: TransportMode): boolean {
  return mode === 'none';
}

function baseSnapshot(profile: SupplierPricingProfile) {
  return {
    formulaVersion: profile.formulaVersion || SUPPLIER_PRICING_FORMULA_VERSION,
    transportMode: profile.transportMode,
    containerPriceEur: profile.containerPriceEur,
    containerVolumeM3: profile.containerVolumeM3,
    productMarginFactor: profile.productMarginFactor,
    retailMultiplierFactor: profile.retailMultiplierFactor,
    truckMultiplierFactor: profile.truckMultiplierFactor,
  };
}

function calculateContainerPricing(
  basePrice: number,
  volumeM3: number,
  profile: SupplierPricingProfile
): SupplierPricingResult {
  assertPositiveNumber(profile.containerPriceEur, 'Container price');
  assertPositiveNumber(profile.containerVolumeM3, 'Container volume');

  const transportCostCalculated = roundTo((profile.containerPriceEur / profile.containerVolumeM3) * volumeM3, 3);
  const productPriceAfterMargin = roundTo(basePrice * profile.productMarginFactor, 2);
  const costIncludingTransport = roundTo(productPriceAfterMargin + transportCostCalculated, 2);
  const unroundedFinalPrice = roundTo(costIncludingTransport * profile.retailMultiplierFactor, 2);
  const finalPriceCalculated = roundRetailPrice(unroundedFinalPrice);

  return {
    shippingCostCalculated: transportCostCalculated,
    transportCostCalculated,
    productPriceAfterMargin,
    costIncludingTransport,
    transportAdjustedBasePrice: null,
    finalPriceCalculated,
    pricingSettingsSnapshot: { ...baseSnapshot(profile), unroundedFinalPrice, rounding: RETAIL_PRICE_ROUNDING },
  };
}

function calculateNoTransportPricing(
  basePrice: number,
  profile: SupplierPricingProfile
): SupplierPricingResult {
  const productPriceAfterMargin = roundTo(basePrice * profile.productMarginFactor, 2);
  const unroundedFinalPrice = roundTo(productPriceAfterMargin * profile.retailMultiplierFactor, 2);
  const finalPriceCalculated = roundRetailPrice(unroundedFinalPrice);

  return {
    shippingCostCalculated: 0,
    transportCostCalculated: 0,
    productPriceAfterMargin,
    costIncludingTransport: productPriceAfterMargin,
    transportAdjustedBasePrice: null,
    finalPriceCalculated,
    pricingSettingsSnapshot: { ...baseSnapshot(profile), unroundedFinalPrice, rounding: RETAIL_PRICE_ROUNDING },
  };
}

function calculateTruckPricing(
  basePrice: number,
  profile: SupplierPricingProfile
): SupplierPricingResult {
  const truckMultiplierFactor = profile.truckMultiplierFactor ?? DEFAULT_TRUCK_MULTIPLIER_FACTOR;
  assertPositiveNumber(truckMultiplierFactor, 'Truck multiplier');

  const transportAdjustedBasePrice = roundTo(basePrice * truckMultiplierFactor, 2);
  const productPriceAfterMargin = roundTo(transportAdjustedBasePrice * profile.productMarginFactor, 2);
  const unroundedFinalPrice = roundTo(productPriceAfterMargin * profile.retailMultiplierFactor, 2);
  const finalPriceCalculated = roundRetailPrice(unroundedFinalPrice);

  return {
    shippingCostCalculated: 0,
    transportCostCalculated: 0,
    productPriceAfterMargin,
    costIncludingTransport: transportAdjustedBasePrice,
    transportAdjustedBasePrice,
    finalPriceCalculated,
    pricingSettingsSnapshot: {
      ...baseSnapshot({ ...profile, truckMultiplierFactor }),
      transportAdjustedBasePrice,
      unroundedFinalPrice,
      rounding: RETAIL_PRICE_ROUNDING,
    },
  };
}

/**
 * Truck variant with the transport share added after the margins (Old Wood,
 * Irmaos Pinheiro Santos; see `src/lib/truck-additive-pricing.ts`).
 * The truck multiplier (1.5) is read as "+50 % of the purchase price for transport":
 *
 * productPriceAfterMargin = basePrice * productMarginFactor
 * retailBeforeTransport   = productPriceAfterMargin * retailMultiplierFactor
 * transportSurcharge      = basePrice * (truckMultiplierFactor - 1)
 * retailPrice             = roundRetailPrice(retailBeforeTransport + transportSurcharge)
 *
 * The supplier volume is not used, like the regular truck formula.
 */
function calculateTruckAdditivePricing(
  basePrice: number,
  profile: SupplierPricingProfile
): SupplierPricingResult {
  const truckMultiplierFactor = profile.truckMultiplierFactor ?? DEFAULT_TRUCK_MULTIPLIER_FACTOR;
  assertPositiveNumber(truckMultiplierFactor, 'Truck multiplier');
  if (truckMultiplierFactor < 1) {
    throw new Error('Truck multiplier must be at least 1.');
  }

  const transportSurchargeShare = roundTo(truckMultiplierFactor - 1, 6);
  const productPriceAfterMargin = roundTo(basePrice * profile.productMarginFactor, 2);
  const retailBeforeTransport = roundTo(productPriceAfterMargin * profile.retailMultiplierFactor, 2);
  const transportSurcharge = roundTo(basePrice * transportSurchargeShare, 2);
  const unroundedFinalPrice = roundTo(retailBeforeTransport + transportSurcharge, 2);
  const finalPriceCalculated = roundRetailPrice(unroundedFinalPrice);

  return {
    shippingCostCalculated: 0,
    transportCostCalculated: transportSurcharge,
    productPriceAfterMargin,
    costIncludingTransport: productPriceAfterMargin,
    transportAdjustedBasePrice: null,
    finalPriceCalculated,
    pricingSettingsSnapshot: {
      ...baseSnapshot({ ...profile, transportMode: 'truck', truckMultiplierFactor }),
      formulaVersion: TRUCK_ADDITIVE_FORMULA_VERSION,
      transportSurchargeShare,
      transportSurcharge,
      retailBeforeTransport,
      unroundedFinalPrice,
      rounding: RETAIL_PRICE_ROUNDING,
      formula:
        'round(basePrice * productMarginFactor * retailMultiplierFactor + basePrice * (truckMultiplierFactor - 1)) + 1',
    },
  };
}

/**
 * Supplier-level pricing.
 *
 * Container formula:
 * transportCost = (containerPriceEur / containerVolumeM3) * volumeM3
 * productPriceAfterMargin = basePrice * productMarginFactor
 * costIncludingTransport = productPriceAfterMargin + transportCost
 * retailPrice = roundRetailPrice(costIncludingTransport * retailMultiplierFactor)
 *
 * Truck formula:
 * transportAdjustedBasePrice = basePrice * truckMultiplierFactor
 * productPriceAfterMargin = transportAdjustedBasePrice * productMarginFactor
 * retailPrice = roundRetailPrice(productPriceAfterMargin * retailMultiplierFactor)
 *
 * No transport formula:
 * productPriceAfterMargin = basePrice * productMarginFactor
 * retailPrice = roundRetailPrice(productPriceAfterMargin * retailMultiplierFactor)
 *
 * Profiles with formulaVersion TRUCK_ADDITIVE_FORMULA_VERSION use the additive
 * truck formula above, whatever their transport mode.
 */
export function calculateSupplierPricing(
  basePrice: number,
  volumeM3: number,
  profile: SupplierPricingProfile
): SupplierPricingResult {
  assertPositiveNumber(basePrice, 'Supplier base price');
  assertPositiveNumber(profile.productMarginFactor, 'Product margin');
  assertPositiveNumber(profile.retailMultiplierFactor, 'Retail multiplier');

  if (profile.formulaVersion === TRUCK_ADDITIVE_FORMULA_VERSION) {
    return calculateTruckAdditivePricing(basePrice, profile);
  }

  if (!isDimensionlessTransportMode(profile.transportMode)) {
    assertPositiveNumber(volumeM3, 'Supplier volume');
  }

  if (profile.transportMode === 'container') {
    return calculateContainerPricing(basePrice, volumeM3, profile);
  }

  if (profile.transportMode === 'truck') {
    return calculateTruckPricing(basePrice, profile);
  }

  return calculateNoTransportPricing(basePrice, profile);
}
