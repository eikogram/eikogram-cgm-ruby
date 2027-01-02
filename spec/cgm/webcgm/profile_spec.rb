# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe "WebCGM 2.1 profile" do # rubocop:disable RSpec/DescribeClass
  def self.fixture(file)
    File.expand_path("../../fixtures/webcgm/#{file}", __dir__)
  end

  def diagnostic
    have_attributes(
      severity: "error",
      message: match(/\S/),
      location: have_attributes(type: "binary"),
    )
  end

  manifest = JSON.load_file(fixture("manifest.json"))
  manifest.fetch("files").each do |entry|
    it "reports the verdict and rule IDs for #{entry.fetch('file')}" do
      path = self.class.fixture(entry.fetch("file"))
      document = Eikogram::Cgm.parse(File.binread(path))
      report = Eikogram::Cgm.validate(document)
      expect(report.profile.id).to eq("webcgm-2.1")
      expect(report.valid).to eq(entry.fetch("expected") == "valid")
      expect(report.diagnostics.map(&:requirement_id))
        .to match_array(entry.fetch("rule_ids"))
      expect(report.diagnostics).to all(diagnostic)
      offsets = report.diagnostics.map { |d| d.location.byte_offset }
      expect(offsets - document.map(&:offset)).to be_empty
    end
  end
end
