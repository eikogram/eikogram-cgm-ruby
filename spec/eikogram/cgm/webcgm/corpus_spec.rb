# frozen_string_literal: true

require "spec_helper"
require "digest"
require "json"

RSpec.describe "WebCGM 2.1 corpus" do # rubocop:disable RSpec/DescribeClass
  let(:directory) { File.expand_path("../../../fixtures/webcgm", __dir__) }
  let(:manifest) { JSON.load_file(File.join(directory, "manifest.json")) }
  let(:entries) { manifest.fetch("files") }

  it "records the shared source, version and licence" do
    %w[source version licence].each do |field|
      expect(manifest.fetch(field)).to match(/\S/)
    end
  end

  it "lists every metafile once and includes both verdicts" do
    filenames = entries.map { |entry| entry.fetch("file") }
    verdicts = entries.map { |entry| entry.fetch("expected") }
    expect(filenames).to match_array(Dir.glob("*.cgm", base: directory))
    expect(verdicts.uniq).to contain_exactly("valid", "invalid")
  end

  it "pins each metafile by SHA-256" do
    entries.each do |entry|
      path = File.join(directory, entry.fetch("file"))
      expect(File).to be_file(path)
      checksum = Digest::SHA256.file(path).hexdigest
      expect(checksum).to eq(entry.fetch("sha256")), path
    end
  end

  it "matches the expected profile verdict for each metafile" do
    entries.each do |entry|
      path = File.join(directory, entry.fetch("file"))
      document = Eikogram::Cgm.parse(File.binread(path))
      report = Eikogram::Cgm::WebCGM.validate(document)
      expect(report.valid?).to eq(entry.fetch("expected") == "valid"), path
    end
  end
end
