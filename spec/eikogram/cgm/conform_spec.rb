# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Cgm::Conform do
  describe ".validate" do
    it "returns a LensCore diagnostics v1 report" do
      report = described_class.validate(WebCGMFixtures.valid)

      expect(report).to be_a(LensCore::Report)
      expect(report.valid).to be(true)
      expect(report.diagnostics).to eq([])
      expect(report.producer.name).to eq("eikogram-cgm")
      expect(report.producer.version).to eq(Eikogram::Cgm::VERSION)
      expect(report.profile.id).to eq("webcgm-2.1")
      expect(report.profile.citations.first.uri)
        .to eq("https://www.w3.org/TR/WebCGM21/")
    end

    it "converts each profile diagnostic to a lens_core diagnostic" do
      report = described_class.validate(WebCGMFixtures.minimal)

      expect(report.valid).to be(false)
      diagnostic = report.diagnostics.first
      expect(diagnostic.severity).to eq("error")
      expect(diagnostic.kind).to eq("missing_metafile_version")
      expect(diagnostic.requirement_id).to eq("webcgm.missing_metafile_version")
      expect(diagnostic.message).to include("METAFILE VERSION")
      expect(diagnostic.context).to include(
        "code" => "missing_metafile_version", "offset" => 0,
      )
      expect(diagnostic.location.type).to eq("binary")
      expect(diagnostic.location.byte_offset).to eq(0)
      expect(diagnostic.citations.first.uri)
        .to eq("https://www.w3.org/TR/WebCGM21/")
    end

    it "maps element offsets to binary locations" do
      report = described_class.validate(WebCGMFixtures.prohibited_elements)
      prohibited = report.diagnostics.select do |d|
        d.kind == "prohibited_element"
      end

      expect(prohibited.size).to eq(5)
      expect(prohibited.map { |d| d.location.byte_offset }).to all(be_positive)
    end

    it "accepts a parsed document" do
      document = Eikogram::Cgm.parse(WebCGMFixtures.valid)

      expect(described_class.validate(document).valid).to be(true)
    end

    it "detects clear-text metafiles and reports the encoding" do
      clear = Eikogram::Cgm.parse(WebCGMFixtures.valid).to_cleartext
      report = described_class.validate(clear)

      expect(report.valid).to be(false)
      expect(report.diagnostics.map(&:kind).uniq).to eq(["non_binary_encoding"])
    end

    it "reads a hand-written clear-text metafile" do
      report = described_class.validate(ClearTextFixtures.sample)

      expect(report.diagnostics.map(&:kind)).to include("non_binary_encoding")
    end

    it "passes the caller timestamp through and never defaults it" do
      time = Time.utc(2026, 12, 29, 12, 0, 0)
      report = described_class.validate(WebCGMFixtures.valid, timestamp: time)

      expect(report.timestamp).to eq(time)
      expect(described_class.validate(WebCGMFixtures.valid).timestamp).to be_nil
    end

    it "round-trips the report through the lens_core v1 schema" do
      report = described_class.validate(WebCGMFixtures.minimal)
      parsed = LensCore::Report.from_h(JSON.parse(JSON.generate(report.to_h)))

      expect(parsed.to_h).to eq(report.to_h)
    end
  end

  describe "Validator.check" do
    it "returns the internal validation report" do
      report = Eikogram::Cgm::Conform::Validator.check(WebCGMFixtures.minimal)

      expect(report).to be_a(Eikogram::Cgm::WebCGM::ValidationReport)
      expect(report.has_code?(:missing_metafile_version)).to be(true)
    end
  end
end
