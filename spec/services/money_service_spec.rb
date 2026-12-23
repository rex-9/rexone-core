# frozen_string_literal: true

require "rails_helper"

RSpec.describe MoneyService, type: :service do
  describe ".normalize_currency" do
    it "lowercases and trims currency codes and defaults blank values to usd" do
      expect(described_class.normalize_currency(" USD ")).to eq("usd")
      expect(described_class.normalize_currency(:MMK)).to eq("mmk")
      expect(described_class.normalize_currency(nil)).to eq("usd")
      expect(described_class.normalize_currency("   ")).to eq("usd")
    end
  end

  describe "currency decimal metadata" do
    it "identifies zero-decimal, two-decimal, and three-decimal currencies" do
      expect(described_class.zero_decimal?("mmk")).to be(true)
      expect(described_class.zero_decimal?("JPY")).to be(true)
      expect(described_class.zero_decimal?("usd")).to be(false)

      expect(described_class.three_decimal?("kwd")).to be(true)
      expect(described_class.three_decimal?("BHD")).to be(true)
      expect(described_class.three_decimal?("usd")).to be(false)

      expect(described_class.decimals_for("mmk")).to eq(0)
      expect(described_class.decimals_for("jpy")).to eq(0)
      expect(described_class.decimals_for("usd")).to eq(2)
      expect(described_class.decimals_for("sgd")).to eq(2)
      expect(described_class.decimals_for("kwd")).to eq(3)

      expect(described_class.divisor_for("mmk")).to eq(1)
      expect(described_class.divisor_for("usd")).to eq(100)
      expect(described_class.divisor_for("kwd")).to eq(1_000)
    end

    it "resolves symbols and falls back to uppercase ISO code" do
      expect(described_class.symbol_for("usd")).to eq("$")
      expect(described_class.symbol_for("sgd")).to eq("S$")
      expect(described_class.symbol_for("jpy")).to eq("¥")
      expect(described_class.symbol_for("mmk")).to eq("Ks")
      expect(described_class.symbol_for("kwd")).to eq("KWD")
    end

    it "resolves subunit names for zero-decimal, GBP, and decimal currencies" do
      expect(described_class.subunit_name_for("mmk")).to eq("units")
      expect(described_class.subunit_name_for("JPY")).to eq("units")
      expect(described_class.subunit_name_for("gbp")).to eq("pence")
      expect(described_class.subunit_name_for("GBP")).to eq("pence")
      expect(described_class.subunit_name_for("usd")).to eq("cents")
      expect(described_class.subunit_name_for("sgd")).to eq("cents")
      expect(described_class.subunit_name_for("kwd")).to eq("cents")
    end
  end

  describe ".minor_to_major and .major_to_minor" do
    it "converts exact amounts without float drift" do
      expect(described_class.major_to_minor(19.99, "usd")).to eq(1_999)
      expect(described_class.major_to_minor("19.99", "usd")).to eq(1_999)
      expect(described_class.minor_to_major(1_999, "usd")).to eq(19.99)

      expect(described_class.major_to_minor(10_000, "mmk")).to eq(10_000)
      expect(described_class.minor_to_major(10_000, "mmk")).to eq(10_000.0)

      expect(described_class.major_to_minor(1.5, "kwd")).to eq(1_500)
      expect(described_class.minor_to_major(1_500, "kwd")).to eq(1.5)

      expect(described_class.major_to_minor(nil, "usd")).to eq(0)
      expect(described_class.major_to_minor("", "usd")).to eq(0)
    end

    it "returns 0 safely for NaN, infinite, and invalid inputs without raising" do
      [ Float::NAN, Float::INFINITY, -Float::INFINITY, BigDecimal("NaN"), BigDecimal("Infinity"), "NaN", "Infinity", "invalid" ].each do |bad_value|
        expect(described_class.major_to_minor(bad_value, "usd")).to eq(0)
      end
    end
  end

  describe ".from_micros, .from_milliunits, and .from_units_and_nanos" do
    it "converts Google Play priceAmountMicros accurately across decimal scales" do
      expect(described_class.from_micros("10990000", "usd")).to eq(1_099)
      expect(described_class.from_micros("12990000", "sgd")).to eq(1_299)
      expect(described_class.from_micros("10000000000", "mmk")).to eq(10_000)
      expect(described_class.from_micros("500000000", "jpy")).to eq(500)
      expect(described_class.from_micros("1500000", "kwd")).to eq(1_500)
      expect(described_class.from_micros(nil, "usd")).to eq(0)
    end

    it "converts Apple App Store price milliunits accurately across decimal scales" do
      expect(described_class.from_milliunits(19_990, "usd")).to eq(1_999)
      expect(described_class.from_milliunits(14_980, "sgd")).to eq(1_498)
      expect(described_class.from_milliunits(10_000_000, "mmk")).to eq(10_000)
      expect(described_class.from_milliunits(500_000, "jpy")).to eq(500)
      expect(described_class.from_milliunits(1_500, "kwd")).to eq(1_500)
      expect(described_class.from_milliunits("", "usd")).to eq(0)
    end

    it "converts Google Play recurringPrice units and nanos accurately across decimal scales" do
      expect(described_class.from_units_and_nanos("21", 500_000_000, "usd")).to eq(2_150)
      expect(described_class.from_units_and_nanos("10000", 0, "mmk")).to eq(10_000)
      expect(described_class.from_units_and_nanos("1", 500_000_000, "kwd")).to eq(1_500)
    end

    it "returns 0 safely for NaN, infinite, and invalid micro and milliunit inputs" do
      [ Float::NAN, Float::INFINITY, -Float::INFINITY, BigDecimal("NaN"), BigDecimal("Infinity"), "invalid" ].each do |bad_value|
        expect(described_class.from_micros(bad_value, "usd")).to eq(0)
        expect(described_class.from_milliunits(bad_value, "usd")).to eq(0)
      end
    end
  end

  describe ".format" do
    it "formats code style across zero-, two-, and three-decimal currencies" do
      expect(described_class.format(10_000, "mmk")).to eq("MMK 10,000")
      expect(described_class.format(500, "jpy")).to eq("JPY 500")
      expect(described_class.format(999, "usd")).to eq("USD 9.99")
      expect(described_class.format(129_900, "usd")).to eq("USD 1,299.00")
      expect(described_class.format(1_250, "sgd")).to eq("SGD 12.50")
      expect(described_class.format(1_500, "kwd")).to eq("KWD 1.500")
      expect(described_class.format(-999, "usd")).to eq("-USD 9.99")
    end

    it "formats symbol style cleanly" do
      expect(described_class.format(999, "usd", style: :symbol)).to eq("$9.99")
      expect(described_class.format(1_250, "sgd", style: :symbol)).to eq("S$12.50")
      expect(described_class.format(500, "jpy", style: :symbol)).to eq("¥500")
      expect(described_class.format(10_000, "mmk", style: :symbol)).to eq("Ks 10,000")
      expect(described_class.format(1_500, "kwd", style: :symbol)).to eq("KWD 1.500")
      expect(described_class.format(-999, "usd", style: :symbol)).to eq("-$9.99")
    end

    it "rejects unknown format styles" do
      expect { described_class.format(999, "usd", style: :invalid) }.to raise_error(ArgumentError)
    end
  end

  describe ".format_major" do
    it "formats major amounts in code and symbol styles with currency or custom decimals" do
      expect(described_class.format_major(9.99, "usd")).to eq("USD 9.99")
      expect(described_class.format_major("1299.5", "usd")).to eq("USD 1,299.50")
      expect(described_class.format_major(BigDecimal("10000"), "mmk")).to eq("MMK 10,000")
      expect(described_class.format_major(1.5, "kwd")).to eq("KWD 1.500")
      expect(described_class.format_major(nil, "usd")).to eq("USD 0.00")
      expect(described_class.format_major("   ", "usd")).to eq("USD 0.00")

      expect(described_class.format_major(9.99, "usd", style: :symbol)).to eq("$9.99")
      expect(described_class.format_major(12.5, "sgd", style: :symbol)).to eq("S$12.50")
      expect(described_class.format_major(500, "jpy", style: :symbol)).to eq("¥500")
      expect(described_class.format_major(10_000, "mmk", style: :symbol)).to eq("Ks 10,000")
      expect(described_class.format_major(1.5, "kwd", style: :symbol)).to eq("KWD 1.500")

      expect(described_class.format_major(0.0042, "usd", decimals: 4)).to eq("USD 0.0042")
      expect(described_class.format_major(0.0042, "usd", style: :symbol, decimals: 4)).to eq("$0.0042")
      expect(described_class.format_major(1234.6, "usd", decimals: 0)).to eq("USD 1,235")
    end

    it "never formats rounded zero with a negative sign" do
      expect(described_class.format_major(-0.0001, "usd")).to eq("USD 0.00")
      expect(described_class.format_major(-0.0001, "usd", style: :symbol)).to eq("$0.00")
      expect(described_class.format_major("-0.00001", "usd", decimals: 4)).to eq("USD 0.0000")
      expect(described_class.format_major("-0.0", "usd", style: :symbol)).to eq("$0.00")
      expect(described_class.format_major(-9.99, "usd")).to eq("-USD 9.99")
      expect(described_class.format_major(-9.99, "usd", style: :symbol)).to eq("-$9.99")
    end

    it "rejects unknown format styles" do
      expect { described_class.format_major(9.99, "usd", style: :invalid) }.to raise_error(ArgumentError)
    end

    it "formats NaN, infinite, and invalid values as zero and clamps decimals to 0..20" do
      [ Float::NAN, Float::INFINITY, -Float::INFINITY, BigDecimal("NaN"), BigDecimal("Infinity"), "invalid" ].each do |bad_value|
        expect(described_class.format_major(bad_value, "usd")).to eq("USD 0.00")
        expect(described_class.format_major(bad_value, "usd", style: :symbol)).to eq("$0.00")
      end

      expect(described_class.format_major(12.345, "usd", decimals: -3)).to eq("USD 12")
      expect(described_class.format_major(12.34, "usd", decimals: 50)).to eq("USD 12.34000000000000000000")
    end
  end

  describe ".stripe_minimum_limits, .stripe_default_minimum, .stripe_minimum_minor, and .below_stripe_minimum?" do
    it "exposes canonical Stripe minimum limits and evaluates thresholds" do
      expect(described_class.stripe_minimum_limits).to eq(MoneyService::STRIPE_MINIMUM_LIMITS)
      expect(described_class.stripe_minimum_limits).to be_frozen
      expect(described_class.stripe_minimum_limits.size).to eq(25)
      expect(described_class.stripe_default_minimum).to eq(50)

      expect(described_class.stripe_minimum_minor("usd")).to eq(50)
      expect(described_class.stripe_minimum_minor("gbp")).to eq(30)
      expect(described_class.stripe_minimum_minor("hkd")).to eq(400)
      expect(described_class.stripe_minimum_minor("zzz")).to eq(described_class.stripe_default_minimum)

      expect(described_class.below_stripe_minimum?(49, "usd")).to be(true)
      expect(described_class.below_stripe_minimum?(50, "usd")).to be(false)
      expect(described_class.below_stripe_minimum?(29, "gbp")).to be(true)
      expect(described_class.below_stripe_minimum?(30, "gbp")).to be(false)
    end
  end

  describe ".calculate_percentage_discount" do
    it "calculates exact rounded integer minor units without float error" do
      expect(described_class.calculate_percentage_discount(10_000, 25)).to eq(2_500)
      expect(described_class.calculate_percentage_discount(1_999, 15)).to eq(300)
      expect(described_class.calculate_percentage_discount(999, 10)).to eq(100)
      expect(described_class.calculate_percentage_discount(10_000, 100)).to eq(10_000)
      expect(described_class.calculate_percentage_discount(10_000, 150)).to eq(10_000)
      expect(described_class.calculate_percentage_discount(10_000, 0)).to eq(0)
      expect(described_class.calculate_percentage_discount(0, 20)).to eq(0)
    end

    it "returns 0 safely for NaN, infinite, and invalid percentage inputs" do
      [ Float::NAN, Float::INFINITY, -Float::INFINITY, BigDecimal("NaN"), BigDecimal("Infinity"), "invalid" ].each do |bad_percent|
        expect(described_class.calculate_percentage_discount(10_000, bad_percent)).to eq(0)
      end
    end
  end
end
