# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Eikogram::Cgm", ".parse_cleartext" do
  def binary_document(klass, id, octets)
    builder = CgmBuilder.new
    builder.element(klass, id, octets)
    builder.end_metafile
    Eikogram::Cgm.parse(builder.octets)
  end

  let(:source) do
    <<~CGM
      beg_mf "twins"/ MFVERSION +1;
      MFDESC 'A''s drawing'; % the picture starts here %
      BEGPIC 'p'; COLRMODE direct;
      VDCEXT (-10,0) (20,30); BEGPICBODY;
      CLIPRECT -5 0 10 15; CLIP ON;
      LINECOLR 16#ff,0,2#11; LINEWIDTH .125E+1;
      LINE (-1,+2),3 4; TEXT (5,6) FINAL "a""b";
      ESCAPE -16#2A, 'A''s %;/ data'/
      ENDPIC; ENDMF;
    CGM
  end

  let(:binary) do
    builder = CgmBuilder.new
    builder.begin_metafile("twins")
    builder.metafile_version(1)
    builder.metafile_description("A's drawing")
    builder.begin_picture("p")
    builder.colour_selection_mode(:direct)
    builder.vdc_extent(-10, 0, 20, 30)
    builder.begin_picture_body
    builder.clip_rectangle(-5, 0, 10, 15)
    builder.clip_indicator(true)
    builder.line_colour(255, 0, 3)
    builder.line_width(1.25)
    builder.polyline([[-1, 2], [3, 4]])
    builder.text(5, 6, 'a"b')
    builder.element(6, 1, builder.encode_integer(-42) +
                          builder.encode_string("A's %;/ data"))
    builder.end_picture
    builder.end_metafile
    Eikogram::Cgm.parse(builder.octets)
  end

  let(:defaults_with_precision_change) do
    defaults = CgmBuilder.new
    defaults.element(5, 2, "\x02")
    defaults.vdc_integer_precision(8)
    defaults.element(5, 15, "\x07")
    defaults.octets
  end

  let(:real_hatch) do
    builder = CgmBuilder.new
    builder.begin_metafile("m")
    builder.vdc_type(:real)
    builder.begin_picture("p")
    directions = [10, 0, 0, 10, 10].map { |v| builder.encode_vdc(v) }.join
    builder.element(2, 16, [1, 0].pack("s>*") + directions +
                           [1, 1, 1].pack("s>*"))
    builder.begin_picture_body
    builder.end_picture
    builder.end_metafile
    Eikogram::Cgm.parse(builder.octets)
  end

  it "matches the binary elements from the delimiters through class 6" do
    document = Eikogram::Cgm.parse_cleartext(source)
    expect(document).to be_valid
    expect(document.elements.map(&:name)).to eq(binary.elements.map(&:name))
    expect(document.elements.map(&:parameters))
      .to eq(binary.elements.map(&:parameters))
    expect(document.to_binary).to eq(binary.to_binary)
  end

  it "reads the canonical clear text of the binary twin" do
    expect(binary.to_cleartext).to include("ESCAPE -42 'A''s %;/ data';")
    expect(Eikogram::Cgm.parse_cleartext(binary.to_cleartext).to_binary)
      .to eq(binary.to_binary)
  end

  it "uses the current integer precision for escape identifiers" do
    text = "INTEGERPREC 8; ESCAPE -128 ''; ESCAPE 127 '#{'x' * 255}';"
    elements = Eikogram::Cgm.parse_cleartext(text).elements
    expect(elements[1].octets).to eq("\x80\x00".b)
    expect(elements[2].octets).to eq("\x7f\xff\x00\xff".b + ("x" * 255))
  end

  [
    ["APPLDATA 1 'hi'", 7, 2, "\x00\x01\x02hi"],
    ["MESSAGE NOACTION 'hi'", 7, 1, "\x00\x00\x02hi"],
    ["MESSAGE ACTION 'it''s'", 7, 1, "\x00\x01\x04it's"],
    ["INTEGERPREC -32768, 32767", 1, 4, [16].pack("n")],
    ["INDEXPREC -32768, 32767", 1, 6, [16].pack("n")],
    ["NAMEPREC -128, 127", 1, 16, [8].pack("n")],
    ["COLRPREC 255", 1, 7, [8].pack("n")],
    ["COLRINDEXPREC 127", 1, 8, [8].pack("n")],
    ["VDCINTEGERPREC -32768, 32767", 3, 1, [16].pack("n")],
    ["GEOPATDEF 1 5 (0,0) (10,10)", 2, 17, [1, 5, 0, 0, 10, 10].pack("n*")],
    ["HATCHSTYLEDEF 1 PARALLEL 10 0 0 10 10 1 1 1", 2, 16,
     [1, 0, 10, 0, 0, 10, 10, 1, 1, 1].pack("n*")],
    ["HATCHSTYLEDEF -2 CROSSHATCH 1 0 0 1 5 2 3 2 1 -2", 2, 16,
     [-2, 1, 1, 0, 0, 1, 5, 2, 3, 2, 1, -2].pack("s>*")],
  ].each do |text, klass, id, bytes|
    it "matches the binary twin of #{text}" do
      original = binary_document(klass, id, bytes)
      parsed = Eikogram::Cgm.parse_cleartext("#{text}; ENDMF;")
      expect(parsed.elements.first.parameters)
        .to eq(original.elements.first.parameters)
      expect(parsed.to_binary).to eq(original.to_binary)
      expect(Eikogram::Cgm.parse_cleartext(original.to_cleartext).to_binary)
        .to eq(original.to_binary)
    end
  end

  [
    ["REALPREC -511.0, 511.0, 7", 1, 5, 11, 52],
    ["VDCREALPREC 0.0, 1.0, 4", 3, 2, 8, 23],
    ["REALPREC 0, 1, 4", 1, 5, 8, 23],
    ["REALPREC -1E40 1E40 4", 1, 5, 11, 52],
    ["REALPREC 2#1 16#8 23", 1, 5, 8, 23],
  ].each do |text, klass, id, exponent, mantissa|
    it "matches the binary precision of #{text}" do
      original = binary_document(klass, id, [1, exponent, mantissa].pack("n*"))
      parsed = Eikogram::Cgm.parse_cleartext("#{text}; ENDMF;")
      expect(parsed.elements.first.parameters.precision)
        .to have_attributes(form: :floating, exponent_bits: exponent,
                            mantissa_bits: mantissa)
      expect(parsed.to_binary).to eq(original.to_binary)
      expect(Eikogram::Cgm.parse_cleartext(original.to_cleartext).to_binary)
        .to eq(original.to_binary)
    end
  end

  it "round-trips a hatch with five real VDC fields" do
    expect(real_hatch).to be_valid
    expect(real_hatch.elements[3].octets.bytesize).to eq(30)
    serialized = real_hatch.to_cleartext
    expect(Eikogram::Cgm.parse_cleartext(serialized).to_binary)
      .to eq(real_hatch.to_binary)
  end

  it "keeps real and VDC ranges independent in mixed-width definitions" do
    text = <<~CGM
      VDCTYPE REAL; REALPREC -511 511 7; INDEXPREC -128 127;
      VDCREALPREC 0.0 1.0 4; GEOPATDEF 1 5 (0,0) (.5,1); LINEWIDTH 1.25;
    CGM
    doc = Eikogram::Cgm.parse_cleartext(text)
    pattern = [1, 5, 0, 0, 0.5, 1].pack("cs>g4")
    expect(doc.elements[-2].octets).to eq(pattern)
    expect(doc.elements.last.octets).to eq([1.25].pack("G"))
    expect(Eikogram::Cgm.parse_cleartext(doc.to_cleartext).to_binary)
      .to eq(doc.to_binary)
  end

  it "encodes real hatch directions and duty cycle at the VDC precision" do
    text = "VDCTYPE REAL; HATCHSTYLEDEF 1 PARALLEL 10 0 0 10 10 1 1 1;"
    expect(Eikogram::Cgm.parse_cleartext(text).elements.last.octets)
      .to eq(real_hatch.elements[3].octets)
  end

  it "uses each declared range for subsequent fields" do
    text = <<~CGM
      INTEGERPREC -128 127; INDEXPREC -32769 32767; NAMEPREC -128 127;
      VDCINTEGERPREC -128 127; GEOPATDEF 1 5 (0,0) (10,10);
      APPLDATA -1 'a'; COLRINDEXPREC 65535; LINECOLR 513;
    CGM
    doc = Eikogram::Cgm.parse_cleartext(text)
    expect(doc.elements[4].octets).to eq("\x00\x00\x01\x05\x00\x00\x0a\x0a".b)
    expect(doc.elements[5].octets).to eq("\xff\x01a".b)
    expect(doc.elements.last.octets).to eq("\x02\x01".b)
    expect(Eikogram::Cgm.parse_cleartext(doc.to_cleartext).to_binary)
      .to eq(doc.to_binary)
  end

  it "rejects a truncated escape data record when producing clear text" do
    builder = CgmBuilder.new
    builder.element(6, 1, "\x00\x01\x02x".b)
    builder.end_metafile
    expect { Eikogram::Cgm.parse(builder.octets).to_cleartext }
      .to raise_error(Eikogram::Cgm::ClearTextError) { |error|
        expect(error.code).to eq(:malformed_binary_parameters)
      }
  end

  it "accepts a radix point without fractional digits in real coordinates" do
    text = "VDCTYPE REAL; LINE (2.,-3.e1) (.5,0);"
    points = Eikogram::Cgm.parse_cleartext(text).elements.last.parameters.points
    expect(points.map(&:to_h)).to eq([{ x: 2, y: -30 }, { x: 0.5, y: 0 }])
  end

  {
    "2." => 2.0, "+2." => 2.0, "-3.E1" => -30.0, "2.E-1" => 0.2,
    ".5" => 0.5, ".125E+1" => 1.25
  }.each do |literal, value|
    it "reads #{literal} as a double-precision line width" do
      text = "REALPREC FLOATING 11 52; LINEWIDTH #{literal};"
      width = Eikogram::Cgm.parse_cleartext(text).elements.last
      expect(width.octets).to eq([value].pack("G"))
    end
  end

  it "accumulates signed deltas from the first point of an incremental line" do
    text = "VDCTYPE 0; INCRLINE (1,2) (-3,+4) (1,-1);"
    points = Eikogram::Cgm.parse_cleartext(text).elements.last.parameters.points
    expect(points.map(&:to_h))
      .to eq([{ x: 1, y: 2 }, { x: -2, y: 6 }, { x: -1, y: 5 }])
  end

  it "reads paired disjoint segments in absolute and incremental form" do
    text = "DISJTLINE (1,2) (3,4) (5,6) (7,8); " \
           "INCRDISJTLINE 1 2 2 2 2 2 2 2;"
    elements = Eikogram::Cgm.parse_cleartext(text).elements
    endpoints = [1, 2, 3, 4, 5, 6, 7, 8].pack("n*")
    expect(elements.map(&:octets)).to eq([endpoints, endpoints])
  end

  { 1 => "LINE", 3 => "MARKER", 7 => "POLYGON" }.each do |id, mnemonic|
    it "round-trips an empty #{mnemonic} point list" do
      original = binary_document(4, id, "".b)
      expect(original.to_cleartext).to eq("#{mnemonic};\nENDMF;\n")
      parsed = Eikogram::Cgm.parse_cleartext(original.to_cleartext)
      expect(parsed.elements.first.parameters.points).to be_empty
      expect(parsed.to_binary).to eq(original.to_binary)
    end
  end

  it "accepts character set designator zero throughout the list" do
    original = binary_document(1, 14, "\x00\x00\x01B".b)
    expect(original.to_cleartext).to eq("CHARSETLIST 0 'B';\nENDMF;\n")
    parsed = Eikogram::Cgm.parse_cleartext(original.to_cleartext)
    expect(parsed.to_binary).to eq(original.to_binary)
    mixed = Eikogram::Cgm.parse_cleartext("CHARSETLIST 1 'A' 0 'B';")
    expect(mixed.elements.first.octets).to eq("\x00\x01\x01A\x00\x00\x01B".b)
  end

  [
    ["DEVVPMAP", 2, 10, [1, 2, 3].pack("s>*")],
    ["CHARSETLIST", 1, 14, [42, 1, "B"].pack("s>Ca")],
    ["TEXTREP", 2, 13, [1, 1, 9, 0, 1, 2].pack("s>s>s>l>l>C")],
    ["FILLREP", 2, 14, [1, 9, 2, 1, 1].pack("s>s>Cs>s>")],
    ["FILLREP", 2, 14, [1, -1, 2, 1, 1].pack("s>s>Cs>s>")],
    ["DISJTLINE", 4, 2, [1, 2, 3, 4, 5, 6].pack("s>*")],
    ["SEGPRIEXT", 1, 18, [-1, 5].pack("s>*")],
    ["CLIP", 3, 6, [2].pack("s>")],
    ["EDGEVIS", 5, 30, [2].pack("s>")],
    ["TRANSPARENCY", 3, 4, [2].pack("s>")],
    ["MFELEMLIST", 1, 11, [1, 16, 1].pack("s>*")],
    ["MFELEMLIST", 1, 11, [1, -2, 0].pack("s>*")],
    ["MFELEMLIST", 1, 11, [1, 5, 300].pack("s>*")],
    ["MFELEMLIST", 1, 11, [2, 4, 20, 5, 300].pack("s>*")],
    ["BEGMFDEFAULTS", 1, 12, "".b],
    ["BEGMFDEFAULTS", 1, 12, "\x50\x42\x00".b],
  ].each do |name, klass, id, bytes|
    it "refuses unreadable #{name} parameters #{bytes.unpack1('H*')}" do
      original = binary_document(klass, id, bytes)
      expect { original.to_cleartext }
        .to raise_error(Eikogram::Cgm::ClearTextError) { |error|
          expect(error).to have_attributes(code: :malformed_binary_parameters,
                                           offset: 0)
        }
    end
  end

  it "round-trips valid mappings, representations, indicators and segments" do
    text = <<~CGM
      CHARSETLIST 5 'B'; SEGPRIEXT 0 255;
      DEVVPMAP 1 2 2; TEXTREP 1 1 2 0 1 2; FILLREP 1 1 2 1 1;
      CLIP 1; EDGEVIS 1; TRANSPARENCY 0; DISJTLINE (1,2) (3,4); ENDMF;
    CGM
    binary = Eikogram::Cgm.parse_cleartext(text).to_binary
    serialized = Eikogram::Cgm.parse(binary).to_cleartext
    expect(Eikogram::Cgm.parse_cleartext(serialized).to_binary).to eq(binary)
  end

  [["lib1"], %w[lib1 lib2], ["x" * 255, "a'b"]].each do |names|
    it "length-prefixes symbol library names of sizes #{names.map(&:size)}" do
      builder = CgmBuilder.new
      bytes = names.map { |name| builder.encode_string(name) }.join
      original = binary_document(1, 23, bytes)
      strings = names.map { |name| "'#{name.gsub("'", "''")}'" }.join(" ")
      text = "SYMBOLLIBLIST #{strings};\nENDMF;\n"
      parsed = Eikogram::Cgm.parse_cleartext(text)
      expect(parsed.elements.first.parameters)
        .to eq(original.elements.first.parameters)
      expect(parsed.to_binary).to eq(original.to_binary)
      expect(original.to_cleartext).to eq(text)
    end
  end

  it "stores framed defaults in one metafile descriptor" do
    text = "BEGMFDEFAULTS; LINETYPE 2; ENDMFDEFAULTS; ENDMF;"
    original = binary_document(1, 12, "\x50\x42\x00\x02".b)
    parsed = Eikogram::Cgm.parse_cleartext(text)
    expect(parsed.elements.map(&:parameters))
      .to eq(original.elements.map(&:parameters))
    expect(parsed.to_binary).to eq(original.to_binary)
    expect(Eikogram::Cgm.parse_cleartext(original.to_cleartext).to_binary)
      .to eq(original.to_binary)
  end

  it "applies nested width switches locally and preserves element padding" do
    text = <<~CGM
      INDEXPREC 8;
      begmfdefaults/ LINETYPE 2; VDCINTEGERPREC 8; CHARHEIGHT 7; endmfdefaults/
      CHARHEIGHT 256; ENDMF;
    CGM
    builder = CgmBuilder.new
    builder.index_precision(8)
    builder.element(1, 12, defaults_with_precision_change)
    builder.element(5, 15, "\x01\x00")
    builder.end_metafile
    expect(Eikogram::Cgm.parse_cleartext(text).to_binary).to eq(builder.octets)
  end

  [
    "ENDMFDEFAULTS;",
    "BEGMFDEFAULTS 'junk';",
    "BEGMFDEFAULTS '\x40\x20';",
    "BEGMFDEFAULTS; LINETYPE 2;",
    "BEGMFDEFAULTS; ENDMFDEFAULTS;",
    "BEGMFDEFAULTS; LINETYPE 2; ENDMFDEFAULTS 1;",
    "BEGMFDEFAULTS; BEGMFDEFAULTS; LINETYPE 2; ENDMFDEFAULTS; ENDMFDEFAULTS;",
    "BEGMFDEFAULTS; LINE 1 2 3 4; ENDMFDEFAULTS;",
  ].each do |text|
    it "rejects malformed defaults in #{text}" do
      expect { Eikogram::Cgm.parse_cleartext(text) }
        .to raise_error(Eikogram::Cgm::ClearTextError)
    end
  end

  [[0], [2, 4, 1, 4, 20], [2, 4, 1, 0, 21]].each do |values|
    it "preserves the raw metafile element list #{values.inspect}" do
      octets = values.pack("s>*")
      original = binary_document(1, 11, octets)
      expect(original.to_cleartext).to eq("MFELEMLIST '#{octets}';\nENDMF;\n")
      parsed = Eikogram::Cgm.parse_cleartext(original.to_cleartext)
      expect(parsed.to_binary).to eq(original.to_binary)
    end
  end

  [16, 17].each do |id|
    it "preserves extended picture descriptor #{id} without truncation" do
      original = binary_document(2, id, "\x00\x01\x00\x00\x00\x01\x00\x02".b)
      parsed = Eikogram::Cgm.parse_cleartext(original.to_cleartext)
      expect(parsed.to_binary).to eq(original.to_binary)
      expect(parsed.to_cleartext).to eq(original.to_cleartext)
    end
  end

  it "checks the size of extended binary styles at the active precision" do
    bytes = "\x01\x00\x01\x02".b
    text = "INTEGERPREC 8; INTSTYLEHATCH '#{bytes}';"
    style = Eikogram::Cgm.parse_cleartext(text).elements.last
    expect(style.octets).to eq(bytes)
  end

  [
    [16, 16, "abcdefgh"],
    [17, 16, "one\ttwo\n"],
    [16, 8, "\x80\xff\xfe\xfd".b],
    [17, 24, "abcdefghijkl"],
    [16, 32, "abcdefghijklmnop"],
  ].each do |id, bits, bytes|
    it "round-trips extended descriptor #{id} with #{bits}-bit integers" do
      builder = CgmBuilder.new
      builder.integer_precision(bits)
      builder.element(2, id, bytes)
      builder.end_metafile
      text = Eikogram::Cgm.parse(builder.octets).to_cleartext
      parsed = Eikogram::Cgm.parse_cleartext(text)
      expect(parsed.to_binary).to eq(builder.octets)
      expect(parsed.to_cleartext).to eq(text)
    end
  end

  it "writes each extended style pair as signed integers" do
    original = binary_document(2, 16, [1, -2, 3, -4].pack("s>*"))
    expect(original.to_cleartext).to eq("INTSTYLEHATCH 1 -2 3 -4;\nENDMF;\n")
  end

  it "reports an incomplete binary style pair before emitting clear text" do
    original = binary_document(2, 17, [1, 2, 3].pack("s>*"))
    expect { original.to_cleartext }
      .to raise_error(Eikogram::Cgm::ClearTextError) { |error|
        expect(error.code).to eq(:malformed_binary_parameters)
      }
  end

  [[99, 0], [0, 77]].each do |horizontal, vertical|
    it "refuses to emit unreadable TEXTALIGN #{horizontal} #{vertical}" do
      octets = [horizontal, vertical, 0, 0].pack("s>s>l>l>")
      original = binary_document(5, 18, octets)
      expect { original.to_cleartext }
        .to raise_error(Eikogram::Cgm::ClearTextError) { |error|
          expect(error.code).to eq(:malformed_binary_parameters)
        }
    end
  end

  [
    [3, 7, 2], [3, 8, 2], [3, 9, 2],
    [5, 22, 7], [5, 22, -1], [1, 15, -1]
  ].each do |klass, id, value|
    it "preserves undecoded value #{value} in class #{klass} element #{id}" do
      builder = CgmBuilder.new
      builder.element(klass, id, builder.encode_integer(value))
      builder.end_metafile
      original = Eikogram::Cgm.parse(builder.octets)
      expect(original.elements.first.decode_error).to be_a(Eikogram::Cgm::BadLength)
      parsed = Eikogram::Cgm.parse_cleartext(original.to_cleartext)
      expect(parsed.to_binary).to eq(builder.octets)
      expect(parsed.to_cleartext).to eq(original.to_cleartext)
      expect(parsed.elements.first.decode_error).to be_a(Eikogram::Cgm::BadLength)
    end
  end

  [
    ["SEGPRIEXT 0 255", 1, 18, [0, 255]],
    ["INTSTYLEHATCH 1 2", 2, 16, [1, 2]],
    ["INTSTYLEGEOPAT 3 4", 2, 17, [3, 4]],
  ].each do |text, klass, id, values|
    it "matches the binary descriptor for #{text}" do
      builder = CgmBuilder.new
      builder.element(klass, id, values.pack("s>*"))
      builder.end_metafile
      parsed = Eikogram::Cgm.parse_cleartext("#{text}; ENDMF;")
      expect(parsed.to_binary).to eq(builder.octets)
      expect(Eikogram::Cgm.parse(builder.octets).to_cleartext)
        .to eq("#{text};\nENDMF;\n")
    end
  end

  it "uses the active integer width for descriptor pairs" do
    text = "INTEGERPREC 8; SEGPRIEXT 0 127; INTSTYLEHATCH 2 3;"
    elements = Eikogram::Cgm.parse_cleartext(text).elements
    expect(elements.drop(1).map(&:octets)).to eq(["\x00\x7f", "\x02\x03"])
  end

  it "encodes named element sets and mnemonics as counted index pairs" do
    text = "INDEXPREC 8; MFELEMLIST 'DrawingPlus, line TEXT'; ENDMF;"
    builder = CgmBuilder.new
    builder.index_precision(8)
    builder.element(1, 11, builder.encode_integer(3) +
                            [-1, 1, 4, 1, 4, 4].pack("c*"))
    builder.end_metafile
    expect(Eikogram::Cgm.parse_cleartext(text).to_binary).to eq(builder.octets)
    canonical = Eikogram::Cgm.parse(builder.octets).to_cleartext
    expect(canonical).to include("MFELEMLIST 'DRAWINGPLUS LINE TEXT';")
    expect(Eikogram::Cgm.parse_cleartext(canonical).to_binary)
      .to eq(builder.octets)
  end

  it "preserves the length-prefixed element list in the WebCGM fixture" do
    original = Eikogram::Cgm.parse(WebCGMFixtures.valid)
    parsed = Eikogram::Cgm.parse_cleartext(original.to_cleartext)
    expect(parsed.to_binary).to eq(original.to_binary)
  end

  it "prefers valid names when a list also fits a binary byte count" do
    # L is 76. With eight-bit counts and indices, 153 bytes also fit 76 pairs.
    names = "#{'LINE ' * 30}GDP"
    text = "INTEGERPREC 8; INDEXPREC 8; MFELEMLIST '#{names}';"
    list = Eikogram::Cgm.parse_cleartext(text).elements.last
    expect(list.octets).to eq([31, *([4, 1] * 30), 4, 10].pack("c*"))
  end

  it "reports an unknown name even when the list fits a binary byte count" do
    names = "#{'LINE ' * 30}BAD"
    text = "INTEGERPREC 8; INDEXPREC 8; MFELEMLIST '#{names}';"
    expect { Eikogram::Cgm.parse_cleartext(text) }
      .to raise_error(Eikogram::Cgm::ClearTextError) { |error|
        expect(error).to have_attributes(code: :unknown_element, name: "BAD",
                                         offset: text.index("'"))
      }
  end

  it "rejects a binary element count that exceeds the available pairs" do
    builder = CgmBuilder.new
    builder.element(1, 11, [2, 4, 1].pack("s>*"))
    builder.end_metafile
    expect { Eikogram::Cgm.parse(builder.octets).to_cleartext }
      .to raise_error(Eikogram::Cgm::ClearTextError) { |error|
        expect(error.code).to eq(:malformed_binary_parameters)
      }
  end

  it "accepts the numeric limits of the raw element vocabularies" do
    text = "TEXTALIGN 4 6 0 0; DEVVPMAP 1 2 2; CHARSETLIST 1 'A' 5 'B';"
    named = "TEXTALIGN CONTHORIZ CONTVERT 0 0; DEVVPMAP FORCED RIGHT TOP; " \
            "CHARSETLIST STD94 'A' COMPLETECODE 'B';"
    expect(Eikogram::Cgm.parse_cleartext(text).to_binary)
      .to eq(Eikogram::Cgm.parse_cleartext(named).to_binary)
  end

  [
    ["SEGPRIEXT banana 'x' (1);", :wrong_parameters, 10],
    ["APPLDATA 1;", :missing_parameter, 0],
    ["MESSAGE UNKNOWN 'hi';", :unknown_enum_value, 8],
    ["MESSAGE 2 'hi';", :unknown_enum_value, 8],
    ["MESSAGE ACTION 1;", :wrong_parameters, 15],
    ["APPLDATA 1 'hi' 'extra';", :too_many_parameters, 16],
    ["GEOPATDEF 1 5;", :missing_parameter, 0],
    ["HATCHSTYLEDEF 1 0;", :missing_parameter, 0],
    ["HATCHSTYLEDEF 1 PARALLEL 1 0 0 1 5 0;", :value_out_of_range, 35],
    ["HATCHSTYLEDEF 1 PARALLEL 1 0 0 1 5 1 0 1;", :value_out_of_range, 37],
    ["HATCHSTYLEDEF 1 PARALLEL 1 0 0 1 5 2 1 1 1;", :missing_parameter, 0],
    ["INDEXPREC 5 -5;", :unsupported_precision, 10],
    ["INTEGERPREC -2147483649 0;", :unsupported_precision, 12],
    ["COLRPREC -1;", :unsupported_precision, 9],
    ["REALPREC 1.0 -1.0 4;", :value_out_of_range, 9],
    ["REALPREC -1 1 0;", :value_out_of_range, 9],
    ["REALPREC -1 1 16;", :value_out_of_range, 9],
    ["SEGPRIEXT 1;", :missing_parameter, 0],
    ["SEGPRIEXT 1 2 3;", :too_many_parameters, 14],
    ["SEGPRIEXT -1 2;", :value_out_of_range, 10],
    ["MFELEMLIST 1 foo;", :wrong_parameters, 11],
    ["MFELEMLIST 'LINE BADNAME';", :unknown_element, 11],
    ["MFELEMLIST '\x00\x01\x00\x10\x00\x01';", :unknown_element, 11],
    ["MFELEMLIST 'LINE,,TEXT';", :wrong_parameters, 11],
    ["INTSTYLEHATCH junk;", :wrong_parameters, 14],
    ["INTSTYLEHATCH '1 2';", :wrong_parameters, 14],
    ["INTSTYLEHATCH 'abcdefgh';", :wrong_parameters, 14],
    ["INTSTYLEGEOPAT \"junk\";", :wrong_parameters, 15],
    ["INTSTYLEGEOPAT '';", :wrong_parameters, 15],
    ["INTSTYLEHATCH '\x00\x01\x00';", :wrong_parameters, 14],
    ["INTSTYLEHATCH '\x01\x00\x01\x02';", :wrong_parameters, 14],
    ["INTSTYLEGEOPAT 'one\ttwo\n';", :wrong_parameters, 15],
    ["INTSTYLEHATCH 1;", :missing_parameter, 0],
    ["INTSTYLEGEOPAT 1 2 3;", :too_many_parameters, 19],
    ["FONTPROP junk 1;", :wrong_parameters, 9],
    ["TEXTALIGN 99 77 0 0;", :unknown_enum_value, 10],
    ["TEXTALIGN 0 7 0 0;", :unknown_enum_value, 12],
    ["DEVVPMAP 9 9 9;", :unknown_enum_value, 9],
    ["DEVVPMAP 1 -1 0;", :unknown_enum_value, 11],
    ["DEVVPMAP 1 0 3;", :unknown_enum_value, 13],
    ["CHARSETLIST 42 'B';", :unknown_enum_value, 12],
    ["CHARSETLIST 1 'A' -1 'B';", :unknown_enum_value, 18],
    ["INTSTYLE UNKNOWN;", :unknown_enum_value, 9],
    ["COLRMODE 2;", :unknown_enum_value, 9],
    ["ESCAPE;", :missing_parameter, 0],
    ["ESCAPE 1;", :missing_parameter, 0],
    ["ESCAPE 'data';", :wrong_parameters, 7],
    ["ESCAPE 1 2;", :wrong_parameters, 9],
    ["ESCAPE 1 'a' 'b';", :too_many_parameters, 13],
    ["ESCAPE 32768 '';", :value_out_of_range, 7],
    ["ESCAPE 2#2 '';", :invalid_number, 7],
    ["ESCAPE ,1 'a';", :omitted_parameter, 7],
    ["LINE 1;", :missing_parameter, 0],
    ["LINE (1-2);", :invalid_number, 6],
    ["LINE (16#A+2);", :invalid_number, 6],
    ["LINE (,1,2);", :omitted_parameter, 6],
    ["LINE (1,2,);", :omitted_parameter, 10],
    ["DISJTLINE (1,2);", :wrong_parameters, 10],
    ["INCRDISJTLINE 1 2 3 4 (5,6);", :wrong_parameters, 22],
    ["CLIP 2;", :unknown_enum_value, 5],
    ["ENDPIC; UNKNOWN 1;", :unknown_element, 8],
  ].each do |text, code, offset|
    it "reports #{code} for #{text.inspect} at byte #{offset}" do
      expect { Eikogram::Cgm.parse_cleartext(text) }
        .to raise_error(Eikogram::Cgm::ClearTextError) { |error|
          expect(error).to have_attributes(code: code, offset: offset)
        }
    end
  end
end
