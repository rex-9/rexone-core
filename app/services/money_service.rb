# frozen_string_literal: true

require "bigdecimal"

# app/services/money_service.rb
# Single source of truth for currency decimals, minor/major conversions,
# store price parsing, percentage discounts, Stripe minimums, and formatting.
class MoneyService
  DEFAULT_CURRENCY = "usd".freeze

  ZERO_DECIMAL = %w[
    bif clp djf gnf jpy kmf krw mga mmk pyg rwf ugx vnd vuv xaf xof xpf
  ].freeze

  THREE_DECIMAL = %w[bhd jod kwd omr tnd].freeze

  SYMBOLS = {
    "usd" => "$",
    "sgd" => "S$",
    "eur" => "€",
    "gbp" => "£",
    "jpy" => "¥",
    "mmk" => "Ks",
    "aud" => "A$",
    "cad" => "C$",
    "hkd" => "HK$",
    "thb" => "฿",
    "inr" => "₹",
    "krw" => "₩",
    "vnd" => "₫"
  }.freeze

  # Official Stripe minimum charge amounts in minor currency units.
  # Reference: https://docs.stripe.com/currencies#minimum-and-maximum-charge-amounts
  STRIPE_MINIMUM_LIMITS = {
    "usd" => 50,
    "sgd" => 50,
    "eur" => 50,
    "gbp" => 30,
    "aud" => 50,
    "cad" => 50,
    "chf" => 50,
    "jpy" => 50,
    "hkd" => 400,
    "myr" => 200,
    "thb" => 1000,
    "nzd" => 50,
    "sek" => 300,
    "nok" => 300,
    "dkk" => 250,
    "pln" => 200,
    "inr" => 50,
    "brl" => 50,
    "mxn" => 1000,
    "aed" => 200,
    "czk" => 1500,
    "huf" => 17500,
    "ron" => 200,
    "bgn" => 100,
    "mmk" => 50
  }.freeze

  STRIPE_DEFAULT_MINIMUM = 50

  MICROS_PER_MAJOR = BigDecimal("1000000")
  MILLIUNITS_PER_MAJOR = BigDecimal("1000")
  NANOS_PER_MAJOR = BigDecimal("1000000000")
  PERCENT_DENOMINATOR = BigDecimal("100")
  STRICT_DECIMAL_PATTERN = /\A[+-]?\d+(?:\.\d+)?\z/.freeze

  class << self
    def normalize_currency(currency)
      normalized = currency.to_s.strip.downcase
      normalized.empty? ? DEFAULT_CURRENCY : normalized
    end

    def zero_decimal?(currency)
      ZERO_DECIMAL.include?(normalize_currency(currency))
    end

    def three_decimal?(currency)
      THREE_DECIMAL.include?(normalize_currency(currency))
    end

    def decimals_for(currency)
      return 0 if zero_decimal?(currency)
      return 3 if three_decimal?(currency)

      2
    end

    def divisor_for(currency)
      10**decimals_for(currency)
    end

    def symbol_for(currency)
      code = normalize_currency(currency)
      SYMBOLS.fetch(code, code.upcase)
    end

    def subunit_name_for(currency)
      code = normalize_currency(currency)
      return "units" if zero_decimal?(code)
      return "pence" if code == "gbp"

      "cents"
    end

    def to_decimal(value)
      return BigDecimal("0") if value.nil? || value.is_a?(TrueClass) || value.is_a?(FalseClass) || value.is_a?(Array) || value.is_a?(Hash)
      return value.finite? ? value : BigDecimal("0") if value.is_a?(BigDecimal)
      return BigDecimal(value) if value.is_a?(Integer)
      return BigDecimal("0") if value.is_a?(Float) && !value.finite?
      return BigDecimal(value.to_s) if value.is_a?(Float)
      return BigDecimal(value, 18) if value.is_a?(Rational)

      stripped = value.to_s.strip
      return BigDecimal("0") if stripped.empty?

      parsed = BigDecimal(stripped)
      parsed.finite? ? parsed : BigDecimal("0")
    rescue ArgumentError
      BigDecimal("0")
    end

    def parse_strict_minor(value)
      case value
      when Integer
        value
      when BigDecimal
        return nil unless value.finite? && value.frac.zero?

        value.to_i
      when Float
        return nil unless value.finite?

        decimal = BigDecimal(value.to_s)
        decimal.frac.zero? ? decimal.to_i : nil
      when Rational
        return nil unless (value.numerator % value.denominator).zero?

        value.to_i
      when String
        stripped = value.strip
        return nil unless stripped.match?(STRICT_DECIMAL_PATTERN)

        decimal = BigDecimal(stripped)
        decimal.frac.zero? ? decimal.to_i : nil
      else
        nil
      end
    end

    def minor_to_decimal(amount_minor, currency)
      decimals = decimals_for(currency)
      major_decimal(amount_minor, currency).round(decimals, BigDecimal::ROUND_HALF_UP)
    end

    def minor_to_major(amount_minor, currency)
      minor_to_decimal(amount_minor, currency).to_f
    end

    def major_to_minor(amount_major, currency)
      divisor = BigDecimal(divisor_for(currency).to_s)
      (to_decimal(amount_major) * divisor).round(0, BigDecimal::ROUND_HALF_UP).to_i
    end

    def from_micros(amount_micros, currency)
      divisor = BigDecimal(divisor_for(currency).to_s)
      (to_decimal(amount_micros) * divisor / MICROS_PER_MAJOR).round(0, BigDecimal::ROUND_HALF_UP).to_i
    end

    def from_milliunits(amount_milliunits, currency)
      divisor = BigDecimal(divisor_for(currency).to_s)
      (to_decimal(amount_milliunits) * divisor / MILLIUNITS_PER_MAJOR).round(0, BigDecimal::ROUND_HALF_UP).to_i
    end

    def from_units_and_nanos(units, nanos, currency)
      return 0 if non_finite?(units) || non_finite?(nanos)

      major = to_decimal(units) + (to_decimal(nanos) / NANOS_PER_MAJOR)
      major_to_minor(major, currency)
    end

    def format(amount_minor, currency, style: :code)
      code = normalize_currency(currency)
      format_decimal(major_decimal(amount_minor.to_i, code), code, style: style, decimals: decimals_for(code))
    end

    def format_major(amount_major, currency, style: :code, decimals: nil)
      code = normalize_currency(currency)
      precision = (decimals.nil? ? decimals_for(code) : decimals.to_i).clamp(0, 20)
      format_decimal(to_decimal(amount_major), code, style: style, decimals: precision)
    end

    def stripe_minimum_limits
      STRIPE_MINIMUM_LIMITS
    end

    def stripe_default_minimum
      STRIPE_DEFAULT_MINIMUM
    end

    def stripe_minimum_minor(currency)
      STRIPE_MINIMUM_LIMITS.fetch(normalize_currency(currency), STRIPE_DEFAULT_MINIMUM)
    end

    def below_stripe_minimum?(amount_minor, currency)
      amount_minor.to_i < stripe_minimum_minor(currency)
    end

    def calculate_percentage_discount(amount_minor, percent)
      minor_int = amount_minor.to_i
      rate = to_decimal(percent)
      return 0 if minor_int <= 0 || rate <= 0

      discount = (BigDecimal(minor_int.to_s) * rate / PERCENT_DENOMINATOR).round(0, BigDecimal::ROUND_HALF_UP).to_i
      discount.clamp(0, minor_int)
    end

    private

    def format_decimal(decimal_amount, code, style:, decimals:)
      rounded = decimal_amount.round(decimals, BigDecimal::ROUND_HALF_UP)
      sign = rounded.negative? ? "-" : ""
      formatted_number = ActiveSupport::NumberHelper.number_to_rounded(
        rounded.abs,
        precision: decimals,
        delimiter: ","
      )

      case style
      when :code
        "#{sign}#{code.upcase} #{formatted_number}"
      when :symbol
        symbol = symbol_for(code)
        separator = symbol.match?(/[A-Za-z]\z/) ? " " : ""
        "#{sign}#{symbol}#{separator}#{formatted_number}"
      else
        raise ArgumentError, "Unsupported money format style: #{style.inspect}"
      end
    end

    def non_finite?(value)
      return !value.finite? if value.is_a?(Float) || value.is_a?(BigDecimal)
      return false unless value.is_a?(String)

      %w[nan infinity +infinity -infinity].include?(value.strip.downcase)
    end

    def major_decimal(amount_minor, currency)
      BigDecimal(amount_minor.to_i.to_s) / BigDecimal(divisor_for(currency).to_s)
    end
  end
end
