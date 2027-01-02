# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Eikogram::Cgm::ClearText", ".serialize" do
  def round_trip(source)
    original = Eikogram::Cgm.parse_cleartext(source)
    first = original.to_cleartext
    reparsed = Eikogram::Cgm.parse_cleartext(first)
    expect(reparsed.to_cleartext).to eq(first)
    expect(reparsed.to_binary).to eq(original.to_binary)
    first
  end

  ClearTextFixtures::METAFILES.each do |fixture|
    it "writes identical bytes on the second pass for #{fixture}" do
      source = ClearTextFixtures.public_send(fixture)
      output = round_trip(source)
      expect(output).to end_with(";\n")
      binary = Eikogram::Cgm.parse_cleartext(source).to_binary
      expect(Eikogram::Cgm.parse(binary).to_cleartext).to eq(output)
    end
  end

  it "exercises every element in the catalogue" do
    covered = ClearTextFixtures::METAFILES.flat_map do |fixture|
      source = ClearTextFixtures.public_send(fixture)
      document = Eikogram::Cgm.parse_cleartext(source)
      document.map { |element| [element.element_class, element.identifier] }
    end
    expect(covered.uniq).to match_array(Eikogram::Cgm::Catalogue.specs.keys)
  end

  it "normalizes aliases, separators, points and quoting" do
    source = <<~CGM
      begin_metafile "A's ~~ %;/"/ % ignored %
      colourselectionmode 1; linecolor 16#ff,0,+003/
      incrpolyline -1 2 (3,4); endmetafile/
    CGM
    expect(round_trip(source)).to eq(<<~CGM)
      BEGMF 'A''s ~~ %;/';
      COLRMODE DIRECT;
      LINECOLR 255 0 3;
      LINE (-1,2) (2,6);
      ENDMF;
    CGM
  end

  it "keeps APS inheritance at 16 bits and preserves opaque attribute data" do
    source = "INTEGERPREC 8; begaps 'id' 'grobject' 1; " \
             "apsattr 'name' '\x00\xffA''s~~'; begapsbody; endaps;".b
    text = round_trip(source)
    expect(text).to include("BEGAPS 'id' 'grobject' APS;\n")
    elements = Eikogram::Cgm.parse_cleartext(text).elements
    expect(elements[1].parameters)
      .to have_attributes(id: "id", type: "grobject", inheritance: 1)
    expect(elements[2].parameters)
      .to have_attributes(type: "name", record: "\x00\xffA's~".b)
    expect(elements.last(2).map(&:identifier)).to eq([22, 23])
  end

  it "keeps symbol and APS delimiters distinct in counted element lists" do
    source = "MFELEMLIST 'BEGSYMBOLINSTANCE BEGAPS ENDAPS ENDSYMBOLINSTANCE';"
    record = [4, 0, 16, 0, 21, 0, 23, 0, 17].pack("n*")
    expect(round_trip(source)).to eq("MFELEMLIST '#{record}';\n")
  end

  it "uses compact decimals and a consistent unpadded exponent" do
    source = "VDCTYPE real; VDCREALPREC 1 11 52; " \
             "LINE (-0.0,+2.) (.1250,-.00001) (1e+016,1.25e-008); " \
             "MARKER (1e-4,1e15);"
    expect(round_trip(source)).to eq(<<~CGM)
      VDCTYPE REAL;
      VDCREALPREC FLOATING 11 52;
      LINE (0,2) (0.125,-1E-5) (1E16,1.25E-8);
      MARKER (0.0001,1000000000000000);
    CGM
  end

  it "preserves the least negative fractional step of a wide fixed real" do
    source = "REALPREC FIXED 8 56; LINEWIDTH -1.3877787807814457E-17;"
    expect(round_trip(source))
      .to end_with("LINEWIDTH -1.3877787807814457E-17;\n")
  end

  it "keeps a tiny floating value just below a power of two" do
    source = "REALPREC FLOATING 10 53; CHAREXPAN 8.008332380732402e-146;"
    expect(round_trip(source))
      .to end_with("CHAREXPAN 8.008332380732402E-146;\n")
  end

  it "preserves the floating value immediately below 1024" do
    source = "REALPREC FLOATING 10 53; CHAREXPAN 1023.9999999999999;"
    expect(round_trip(source)).to end_with("CHAREXPAN 1023.9999999999999;\n")
  end

  [[8, 55], [9, 54], [10, 53], [12, 51], [15, 48]].each do |exponent, mantissa|
    it "keeps the exponent below 2^100 at #{exponent}/#{mantissa} bits" do
      # One step below 2^100 at the narrowest mantissa in this group.
      value = (2**100) - (2**51)
      source = "REALPREC FLOATING #{exponent} #{mantissa}; " \
               "CHAREXPAN -#{value};"
      written = round_trip(source)
      parsed = Eikogram::Cgm.parse_cleartext(written)
      expect(parsed.elements.last.parameters.value).to eq(-value)
    end
  end

  it "writes the largest fixed 32/32 real without overflowing on reparse" do
    framer = Eikogram::Cgm::Binary::Framer
    binary = framer.encode(1, 5, [0, 32, 32].pack("n3")) +
      framer.encode(5, 12, [0x7fffffff, 0xffffffff].pack("N2")) +
      framer.encode(0, 2, "".b)
    written = Eikogram::Cgm.parse(binary).to_cleartext
    reparsed = Eikogram::Cgm.parse_cleartext(written)
    expect(reparsed.to_cleartext).to eq(written)
    expect(reparsed.to_binary).to eq(binary)
  end

  it "keeps the low bits of fixed VDC coordinates through zero deltas" do
    limit = "2147483647.99999999976716935634613037109375"
    source = <<~CGM
      REALPREC FLOATING 11 52; VDCTYPE REAL; VDCREALPREC FIXED 32 32;
      INCRLINE (#{limit},-#{limit}) (0,0);
    CGM
    point = "(#{limit},-#{limit})"
    expect(round_trip(source)).to end_with("LINE #{point} #{point};\n")
  end

  it "writes a large fixed real in scientific notation without losing bits" do
    source = "REALPREC FIXED 56 8; CHARSPACE -36028797018963967.99609375;"
    expect(round_trip(source))
      .to end_with("CHARSPACE -3.602879701896396799609375E16;\n")
  end

  it "keeps the quoted defaults record for an unknown attribute" do
    record = Eikogram::Cgm::Binary::Framer.encode(5, 127, "".b)
    source = "BEGMFDEFAULTS '#{record}';\n".b
    expect(round_trip(source)).to eq(source)
  end

  it "preserves nonzero padding in a quoted defaults record" do
    source = "INDEXPREC 8;\nBEGMFDEFAULTS '\x50\x41\x02\xff';\n".b
    expect(round_trip(source)).to eq(source)
  end

  it "keeps defaults quoted when a rounded line width exceeds its range" do
    width = [0x7fffffff, 0xffffffff].pack("N2")
    record = Eikogram::Cgm::Binary::Framer.encode(5, 3, width)
    source = "REALPREC FIXED 32 32;\nBEGMFDEFAULTS '#{record}';\n".b
    expect(round_trip(source)).to eq(source)
  end

  it "keeps defaults quoted when a readable line width loses a fraction bit" do
    width = [0x40000000, 1].pack("N2")
    record = Eikogram::Cgm::Binary::Framer.encode(5, 3, width)
    source = "REALPREC FIXED 32 32;\nBEGMFDEFAULTS '#{record}';\n".b
    expect(round_trip(source)).to eq(source)
  end

  it "checks the block from the incoming colour mode and keeps changes local" do
    source = <<~CGM
      COLRMODE DIRECT;
      BEGMFDEFAULTS;
      LINECOLR 1 2 3;
      COLRMODE INDEXED;
      LINECOLR 4;
      ENDMFDEFAULTS;
      LINECOLR 5 6 7;
    CGM
    expect(round_trip(source)).to eq(source)
  end

  it "writes defaults with inherited precisions and local state changes" do
    source = "INDEXPREC 8; begmfdefaults/ linetype 2; VDCINTEGERPREC 8; " \
             "CHARHEIGHT 7; endmfdefaults/ CHARHEIGHT 256;"
    expect(round_trip(source)).to eq(<<~CGM)
      INDEXPREC 8;
      BEGMFDEFAULTS;
      LINETYPE 2;
      VDCINTEGERPREC 8;
      CHARHEIGHT 7;
      ENDMFDEFAULTS;
      CHARHEIGHT 256;
    CGM
  end

  it "preserves long strings with arbitrary octets and escaped delimiters" do
    bytes = (0..255).to_a.pack("C*")
    quoted = bytes.gsub('"', '""').gsub("~", "~~")
    expect(round_trip(%(mfdesc "#{quoted}";)).encoding).to eq(Encoding::BINARY)
  end

  it "writes no bytes for an empty stream" do
    expect(round_trip("% just a comment %")).to eq("".b)
  end
end
