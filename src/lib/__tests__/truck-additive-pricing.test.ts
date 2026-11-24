import { describe, expect, it } from 'vitest';
import {
  TRUCK_ADDITIVE_FORMULA_VERSION,
  calculateSupplierPricing,
  type SupplierPricingProfile,
} from '@/lib/pricing';
import { calculateSupplierPricingWithOwnFabric } from '@/lib/own-fabric-pricing';
import { isTruckAdditiveSupplierName, withTruckAdditiveFormula } from '@/lib/truck-additive-pricing';

function truckProfile(overrides: Partial<SupplierPricingProfile> = {}): SupplierPricingProfile {
  return {
    supplierId: 'supplier-1',
    transportMode: 'truck',
    formulaVersion: 'supplier_transport_v1',
    containerPriceEur: null,
    containerVolumeM3: null,
    productMarginFactor: 2.1,
    retailMultiplierFactor: 2.4,
    truckMultiplierFactor: 1.5,
    ...overrides,
  };
}

describe('Old Wood / Irmaos Pinheiro Santos detection', () => {
  it('matches both suppliers, ignoring case, accents and spacing', () => {
    expect(isTruckAdditiveSupplierName('Old Wood')).toBe(true);
    expect(isTruckAdditiveSupplierName('  old   WOOD ')).toBe(true);
    expect(isTruckAdditiveSupplierName('OldWood')).toBe(false);
    expect(isTruckAdditiveSupplierName('Irmaos Pinheiro Santos')).toBe(true);
    expect(isTruckAdditiveSupplierName('Irmãos Pinheiro Santos')).toBe(true);
    expect(isTruckAdditiveSupplierName('Irmãos  Pinheiro-Santos')).toBe(true);
  });

  it('does not match other suppliers', () => {
    expect(isTruckAdditiveSupplierName('Sanne Juk')).toBe(false);
    expect(isTruckAdditiveSupplierName('Jardinico')).toBe(false);
    expect(isTruckAdditiveSupplierName('Old Wood Company')).toBe(false);
    expect(isTruckAdditiveSupplierName(null)).toBe(false);
    expect(isTruckAdditiveSupplierName('')).toBe(false);
  });

  it('leaves the profile of other suppliers untouched', () => {
    const profile = truckProfile();
    expect(withTruckAdditiveFormula(profile, 'Some Truck Supplier')).toBe(profile);
  });
});

describe('additive truck formula', () => {
  it('old formula stays for other truck suppliers: 100 × 1.5 × 2.1 × 2.4 = 756 → 757', () => {
    const result = calculateSupplierPricing(100, 0.5, truckProfile());
    expect(result.finalPriceCalculated).toBe(757);
  });

  it('new formula: 100 × 2.1 × 2.4 + 50 = 554 → 555', () => {
    const profile = withTruckAdditiveFormula(truckProfile(), 'Old Wood');
    expect(profile.formulaVersion).toBe(TRUCK_ADDITIVE_FORMULA_VERSION);

    const result = calculateSupplierPricing(100, 0.5, profile);
    expect(result.productPriceAfterMargin).toBe(210);
    expect(result.transportCostCalculated).toBe(50);
    expect(result.pricingSettingsSnapshot.retailBeforeTransport).toBe(504);
    expect(result.pricingSettingsSnapshot.unroundedFinalPrice).toBe(554);
    expect(result.finalPriceCalculated).toBe(555);
    expect(result.pricingSettingsSnapshot.formulaVersion).toBe(TRUCK_ADDITIVE_FORMULA_VERSION);
    expect(result.pricingSettingsSnapshot.transportMode).toBe('truck');
  });

  it('keeps the general rounding: fraction below ,50 down, from ,50 up, then + 1', () => {
    const profile = withTruckAdditiveFormula(truckProfile(), 'Irmaos Pinheiro Santos');
    // 37.2 × 2.1 = 78.12 → × 2.4 = 187.49; + 18.60 = 206.09 → 206 + 1
    expect(calculateSupplierPricing(37.2, 0.2, profile).finalPriceCalculated).toBe(207);
    // 40 × 2.1 × 2.4 = 201.6; + 20 = 221.6 → 222 + 1
    expect(calculateSupplierPricing(40, 0.2, profile).finalPriceCalculated).toBe(223);
  });

  it('does not need a volume and works whatever the stored transport mode', () => {
    for (const transportMode of ['none', 'container', 'truck'] as const) {
      const profile = withTruckAdditiveFormula(
        truckProfile({ transportMode, containerPriceEur: 7500, containerVolumeM3: 67 }),
        'Old Wood'
      );
      expect(profile.transportMode).toBe('truck');
      expect(calculateSupplierPricing(100, 0, profile).finalPriceCalculated).toBe(555);
    }
  });

  it('uses the profile factors from Management', () => {
    const profile = withTruckAdditiveFormula(
      truckProfile({ productMarginFactor: 2, retailMultiplierFactor: 2.5, truckMultiplierFactor: 1.4 }),
      'Old Wood'
    );
    // 100 × 2 × 2.5 = 500; + 100 × 0.4 = 40 → 540 → 541
    expect(calculateSupplierPricing(100, 0, profile).finalPriceCalculated).toBe(541);
  });

  it('falls back to truck multiplier 1.5 when the profile has none', () => {
    const profile = withTruckAdditiveFormula(truckProfile({ truckMultiplierFactor: null }), 'Old Wood');
    expect(calculateSupplierPricing(100, 0, profile).finalPriceCalculated).toBe(555);
  });

  it('rejects a truck multiplier below 1 and a non-positive price', () => {
    const below = withTruckAdditiveFormula(truckProfile({ truckMultiplierFactor: 0.9 }), 'Old Wood');
    expect(() => calculateSupplierPricing(100, 0, below)).toThrow();
    const profile = withTruckAdditiveFormula(truckProfile(), 'Old Wood');
    expect(() => calculateSupplierPricing(0, 0, profile)).toThrow();
  });

  it('own fabric is added to the purchase price first, so the 50 % applies to it too', () => {
    const profile = withTruckAdditiveFormula(truckProfile(), 'Old Wood');
    const result = calculateSupplierPricingWithOwnFabric(80, 0, profile, {
      fabricName: 'Test fabric',
      meters: 2,
      pricePerMeterEur: 10,
    });
    expect(result.purchasePriceEur).toBe(100);
    expect(result.finalPriceCalculated).toBe(555);
  });
});
