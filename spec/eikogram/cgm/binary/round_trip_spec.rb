# frozen_string_literal: true

require "digest"
require "json"
require "spec_helper"

# The round trip exercises the parser, document and binary writer together.
# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "Canonical binary CGM round trip" do
  def contents(document)
    document.map do |element|
      [element.element_class, element.identifier, element.octets]
    end
  end

  def parse_complete(octets)
    document = Eikogram::Cgm.parse(octets)
    expect(document.to_binary).to eq(octets)
    document
  end

  def round_trip(octets)
    original = parse_complete(octets)
    first = original.to_binary(canonical: true)
    reparsed = parse_complete(first)

    expect(contents(reparsed)).to eq(contents(original))
    expect(reparsed.to_binary(canonical: true)).to eq(first)
    reparsed
  end

  describe "cgm-testsuite" do
    def self.each_complete_fixture
      suite = ENV.fetch("CGM_TESTSUITE") do
        File.expand_path("../../../fixtures/cgm-testsuite", __dir__)
      end
      manifest = File.join(suite, "expectations/manifest.json")
      JSON.parse(File.read(manifest)).fetch("fixtures").each do |path, entry|
        next unless entry.fetch("status") == "ok"

        yield File.join(suite, "corpus", path), entry
      end
    end

    # The manifest checks framing. Even an undecodable parameter list
    # (as in long-form-headers.cgm) must survive the round trip intact.
    each_complete_fixture do |path, entry|
      it "writes stable bytes for #{File.basename(path)}" do
        octets = File.binread(path)
        expect(Digest::SHA256.hexdigest(octets)).to eq(entry.fetch("sha256"))
        expect(round_trip(octets).count).to eq(entry.fetch("elements"))
      end
    end
  end

  %i[minimal precision_switch real_vdc floating_vdc framing].each do |fixture|
    it "preserves the parameters and writes stable bytes for #{fixture}" do
      expect(round_trip(CgmFixtures.public_send(fixture))).to be_valid
    end
  end

  it "coalesces 30 octets into short form and keeps wire replay intact" do
    name = "x" * 29
    source = CgmBuilder.new.partitioned_element(0, 1, ["\x1d", name])
      .end_metafile.octets
    document = Eikogram::Cgm.parse(source)
    expect(document.to_binary(canonical: true))
      .to eq("\x00\x3e\x1d".b + name + "\x00\x40".b)
    expect(document.to_binary).to eq(source)
  end

  it "uses one long partition at 31 octets and zeroes odd padding" do
    name = "x" * 30
    source = "\x00\x3f\x80\x01\x1e\xff\x00\x1e".b + name + "\x00\x40".b
    expect(round_trip(source).to_binary)
      .to eq("\x00\x3f\x00\x1f\x1e".b + name + "\x00\x00\x40".b)
  end

  it "replaces a nonzero short-form pad without changing the string" do
    source = "\x00\x23\x02ab\xff\x00\x40".b
    expect(round_trip(source).to_binary).to eq("\x00\x23\x02ab\x00\x00\x40".b)
  end

  it "pads each odd partition and preserves opaque parameter bytes" do
    data = "\xfe".b * 32_768
    parts = [data[0, 2], data[2..]]
    source = CgmBuilder.new.partitioned_element(15, 127, parts).end_metafile
    expected = "\xff\xff\xff\xff".b + data[0, 32_767] +
      "\x00\x00\x01\xfe\x00\x00\x40".b
    expect(round_trip(source.octets).to_binary).to eq(expected)
  end
end
