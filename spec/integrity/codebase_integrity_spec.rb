# frozen_string_literal: true

require "rails_helper"
require "open3"

RSpec.describe "Codebase Integrity" do
  let(:root_dir) { Rails.root }

  it "contains zero require 'rbconfig' statements under app/" do
    offenders = Dir.glob(root_dir.join("app/**/*.rb")).select do |file|
      File.read(file).match?(/^\s*require\s+["']rbconfig["']/)
    end

    expect(offenders).to be_empty
  end

  it "routes all money formatting, decimal math, and Stripe minimum lookups through MoneyService" do
    money_service_path = root_dir.join("app/services/money_service.rb").to_s
    scoped_files = Dir.glob(root_dir.join("app/**/*.rb")).reject { |file| file == money_service_path } +
                   Dir.glob(root_dir.join("app/views/**/*.erb"))

    forbidden_patterns = [
      "/ 100.0",
      'format("%s %.2f"',
      "format('%s %.2f'",
      "number_to_currency",
      "PaymentConstants::Currency::ZERO_DECIMAL",
      "PaymentConstants::Currency.zero_decimal?",
      "PaymentConstants::StripeMinimumAmount"
    ]

    offenders = scoped_files.each_with_object([]) do |file, matches|
      content = File.read(file)
      matched = forbidden_patterns.select { |pattern| content.include?(pattern) }
      matches << "#{file}: #{matched.join(', ')}" if matched.any?
    end

    dashboard_forbidden_patterns = [
      'prefix: "$"',
      "prefix: '$'"
    ]

    Dir.glob(root_dir.join("app/dashboards/**/*.rb")).each do |file|
      content = File.read(file)
      matched = dashboard_forbidden_patterns.select { |pattern| content.include?(pattern) }
      offenders << "#{file}: #{matched.join(', ')}" if matched.any?
    end

    expect(offenders).to be_empty
  end

  it "validates scripts/rebrand.sh syntax and ensures zero functional brand hardcodes" do
    rebrand_script = root_dir.join("scripts/rebrand.sh")
    expect(File.exist?(rebrand_script)).to be(true)

    _stdout, stderr, status = Open3.capture3("bash", "-n", rebrand_script.to_s)
    expect(status.success?).to be(true), "bash -n failed: #{stderr}"

    content = File.read(rebrand_script)
    forbidden_patterns = [
      "com.rex9",
      "rexoneLogo",
      '!= "rexone"',
      "rexone-web",
      "rexone_mobile",
      "rexone-mobile"
    ]

    forbidden_patterns.each do |pattern|
      expect(content).not_to include(pattern), "Found hardcoded brand token '#{pattern}' in scripts/rebrand.sh"
    end
  end

  it "keeps committed *.example files free of real brand domains, package IDs, and live secrets" do
    example_files = Dir.glob(root_dir.join("**/*.example*"), File::FNM_DOTMATCH).select do |path|
      File.file?(path) &&
        !path.include?("/.git/") &&
        !path.include?("/node_modules/") &&
        !path.include?("/tmp/") &&
        !path.include?("/vendor/")
    end

    expect(example_files).to include(root_dir.join(".env.example").to_s, root_dir.join("config/database.example.yml").to_s)

    forbidden_regexes = [
      /\brex9\.me\b/i,
      /\brexone\.com\b/i,
      /\bmeritmoon\.com\b/i,
      /\batomicos\.com\b/i,
      /\bcom\.rex9\./i,
      /\bcom\.meritmoon\./i,
      /\bcom\.hysan\./i,
      /\bsk_live_[A-Za-z0-9]+/,
      /\bpk_live_[A-Za-z0-9]+/,
      /-----BEGIN [A-Z ]*PRIVATE KEY-----/
    ]

    example_files.each do |file|
      content = File.read(file)
      forbidden_regexes.each do |regex|
        expect(content).not_to match(regex), "Found forbidden brand/secret match #{regex.inspect} in #{file}"
      end
    end
  end
end
