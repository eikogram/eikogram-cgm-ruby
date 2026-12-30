# frozen_string_literal: true

require "spec_helper"
require "tempfile"

RSpec.describe Eikogram::Cgm do
  describe ".validate" do
    it "returns the WebCGM 2.1 conformance report of the metafile octets" do
      report = described_class.validate(WebCGMFixtures.minimal)

      expect(report).to be_a(LensCore::Report)
      expect(report.valid).to be(false)
      expect(report.diagnostics.map(&:kind))
        .to include("missing_metafile_version")
    end

    it "accepts a parsed document and the caller timestamp" do
      time = Time.utc(2026, 12, 29, 12, 0, 0)
      document = described_class.parse(WebCGMFixtures.valid)

      report = described_class.validate(document, timestamp: time)

      expect(report.valid).to be(true)
      expect(report.timestamp).to eq(time)
    end
  end

  describe ".validate_file" do
    it "validates the binary octets of the file" do
      with_file(WebCGMFixtures.valid) do |path|
        time = Time.utc(2026, 12, 29, 12, 0, 0)
        report = described_class.validate_file(path, timestamp: time)

        expect(report).to be_a(LensCore::Report)
        expect(report.valid).to be(true)
        expect(report.timestamp).to eq(time)
      end
    end

    it "reads a clear-text file as octets and reports the encoding" do
      clear = described_class.parse(WebCGMFixtures.valid).to_cleartext
      with_file(clear) do |path|
        report = described_class.validate_file(path)

        expect(report.diagnostics.map(&:kind).uniq)
          .to eq(["non_binary_encoding"])
      end
    end

    def with_file(bytes)
      Tempfile.create(["metafile", ".cgm"]) do |file|
        file.binmode
        file.write(bytes)
        file.close
        yield file.path
      end
    end
  end
end
